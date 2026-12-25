import Foundation
import RunnerWire

private let jobsPerPage = 50
private let eventsPerPage = 50
private let pointsPerJob = 300
private let pointsPerSeries = 300
private let gone = "This job is no longer in the history."

extension Answers {
    func jobs(_ query: JobQuery) throws -> JobsPage {
        let rows: [JobRow]
        do {
            rows = try store.jobs(query, limit: jobsPerPage + 1)
        } catch StoreError.notFound {
            throw Refusal("The job list has changed. Load it again.")
        }
        let names = try store.repos().names
        return JobsPage(jobs: rows.prefix(jobsPerPage).map { $0.job(named: names) }, more: rows.count > jobsPerPage)
    }

    private func row(ofJob id: Job.ID) throws -> JobRow {
        do {
            return try store.job(id)
        } catch StoreError.notFound {
            throw Refusal(gone)
        }
    }

    func detail(ofJob id: Job.ID) throws -> JobDetail {
        let job = try row(ofJob: id)
        let repos = try store.repos()
        var url: URL?
        if let repo = repos.first(where: { $0.id == job.repoID }), let run = page(ofRunOf: job, in: repo.fullName), job.githubID > 0 {
            url = URL(string: "https://github.com/\(run)/job/\(job.githubID)")
        }
        let now = clock.now
        let samples = try store.vmSamples(
            of: job.vm, from: job.startedAt - .seconds(SnapshotMaker.idleSampling), through: (job.finishedAt ?? now) + .seconds(1))
        let usage = job.usage
        var warns = false
        if job.finishedAt == nil, let last = samples.last, now.since(last.at) <= SnapshotMaker.freshReading { warns = last.nearLimit }
        return JobDetail(
            job: job.job(named: repos.names), vm: job.vm, githubUrl: url,
            memLimitBytes: usage?.memLimitBytes ?? samples.map(\.memLimitBytes).max() ?? 0,
            memPeakBytes: usage?.memPeakBytes ?? samples.map(\.memUsedBytes).max() ?? 0,
            memWarning: warns, points: thinned(samples, to: pointsPerJob))
    }

    private func page(ofRunOf job: JobRow, in repo: String) -> String? { job.runID > 0 ? "\(repo)/actions/runs/\(job.runID)" : nil }

    /// At most `count` points: the highest reading of each run of samples, so
    /// that a short peak still shows.
    private func thinned(_ samples: [VMSample], to count: Int) -> [JobDetail.Point] {
        let size = max(1, (samples.count + count - 1) / count)
        return stride(from: 0, to: samples.count, by: size).map { start in
            let run = samples[start..<min(start + size, samples.count)]
            let top = run.dropFirst().reduce(run[start]) { $1.memUsedBytes > $0.memUsedBytes ? $1 : $0 }
            return JobDetail.Point(at: run[start].at, memUsedBytes: top.memUsedBytes, cpuPercent: top.cpuPercent)
        }
    }

    func steps(ofJob id: Job.ID) async throws -> JobSteps {
        _ = try row(ofJob: id)
        do {
            return JobSteps(steps: try await scheduler.steps(ofJob: id))
        } catch SchedulerError.noToken {
            throw Refusal("This repository has no token, so GitHub cannot be asked for the steps.")
        } catch is VaultError {
            throw Refusal("The runner cannot read the token of this repository now, so GitHub cannot be asked for the steps.")
        } catch GitHubError.refused(404, _) {
            throw Refusal("GitHub does not know this job.")
        } catch let error where error is GitHubError || error is TimedOut {
            Log.warning("read the steps of job \(id): \(error.reason)")
            throw Refusal(error, so: "the steps cannot be shown now")
        }
    }

    /// Runs to its end also when the app goes away, so that no job is left
    /// half cancelled.
    func cancel(job id: Job.ID) async throws -> Done {
        let job = try row(ofJob: id)
        let repo = try store.repos().first { $0.id == job.repoID }
        let run = repo.flatMap { page(ofRunOf: job, in: $0.fullName) }.map(Remedy.github(path:)) ?? .log
        do {
            let answer = try await Task { [scheduler] in try await scheduler.cancel(job: id) }.value
            switch answer {
            case .told: return Done(message: "Cancelled. The VM ended and GitHub was told.")
            case .refused:
                let text = "The job ended here, but the token may not cancel the run on GitHub. Give it “Actions: Read and write”."
                return Done(message: text, remedy: .tokens)
            case .silent:
                let text = "The job ended here, but GitHub did not hear of it, so the run may still show as running there. Cancel it on GitHub."
                return Done(message: text, remedy: run)
            }
        } catch SchedulerError.notRunning {
            return Done(message: "The job had already finished.")
        } catch StoreError.notFound {
            throw Refusal(gone)
        } catch {
            Log.error("cancel job \(id): \(error.reason)")
            throw Refusal("The VM of this job did not end, so the job may go on. Try again, or cancel the run on GitHub.", run)
        }
    }

    func series(_ range: SeriesRange) throws -> Series {
        let span: Duration = switch range {
        case .hour: .hours(1)
        case .day: .days(1)
        case .week: .days(7)
        case .month: .days(30)
        }
        let to = clock.now
        let from = to - span
        let points = try store.hostSeries(from: from, to: to, points: pointsPerSeries).map { point in
            Series.Point(
                at: point.at, cpuPercent: point.cpuPercent, cpuPeakPercent: point.cpuPeakPercent,
                jobsCpuPercent: point.jobsCPUPercent.map { $0 / Double(machine.cores) }, memUsedPercent: 100 - point.freePercent,
                pressure: point.pressure, running: point.runningVMs)
        }
        let gap = max(span * 3 / pointsPerSeries, SnapshotMaker.freshReading)
        return Series(from: from, to: to, gapSeconds: gap.seconds, host: points)
    }

    func events(_ query: EventQuery) throws -> EventsPage {
        do {
            let rows = try store.events(query, limit: eventsPerPage + 1)
            return EventsPage(events: Array(rows.prefix(eventsPerPage)), more: rows.count > eventsPerPage)
        } catch StoreError.notFound {
            throw Refusal("The activity list has changed. Load it again.")
        }
    }
}
