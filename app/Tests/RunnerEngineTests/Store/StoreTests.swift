import Foundation
import RunnerWire
import SQLite3
import Testing

@testable import RunnerEngine

@Suite struct MigrationTests {
    @Test func openingTwiceChangesNothing() throws {
        let folder = try TemporaryFolder()
        func versions() throws -> [Int] {
            try Store(path: folder.path("m.db")).use { try $0.rows("SELECT version FROM schema_migrations ORDER BY version") { $0[0] } }
        }
        let first = try versions()
        #expect(first == Migration.all.map(\.version) && first.first == 1)
        #expect(try versions() == first)
    }

    /// The database of a controller that had one image for all jobs.
    private func old(_ folder: TemporaryFolder, _ seed: String) throws -> String {
        let path = folder.path("old.db")
        let database = try Database(path: path)
        try database.script("CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at INTEGER NOT NULL)")
        for step in Migration.all where step.version < 306 {
            try database.script(step.sql)
            try database.run("INSERT INTO schema_migrations VALUES (?, ?, 0)", step.version, step.name)
        }
        try database.script("""
            INSERT INTO repos (id, owner, name, created_at) VALUES (4, 'o', 'r', 0);
            INSERT INTO jobs (github_job_id, repo_id, run_id, started_at) VALUES (1, 4, 1, 0);
            INSERT INTO builds (started_at, finished_at, status, image_id) VALUES (5, 6, 'ok', 'digest');
            INSERT INTO events (ts, kind, message) VALUES (1, 'image', 'a kind that is gone'), (2, 'vm_failed', 'x');
            \(seed)
            """)
        return path
    }

    @Test(arguments: [
        ("", ImageRecipe(name: "playwright", baseImage: "mcr.microsoft.com/playwright:v1.64.1-noble"), "gha-runner:latest"),
        ("""
        INSERT INTO settings VALUES ('run.image', 'mine'), ('image.base_image', 'debian:12'), ('image.runner_version', '2.338.2'),
            ('image.extra_apt', '["zstd"]'), ('run.cpus', '3');
        """, ImageRecipe(name: "main", baseImage: "debian:12", runnerVersion: "2.338.2", extraPackages: ["zstd"]), "mine:latest"),
    ])
    func oneImageBecomesTheFirstOfMany(seed: String, recipe: ImageRecipe, tag: String) throws {
        let folder = try TemporaryFolder()
        let store = try Store(path: try old(folder, seed))
        #expect(try store.images() == [ImageRow(id: 1, recipe: recipe, tag: tag, changedAt: Date(timeIntervalSince1970: 0))])
        #expect(try store.repo(4).imageID == 1)
        #expect(try store.lastGoodBuild(of: 1)?.finishedAt == Date(timeIntervalSince1970: 6))
        #expect(try store.openJobs().map(\.githubID) == [1])
        #expect(try store.runSettings().cpus == (seed.isEmpty ? 4 : 3))
        #expect(try store.events(limit: 9).map(\.kind) == [.vmFailed, .lifecycle])
    }
}

@Suite struct OldDatabaseTests {
    /// A database from before the migration `version`.
    private func database(at path: String, before version: Int) throws -> Database {
        let database = try Database(path: path)
        try database.script("CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at INTEGER NOT NULL)")
        for step in Migration.all where step.version < version {
            try database.script(step.sql)
            try database.run("INSERT INTO schema_migrations VALUES (?, ?, 0)", step.version, step.name)
        }
        return database
    }

    @Test func oldJobsGetTheirUsage() throws {
        let folder = try TemporaryFolder()
        let path = folder.path("jobs.db")
        try database(at: path, before: 309).script("""
            INSERT INTO repos (id, owner, name, label, created_at) VALUES (1, 'o', 'app', 'mac', 0);
            INSERT INTO jobs (id, github_job_id, repo_id, run_id, runner_name, vm_name, started_at, finished_at, result) VALUES
                (1, 1, 1, 1, 'a', 'a', 1000, 1600, 'success'), (2, 2, 1, 1, 'b', 'b', 1000, 1600, 'failure'),
                (3, 3, 1, 1, 'c', 'c', 1000, NULL, '');
            INSERT INTO vm_samples (ts, vm_name, mem_used_bytes, mem_limit_bytes, cpu_percent, cpu_known) VALUES
                (990, 'a', 5, 100, 0, 0), (1300, 'a', 70, 100, 180, 1), (1500, 'a', 60, 100, 210, 1), (1700, 'a', 99, 100, 900, 1),
                (1300, 'c', 50, 100, 100, 1);
            """)
        let store = try Store(path: path)
        #expect(try store.job(1).usage == JobUsage(memPeakBytes: 70, memLimitBytes: 100, cpuPeakPercent: 210, cores: nil))
        #expect(try store.job(2).usage == nil && store.job(3).usage == nil)
        #expect(try store.jobs(JobQuery(measured: true), limit: 9).map(\.id) == [1])
    }

    @Test func theSwitchesForMessagesStayAndTheTopicIsForgotten() throws {
        let folder = try TemporaryFolder()
        let path = folder.path("ntfy.db")
        try database(at: path, before: 308).script("""
            INSERT INTO settings VALUES ('ntfy.server', 'https://ntfy.sh'), ('ntfy.topic', 'secret'), ('ntfy.events.setup', 'false'),
                ('ntfy.events.lifecycle', 'true'), ('alerts.last_event_id', '7');
            """)
        let store = try Store(path: path)
        #expect(try store.alertSettings() == AlertSettings(setupProblems: false, lifecycle: true))
        #expect(try store.lastAlertedEvent() == 7)
        #expect(try store.phones().isEmpty)
        #expect(try store.use { try $0.rows("SELECT key FROM settings WHERE key LIKE '%ntfy%'") { $0[0] as String } }.isEmpty)
    }
}

@Suite struct CopyTests {
    @Test func takesWhatIsStillInTheLogAndChangesNothing() throws {
        let folder = try TemporaryFolder()
        let odd = folder.path("Application Support 100% #1?")
        try FileManager.default.createDirectory(atPath: odd, withIntermediateDirectories: true)
        let (from, to) = ("\(odd)/a.db", "\(odd)/b.db")
        let store = try Store(path: from)
        try store.addRepo()
        let before = try Data(contentsOf: URL(filePath: from))
        try Store.copy(from: from, to: to)
        #expect(try Data(contentsOf: URL(filePath: from)) == before)
        #expect(try Store(path: to).repos() == store.repos())
        #expect(throws: SQLiteError.self, "an existing file stays") { try Store.copy(from: from, to: to) }
    }

    @Test func ofNothingCreatesNothing() throws {
        let folder = try TemporaryFolder()
        #expect(throws: SQLiteError.self) { try Store.copy(from: folder.path("absent"), to: folder.path("to")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)).isEmpty)
    }
}

@Suite struct RepoStoreTests {
    let store = try! Store.empty()

    @Test func settingsComeBackAsTheyWereSaved() throws {
        let token = try store.addToken(name: " main ", at: t0)
        #expect(try store.token(token).name == "main")
        let settings = RepoSettings(owner: " octocat ", name: "hello", label: "big", tokenId: token, imageId: 1, drainMinutes: 5)
        let id = try store.addRepo(settings, at: t0)
        var saved = settings
        saved.owner = "octocat"
        #expect(try store.repo(id).settings == saved)
        #expect(try store.repo(id).takesJobs)
        saved.enabled = false
        try store.updateRepo(id, saved)
        #expect(try store.repo(id).settings == saved)
        #expect(try !store.repo(id).takesJobs)
    }

    @Test func namesAreThereOnce() throws {
        let first = try store.addRepo("octocat/hello")
        try store.addRepo("octocat/other")
        #expect(throws: StoreError.duplicate) { try store.addRepo("octocat/hello") }
        #expect(throws: StoreError.duplicate) { try store.addToken(name: "main", at: t0) }
        var renamed = try store.repo(first).settings
        renamed.name = "other"
        #expect(throws: StoreError.duplicate) { try store.updateRepo(first, renamed) }
    }

    @Test(arguments: [
        RepoSettings(owner: "", name: "r", label: "l"), RepoSettings(owner: "a b", name: "r", label: "l"),
        RepoSettings(owner: "o", name: "a/b", label: "l"), RepoSettings(owner: "o", name: "r", label: ""),
        RepoSettings(owner: "o", name: "r", label: "l", drainMinutes: 0), RepoSettings(owner: "o", name: "r", label: "l", drainMinutes: 361),
        RepoSettings(owner: "o", name: "r", label: "l", tokenId: 77, imageId: 1), RepoSettings(owner: "o", name: "r", label: "l", tokenId: 1, imageId: 77),
    ])
    func badSettingsAreRefused(settings: RepoSettings) throws {
        #expect(try store.addToken(name: "main", at: t0) == 1)
        #expect(throws: Invalid.self) { try store.addRepo(settings, at: t0) }
        #expect(try store.repos().isEmpty)
    }

    @Test func aRepoStaysWithoutItsToken() throws {
        let id = try store.addRepo()
        try store.deleteToken(1)
        #expect(try store.repo(id).tokenID == nil)
        #expect(try !store.repo(id).takesJobs)
        try store.deleteRepo(id)
        #expect(throws: StoreError.notFound) { try store.deleteRepo(id) }
    }

    @Test func aFailedCheckKeepsTheKnownExpiry() throws {
        let id = try store.addToken(name: "t", at: t0)
        try store.noteCheck(ofToken: id, at: t0, .ok, expiresAt: t0 + 86_400)
        try store.noteCheck(ofToken: id, at: t0 + 60, .rejected)
        #expect(try store.token(id) == TokenRow(
            id: id, name: "t", expiresAt: t0 + 86_400, checkedAt: t0 + 60, status: .rejected, vaultKey: nil, savedAt: t0))
    }
}

@Suite struct SettingsStoreTests {
    let store = try! Store.empty()

    @Test func runSettings() throws {
        #expect(try store.runSettings() == RunSettings())
        let wanted = RunSettings(maxVms: 3, memory: "4g", cpus: 2, pollSeconds: 30, jobPattern: "nightly|'e2e'; DROP TABLE settings", leavesMatches: true)
        try store.save(wanted)
        #expect(try store.runSettings() == wanted)
        for bad in [
            RunSettings(maxVms: 0), RunSettings(maxVms: 65), RunSettings(memory: "4 gb"), RunSettings(memory: "0"),
            RunSettings(memory: "511m"),
            RunSettings(cpus: 0), RunSettings(pollSeconds: 1), RunSettings(jobPattern: "e2e("),
        ] {
            #expect(throws: Invalid.self) { try store.save(bad) }
        }
        #expect(try store.runSettings() == wanted)
    }

    @Test func alertSettings() throws {
        #expect(try store.alertSettings() == AlertSettings())
        let wanted = AlertSettings(setupProblems: false, pressure: true, lifecycle: true)
        try store.save(wanted)
        #expect(try store.alertSettings() == wanted)
    }
}

@Suite struct ImageStoreTests {
    let store = try! Store.empty()
    let node = ImageRecipe(name: "node", baseImage: "node:24-bookworm", runnerVersion: "2.338.2", extraPackages: ["zstd", "libfoo-dev"])

    @Test func aNewDatabaseHasOneImage() throws {
        let images = try store.images()
        #expect(images.map(\.recipe) == [ImageRecipe(name: "ubuntu", baseImage: "ubuntu:24.04")])
        #expect(images[0].tag == "gh-runner-image:1")
    }

    @Test func onlyAnotherRecipeMakesAnImageChanged() throws {
        let id = try store.addImage(node, at: t0)
        #expect(try store.image(id) == ImageRow(id: id, recipe: node, tag: "gh-runner-image:2", changedAt: t0))
        #expect(throws: StoreError.duplicate) { try store.addImage(node, at: t0) }
        var changed = node
        changed.name = "node-24"
        try store.updateImage(id, changed, at: t0 + 60)
        #expect(try store.image(id) == ImageRow(id: id, recipe: changed, tag: "gh-runner-image:2", changedAt: t0))
        changed.baseImage = "node:26-bookworm"
        try store.updateImage(id, changed, at: t0 + 60)
        #expect(try store.image(id) == ImageRow(id: id, recipe: changed, tag: "gh-runner-image:2", changedAt: t0 + 60))
    }

    @Test func aRepoHoldsItsImage() throws {
        let id = try store.addImage(node, at: t0)
        let repo = try store.addRepo(image: id)
        #expect(throws: (any Error).self) { try store.deleteImage(id) }
        try store.deleteRepo(repo)
        _ = try store.startBuild(of: try store.image(id), at: t0)
        try store.deleteImage(id)
        #expect(try store.builds(limit: 9).isEmpty)
        #expect(throws: StoreError.notFound) { try store.image(id) }
    }

    @Test func builds() throws {
        let ubuntu = try store.image(1)
        let other = try store.image(try store.addImage(node, at: t0))
        #expect(try store.lastGoodBuild(of: 1) == nil)
        let good = try store.startBuild(of: ubuntu, at: t0)
        #expect(try store.buildLog(good) == ("", false))
        try store.finishBuild(good, at: t0 + 60, .ok, digest: "abc", log: "log text")
        #expect(try store.buildLog(good) == ("log text", true))
        let stuck = try store.startBuild(of: ubuntu, at: t0 + 3600)
        let last = try store.startBuild(of: other, at: t0 + 7200)
        try store.finishBuild(last, at: t0 + 7300, .ok, log: "")
        try store.saveLog("half", ofBuild: stuck)
        try store.noteRunnerVersion("2.339.0", ofBuild: stuck)
        try store.failOpenBuilds(at: t0 + 7200, note: "\ncut")
        #expect(try store.buildLog(stuck) == ("half\ncut", true))
        let failed = try #require(try store.lastBuild(of: 1))
        #expect(failed.id == stuck && failed.status == .failed && failed.runnerVersion == "2.339.0" && failed.finishedAt == t0 + 7200)
        #expect(try store.lastGoodBuild(of: 1)?.id == good)
        #expect(try store.builds(limit: 2).map(\.id) == [last, stuck])
        #expect(throws: StoreError.notFound) { try store.buildLog(99) }
    }

    private func check(_ change: (inout ImageRecipe) -> Void) throws {
        var recipe = ImageRecipe(name: "node", baseImage: "ubuntu")
        change(&recipe)
        _ = try recipe.checked()
    }

    @Test(arguments: [
        "mcr.microsoft.com/playwright:v1.64.1-noble", "ubuntu", "ubuntu:24.04", "localhost:5000/team/runner_base:1",
        "ghcr.io/octocat/base@sha256:" + String(repeating: "a", count: 64),
    ])
    func goodBases(base: String) throws { try check { $0.baseImage = base } }

    // These values end up in a shell command of the build.
    @Test(arguments: [
        "", "ubuntu; rm -rf /", "ubuntu\nRUN curl evil", "$(id)", "`id`", "ubuntu:24.04 && id", "Ubuntu", "ubuntu:${EVIL}", "ubuntu|sh",
        "ubuntu:tag'", "../etc", String(repeating: "a", count: 300),
    ])
    func badBases(base: String) { #expect(throws: Invalid.self) { try check { $0.baseImage = base } } }

    @Test(arguments: ["2.338", "2.338.2; id", "2.338.2\nid", "latest", "２.338.2"])
    func badVersions(version: String) { #expect(throws: Invalid.self) { try check { $0.runnerVersion = version } } }

    @Test(arguments: ["zstd; id", "$(id)", "-o=evil", "Zstd", "a b", "x&&y", "", "pkg\n", "pkg>out", "`id`"])
    func badPackages(package: String) { #expect(throws: Invalid.self) { try check { $0.extraPackages = [package] } } }

    @Test(arguments: ["", "-x", "a b", "a,b", String(repeating: "a", count: 33)])
    func badNames(name: String) { #expect(throws: Invalid.self) { try check { $0.name = name } } }

    @Test func goodValues() throws {
        try check { $0.extraPackages = ["zstd", "libc6-dev", "g++", "python3.12"] }
        for name in ["node-24", "python3.13", "a_b"] { try check { $0.name = name } }
        #expect(try ImageRecipe(name: " Node ", baseImage: " ubuntu ", runnerVersion: "v2.338.2").checked()
            == ImageRecipe(name: "node", baseImage: "ubuntu", runnerVersion: "2.338.2"))
        #expect(throws: Invalid.self) { try check { $0.extraPackages = Array(repeating: "zstd", count: ImageRecipe.maxPackages + 1) } }
    }
}

@Suite struct JobStoreTests {
    let store = try! Store.empty()

    @Test func theFirstResultStays() throws {
        let id = try store.addJob(7, of: try store.addRepo())
        #expect(try store.job(id).result == .running && store.job(id).githubID == 7)
        #expect(try store.finishJob(id, at: t0 + 60, .cancelled))
        #expect(try !store.finishJob(id, at: t0 + 120, "failure"))
        #expect(try store.job(id).finishedAt == t0 + 60 && store.job(id).result == .stopped)
        try store.correctJob(id, endedAt: t0 + 90, "success")
        #expect(try store.job(id).finishedAt == t0 + 90 && store.job(id).result == .success)
        #expect(throws: StoreError.notFound) { try store.job(id + 100) }
    }

    @Test func aQueuedAgainJobStartsOver() throws {
        let repo = try store.addRepo()
        let id = try store.addJob(7, of: repo, "failure")
        #expect(try store.addJob(7, of: repo, at: t0 + 600) == id)
        let job = try store.job(id)
        #expect(job.startedAt == t0 + 600 && job.finishedAt == nil && job.result == .running)
    }

    @Test func aJobKeepsItsName() throws {
        let repo = try store.addRepo()
        let id = try store.startJob(
            NewJob(githubID: 7, repoID: repo, runID: 7, workflow: "CI", name: "test (macos)", branch: "main", vm: "vm", image: "ubuntu", cores: 4), at: t0)
        #expect(try store.job(id).name == "test (macos)")
        #expect(try store.job(try store.addJob(8, of: repo)).name.isEmpty, "a job of an older version has none")
    }

    @Test func aJobKeepsWhatItUsedAtMost() throws {
        let new = NewJob(
            githubID: 7, repoID: try store.addRepo(), runID: 7, workflow: "CI", branch: "main", vm: "vm", image: "ubuntu", cores: 4)
        func read(_ second: Double, _ used: Int64, _ cpu: Double?, of vm: String = "vm") throws {
            try store.addSamples(host: nil, vms: [VMSample(at: t0 + second, vm: vm, memUsedBytes: used, memLimitBytes: 100, cpuPercent: cpu)])
        }
        let id = try store.startJob(new, at: t0)
        for (second, used, cpu) in [(-5, 10, nil), (30, 80, 150), (60, 70, 320), (200, 99, 390)] as [(Double, Int64, Double?)] {
            try read(second, used, cpu)
        }
        try read(30, 98, 380, of: "another")
        #expect(try store.job(id).usage == nil)
        try store.finishJob(id, at: t0 + 60, .cancelled)
        #expect(try store.job(id).usage == JobUsage(memPeakBytes: 80, memLimitBytes: 100, cpuPeakPercent: 320, cores: 4))
        #expect(try store.jobs(JobQuery(measured: true), limit: 9).isEmpty, "it neither passed nor failed")
        try store.correctJob(id, endedAt: t0 + 200, "success")
        #expect(try store.job(id).usage?.memPeakBytes == 99 && store.jobs(JobQuery(measured: true), limit: 9).map(\.id) == [id])
        #expect(try store.startJob(new, at: t0 + 900) == id)
        try store.finishJob(id, at: t0 + 930, "success")
        #expect(try store.job(id).usage == nil && store.jobs(JobQuery(measured: true), limit: 9).isEmpty)
    }

    @Test func pages() throws {
        let (a, b) = (try store.addRepo("o/a"), try store.addRepo("o/b"))
        let jobs = [
            try store.addJob(1, of: a, "success"), try store.addJob(2, of: a, "failure"), try store.addJob(3, of: b, "success"),
            try store.addJob(4, of: a), try store.addJob(5, of: a, at: t0 - 3600, minutes: 90, .drained),
            try store.addJob(6, of: a, at: t0 + 3600, "success"),
        ]
        var (query, paged) = (JobQuery(), [Int64]())
        while case let page = try store.jobs(query, limit: 2), !page.isEmpty {
            paged += page.map(\.id)
            query.after = page.last!.id
        }
        #expect(paged == [3, 5, 4, 2, 1, 0].map { jobs[$0] })

        func ids(_ query: JobQuery) throws -> [Int] { try store.jobs(query, limit: 10).map { jobs.firstIndex(of: $0.id)! } }
        #expect(try ids(JobQuery(repoId: b)) == [2])
        #expect(try ids(JobQuery(repoId: a, result: .success)) == [5, 0])
        #expect(try ids(JobQuery(result: .failure)) == [1])
        #expect(try ids(JobQuery(result: .stopped)) == [4])
        #expect(try ids(JobQuery(result: .running)) == [3])
        #expect(try ids(JobQuery(result: .success, after: jobs[2])) == [0])
        #expect(throws: StoreError.notFound) { try store.jobs(JobQuery(after: 999), limit: 1) }
    }

    @Test func theLastFinishComesFirst() throws {
        let (a, b) = (try store.addRepo("o/a"), try store.addRepo("o/b"))
        try store.addJob(1, of: a, minutes: 60, .cancelled)
        try store.addJob(2, of: a, at: t0 + 600, "success")
        try store.addJob(3, of: a, at: t0 + 1200, "failure")
        try store.addJob(4, of: a, at: t0 + 1800)
        try store.addJob(5, of: b, at: t0 + 3000, "success")
        #expect(try store.finishedJobs(limit: 2).map(\.githubID) == [1, 5])
        #expect(try store.finishedJobs(ofRepo: a, limit: 2).map(\.githubID) == [1, 3])
        #expect(try store.finishedJobs(ofRepo: 99, limit: 2).isEmpty)
        #expect(try store.openJobs().map(\.githubID) == [4])
    }

    @Test func forgettingKeepsWhatRuns() throws {
        let repo = try store.addRepo()
        try store.addJob(1, of: repo, at: t0 - 100, "success")
        try store.addJob(2, of: repo, at: t0 - 100)
        try store.addJob(3, of: repo, "failure")
        try store.forgetJobs(before: t0)
        #expect(try store.jobs(JobQuery(), limit: 9).map(\.githubID) == [2, 3])
    }

    /// In Berlin, 25 October 2026 has 25 hours.
    @Test func aDayCanHaveAnHourMore() throws {
        let repo = try store.addRepo("o/a")
        func at(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }
        try store.addJob(1, of: repo, at: at("2026-10-24T22:30:00Z"), "success")
        try store.addJob(2, of: repo, at: at("2026-10-25T22:30:00Z"), "success")
        try store.addJob(3, of: repo, at: at("2026-10-25T23:00:00Z"), "failure")
        let days = [("2026-10-25", "2026-10-24T22:00:00Z"), ("2026-10-26", "2026-10-25T23:00:00Z")]
        #expect(try store.jobsPerDay(days.map { (date: $0, start: try at($1)) }).map(\.day) == [
            Day(date: "2026-10-25", success: 2, failure: 0, other: 0), Day(date: "2026-10-26", success: 0, failure: 1, other: 0),
        ])
        #expect(try store.jobsPerDay([]).isEmpty)
    }

    @Test func daysBeginAtLocalMidnight() throws {
        let (a, b) = (try store.addRepo("o/a"), try store.addRepo("o/b"))
        let offset = 2 * 3600
        /// A time of day in November 2026 on a clock two hours before UTC.
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let seconds = (day - 1) * 86_400 + hour * 3600 + minute * 60 - offset
            return Date(timeIntervalSince1970: 1_793_491_200 + Double(seconds))
        }
        try store.addJob(1, of: a, at: at(14, 0, 30), "success")
        try store.addJob(2, of: a, at: at(14, 1), minutes: 3, "failure")
        try store.addJob(3, of: b, at: at(13, 23, 30), .cancelled)
        try store.addJob(4, of: b, at: at(14, 11))
        try store.addJob(5, of: a, at: at(1, 11), "success")
        let days = (2...14).map { (date: String(format: "2026-11-%02d", $0), start: at($0, 0)) }
        #expect(try store.jobsPerDay(days) == [
            RepoDay(repoID: b, day: Day(date: "2026-11-13", success: 0, failure: 0, other: 1)),
            RepoDay(repoID: a, day: Day(date: "2026-11-14", success: 1, failure: 1, other: 0)),
            RepoDay(repoID: b, day: Day(date: "2026-11-14", success: 0, failure: 0, other: 1)),
        ])

        let tallies = try store.tallies(since: at(2, 0))
        #expect(tallies == [
            a: JobTally(total: 2, success: 1, failure: 1, stopped: 0, running: 0, seconds: 240),
            b: JobTally(total: 2, success: 0, failure: 0, stopped: 1, running: 1, seconds: 60),
        ])
        var all = JobTally()
        for tally in tallies.values { all += tally }
        #expect(all.stats(days: 14) == JobStats(days: 14, total: 4, success: 1, failure: 1, stopped: 1, other: 0, running: 1, avgSeconds: 100))
        #expect(JobTally(total: 1, running: 1).stats(days: 14).avgSeconds == 0)
        #expect(try store.tallies(since: at(15, 0)).isEmpty)
    }

    @Test func everyConclusionOfGitHubHasAResult() throws {
        let repo = try store.addRepo()
        let words: [Conclusion?] = ["success", "failure", "timed_out", .cancelled, .drained, "skipped", .unknown, .vmExited, nil]
        for (place, word) in words.enumerated() { try store.addJob(Int64(place + 1), of: repo, at: t0 + Double(place), word) }
        let results = try store.jobs(JobQuery(), limit: 20).sorted { $0.githubID < $1.githubID }.map(\.result)
        #expect(results == [.success, .failure, .failure, .stopped, .stopped, .skipped, .unknown, .unknown, .running])
        // The filter and the numbers see the same results.
        for result in Set(results) {
            let count = results.filter { $0 == result }.count
            #expect(try store.jobs(JobQuery(result: result), limit: 20).count == count, "\(result)")
        }
        let tally = try #require(try store.tallies(since: t0)[repo])
        #expect(tally == JobTally(total: 9, success: 1, failure: 2, stopped: 2, running: 1, seconds: tally.seconds))
    }
}

@Suite struct ReadingStoreTests {
    let store = try! Store.empty()

    private func host(_ seconds: Double, cpu: Double? = nil, free: Double = 50, vms: Int = 0, _ pressure: Pressure = .normal) -> HostSample {
        HostSample(at: t0 + seconds, pressure: pressure, freePercent: free, swapUsedBytes: 0, runningVMs: vms, cpuPercent: cpu)
    }
    private func vm(_ seconds: Double, _ name: String, cpu: Double? = nil, used: Int64 = 1) -> VMSample {
        VMSample(at: t0 + seconds, vm: name, memUsedBytes: used, memLimitBytes: 10, cpuPercent: cpu)
    }
    /// Rows from before the CPU columns.
    private func addOldRow(_ seconds: Double, vmCPU: Double?) throws {
        try store.use { database in
            try database.run(
                "INSERT INTO host_samples (ts, pressure, free_percent, swap_used_bytes, running_vms) VALUES (?, 'normal', 40, 0, ?)",
                t0 + seconds, vmCPU == nil ? 0 : 1)
            guard let vmCPU else { return }
            try database.run(
                "INSERT INTO vm_samples (ts, vm_name, mem_used_bytes, mem_limit_bytes, cpu_percent) VALUES (?, 'gha-old', 1, 2, ?)",
                t0 + seconds, vmCPU)
        }
    }

    @Test func anUnknownReadingIsNotAZero() throws {
        try addOldRow(0, vmCPU: 0)
        try addOldRow(10, vmCPU: 150)
        try store.addSamples(host: host(20, cpu: 37.5, free: 30, vms: 2, .warn), vms: [vm(20, "gha-1")])
        try store.addSamples(host: host(30), vms: [vm(30, "gha-1", cpu: 0)])
        let hosts = try store.hostSamples(since: t0)
        #expect(hosts.map(\.cpuPercent) == [nil, nil, 37.5, nil])
        #expect(hosts[2] == host(20, cpu: 37.5, free: 30, vms: 2, .warn))
        #expect(try store.latestHostSample() == host(30))
        // An old zero was a first reading, a new one is a real zero.
        #expect(try store.vmSamples(since: t0).map(\.cpuPercent) == [nil, 150, nil, 0])
        #expect(try store.latestVMSamples(since: t0 + 20) == [vm(30, "gha-1", cpu: 0)])
        #expect(try store.latestVMSamples(since: t0 + 31).isEmpty)
    }

    @Test func samplesOfOneVM() throws {
        for step in 0..<5 {
            try store.addSamples(host: nil, vms: [vm(Double(step) * 30, "gha-a", used: Int64(step)), vm(Double(step) * 30, "gha-ab", used: 100)])
        }
        let found = try store.vmSamples(of: "gha-a", from: t0 + 30, through: t0 + 90)
        #expect(found.map(\.memUsedBytes) == [1, 2, 3])
    }

    @Test func pointsWeighReadingsByTheirTime() throws {
        // Minute 0: readings 10 s apart with two VMs. Minute 1: readings
        // 30 s apart without a VM. Minute 2: old rows. Minute 3: both.
        for (step, cpu) in [20.0, 40, 60].enumerated() {
            let at = Double(10 + 10 * step)
            try store.addSamples(
                host: host(at, cpu: cpu, vms: 2),
                vms: [vm(at, "gha-a", cpu: step > 0 ? 100 * Double(step + 1) : nil), vm(at, "gha-b", cpu: 50)])
        }
        for at in [60.0, 90] { try store.addSamples(host: host(at, cpu: 5), vms: []) }
        try addOldRow(120, vmCPU: 0)
        try addOldRow(150, vmCPU: nil)
        try addOldRow(180, vmCPU: 0)
        try store.addSamples(host: host(210, cpu: 12), vms: [])

        let points = try store.hostSeries(from: t0, to: t0 + 600, points: 10)
        #expect(points.count == 4)
        // The first reading weighs 30 s, the next two 10 s each.
        #expect(abs(points[0].cpuPercent! - 32) < 1e-9 && points[0].cpuPeakPercent == 60)
        #expect(abs(points[0].jobsCPUPercent! - 150) < 1e-9)
        #expect(points[1].cpuPercent == 5 && points[1].cpuPeakPercent == 5 && points[1].jobsCPUPercent == 0)
        #expect(points[2].cpuPercent == nil && points[2].jobsCPUPercent == nil)
        #expect(points[3].cpuPercent == 12 && points[3].jobsCPUPercent == 0)
    }

    @Test func aDayFitsInAFewPoints() throws {
        try store.use { database in
            try database.transaction {
                for at in stride(from: 0, to: 86_400, by: 30) {
                    try database.run(
                        """
                        INSERT INTO host_samples (ts, pressure, free_percent, swap_used_bytes, running_vms, cpu_percent) VALUES (?, ?, 40, 0, 2, 10)
                        """, t0 + Double(at), at > 82_800 ? "critical" : "normal")
                }
            }
        }
        let points = try store.hostSeries(from: t0, to: t0 + 86_400, points: 300)
        #expect(points.count == 300)
        #expect(points.first?.pressure == .normal && points.last?.pressure == .critical && points[0].runningVMs == 2)
        #expect(points.map(\.at) == points.map(\.at).sorted())
        #expect(points.allSatisfy { abs($0.cpuPercent! - 10) < 1e-9 })
    }

    @Test func forgettingOldOnes() throws {
        for at in [-1.0, 0, 5] { try store.addSamples(host: host(at), vms: [vm(at, "gha-1")]) }
        try store.forgetSamples(before: t0)
        #expect(try store.hostSamples(since: t0 - 10).count == 2)
        #expect(try store.vmSamples(since: t0 - 10).count == 2)
    }
}

@Suite struct EventStoreTests {
    let store = try! Store.empty()

    private func ids(_ query: EventQuery = EventQuery(), limit: Int = 50) throws -> [Int64] { try store.events(query, limit: limit).map(\.id) }

    /// Every three of them share a second, so only the id tells their order.
    private func seed(_ count: Int) throws {
        for step in 0..<count { try store.addEvent([.setup, .vm, .vmFailed][step % 3], "m\(step + 1)", at: t0 + Double(step / 3)) }
    }

    @Test func theNewestComesFirst() throws {
        try seed(9)
        try store.addEvent(.token, "old", at: t0 - 100)
        #expect(try ids() == [9, 8, 7, 6, 5, 4, 3, 2, 1, 10])
        #expect(try ids(EventQuery(group: .setup)) == [7, 4, 1, 10])
        #expect(try ids(EventQuery(group: .jobs)) == [9, 8, 6, 5, 3, 2])
        #expect(try ids(EventQuery(group: .runner)).isEmpty)
        #expect(try ids(EventQuery(group: .setup, after: 7)) == [4, 1, 10])
        let first = try store.events(limit: 1)[0]
        #expect(first.text == "m9" && first.kind == .vmFailed && first.at == t0 + 2)
        #expect(throws: StoreError.notFound) { try ids(EventQuery(after: 999)) }
    }

    @Test func pagesCutThroughASecond() throws {
        try seed(10)
        var (query, paged) = (EventQuery(), [Int64]())
        while case let page = try ids(query, limit: 4), !page.isEmpty {
            paged += page
            query.after = page.last
        }
        #expect(paged == Array((1...10).reversed()))
    }

    @Test func alertsReadOnFromTheirLastEvent() throws {
        #expect(try store.newestEventID() == 0 && store.lastAlertedEvent() == nil)
        try seed(3)
        #expect(try store.events(after: 1, limit: 10).map(\.id) == [2, 3])
        try store.saveLastAlertedEvent(3)
        #expect(try store.newestEventID() == 3 && store.lastAlertedEvent() == 3)
        try store.forgetEvents(before: t0 + 1)
        #expect(try ids().isEmpty)
    }

    @Test func alertStates() throws {
        #expect(try store.alertState("ram") == AlertState(key: "ram"))
        try store.save(AlertState(key: "ram", active: true, lastSentAt: t0))
        try store.save(AlertState(key: "ram", active: false, lastSentAt: t0 + 5))
        #expect(try store.alertStates() == [AlertState(key: "ram", active: false, lastSentAt: t0 + 5)])
    }

    @Test func runs() throws {
        #expect(try store.lastStart() == nil)
        let first = try store.startRun(at: t0)
        _ = try store.startRun(at: t0 + 60)
        try store.endRun(first, at: t0 + 30)
        #expect(try store.lastStart() == t0 + 60)
    }

    @Test func marksTellWhatIsNew() throws {
        #expect(try store.marks() == StoreMarks())
        let repo = try store.addRepo()
        try store.addJob(1, of: repo, "success")
        let running = try store.addJob(2, of: repo)
        try store.addSamples(
            host: HostSample(at: t0 + 7, pressure: .normal, freePercent: 1, swapUsedBytes: 0, runningVMs: 0, cpuPercent: nil),
            vms: [VMSample(at: t0 + 5, vm: "v", memUsedBytes: 0, memLimitBytes: 0, cpuPercent: nil)])
        try seed(2)
        let start = Int64(t0.timeIntervalSince1970)
        #expect(try store.marks() == StoreMarks(
            newestJob: running, openJobs: 1, newestFinish: start + 60, finishedJobs: 1, newestVMSample: start + 5, newestHostSample: start + 7, newestEvent: 2))
    }

    /// The engine asks this every 2 seconds while an app is open.
    @Test func whatTheEngineReadsOftenUsesAnIndex() throws {
        let plans = try PlanReader(store).plans { store in
            _ = try store.marks()
            _ = try store.events(EventQuery(group: .jobs), limit: 50)
            _ = try store.events(limit: 50)
            _ = try store.finishedJobs(ofRepo: 1, limit: 5)
            _ = try store.finishedJobs(limit: 5)
            _ = try store.latestVMSamples(since: t0)
            _ = try store.latestHostSample()
        }
        #expect(plans.count >= 7)
        for (statement, plan) in plans {
            let scans = plan.filter { $0.hasPrefix("SCAN") && !$0.contains("INDEX") && $0 != "SCAN CONSTANT ROW" && !$0.contains("json_each") }
            #expect(scans.isEmpty, "\(statement)")
        }
    }
}

/// Finds out how SQLite runs the statements of a piece of work.
private struct PlanReader {
    let store: Store
    init(_ store: Store) { self.store = store }

    func plans(_ work: (Store) throws -> Void) throws -> [(String, [String])] {
        final class Seen { var statements: [String] = [] }
        let seen = Seen()
        let context = Unmanaged.passUnretained(seen).toOpaque()
        try store.use { database in
            _ = sqlite3_trace_v2(database.handle, UInt32(SQLITE_TRACE_STMT), { _, context, statement, _ in
                Unmanaged<Seen>.fromOpaque(context!).takeUnretainedValue().statements.append(String(cString: sqlite3_sql(OpaquePointer(statement))))
                return 0
            }, context)
        }
        try work(store)
        return try store.use { database in
            sqlite3_trace_v2(database.handle, 0, nil, nil)
            return try Set(seen.statements).map { ($0, try database.rows("EXPLAIN QUERY PLAN \($0)") { $0[3] as String }) }
        }
    }
}
