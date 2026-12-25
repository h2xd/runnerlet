import AppKit
@testable import RunnerKit
@testable import RunnerUI
import RunnerWire
import SwiftUI

// The views for looking at the design, light and dark next to each other.

func picture(_ name: String, size: CGSize, @ViewBuilder _ content: () -> some View) async throws {
    guard isWanted(name) else { return }
    let view = content()
    try await pair(name, size: size) { viewWindow(size, ZStack { Backdrop(); view }) }
}

func sheet(_ name: String, width: CGFloat = 500, height: CGFloat, @ViewBuilder _ content: () -> some View) async throws {
    let view = content()
    try await picture(name, size: CGSize(width: width, height: height)) { view.background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 26, style: .continuous)) }
}

/// The whole window with its sidebar and toolbar.
func page(_ name: String, _ model: AppModel, width: CGFloat = MainView.size.width, height: CGFloat = MainView.size.height) async throws {
    guard isWanted(name) else { return }
    let size = CGSize(width: width, height: height)
    try await pair(name, size: size) { pageWindow(model, size) }
}

func isWanted(_ name: String) -> Bool { wanted.isEmpty || wanted.contains(where: name.hasPrefix) }

/// One window goes to every page of every Mac. It is as small as it can be,
/// and stays as it is.
func walk(_ model: AppModel) async throws {
    guard isWanted("walk") else { return }
    let size = CGSize(width: 760, height: 520)
    let window = MainWindow.make(model)
    window.setContentSize(size)
    window.orderFrontRegardless()
    let links: [MachineLink?] = model.fleet.links.isEmpty ? [nil] : model.fleet.links
    for link in links {
        if let link { model.choose(link) }
        for place in Page.allCases {
            model.go(Place(place))
            for _ in 0..<2 {
                try await Task.sleep(for: .seconds(0.1))
                window.displayIfNeeded()
            }
            let name = "walk to \(place) of \(link?.name ?? "no Mac")"
            guard window.frame.size == size else { throw WrongSize(name: name, size: window.frame.size) }
            if let frame = window.contentView?.superview, let view = tooLarge(frame, size) { throw WrongSize(name: name, size: view.frame.size) }
            guard window.contentMinSize == size else { throw WrongSize(name: "smallest on the \(name)", size: window.contentMinSize) }
        }
    }
    window.close()
}

/// Sets up an engine that has nothing yet, and shows the page of the wizard
/// after each step.
func setupPictures() async throws {
    let model = model([Machine(route: .thisMac, nickname: "Mac mini")])
    try await Task.sleep(for: .seconds(1))
    guard let link = model.link else { return }
    func show(_ name: String) async throws {
        try await sheet("setup-\(name)", width: 700, height: 684) { SetupWizard(link: link, model: model) }
    }
    try await show("0-start")
    let refused = try await link.ask(.addToken(TokenDraft(name: "GitHub", secret: "wrong")))
    try await show("1-token")
    _ = try await link.ask(.replaceToken(refused.id, secret: "demo-90"))
    try await show("2-repo")
    guard let image = try await link.ask(.images).images.first else { return }
    var repo = RepoSettings(owner: "octo-org", name: "storefront", label: "mac-mini", tokenId: refused.id, imageId: image.id)
    // The runner looks at its repositories only now and then.
    if isWanted("setup-2-refused") {
        repo.name = "storefrnt"
        _ = try await link.ask(.addRepo(repo))
        while link.snapshot?.problems.contains(where: { $0.kind == .repoRefused }) != true { try await Task.sleep(for: .seconds(0.5)) }
        try await show("2-refused")
        repo.name = "storefront"
        if let id = try await link.ask(.repos).repos.first?.id { _ = try await link.ask(.updateRepo(id, repo)) }
        while link.snapshot?.problems.contains(where: { $0.kind == .repoRefused }) == true { try await Task.sleep(for: .seconds(0.5)) }
    } else {
        _ = try await link.ask(.addRepo(repo))
    }
    guard isWanted("setup-3") || isWanted("setup-4") || isWanted("setup-overview") else { return }
    try await show("3-image")
    try await page("setup-overview", model)
    _ = try await link.ask(.build(image: image.id))
    try await show("3-building")
    while try await link.ask(.images).images.first?.built != true { try await Task.sleep(for: .seconds(0.5)) }
    try await show("4-job")
}

/// A pause of every kind, with the scene "paused", or one on a Mac without a
/// job.
func pausePictures() async throws {
    let model = model([Machine(route: .thisMac, nickname: "Mac mini")])
    try await Task.sleep(for: .seconds(1))
    guard let link = model.link, let now = link.snapshot else { return }
    func show(_ name: String) async throws {
        try await picture("pause-\(name)-panel", size: CGSize(width: PanelView.width + 2 * PanelView.margin, height: 1000)) { PanelView(model: model) }
        for place in [Page.overview, .pause] {
            model.go(Place(place))
            try await page("pause-\(name)-\(place)", model)
        }
    }
    /// The next poll counts the jobs that wait.
    func change(_ call: EngineCall<Done>, until isDone: (Pause?) -> Bool) async throws {
        _ = try await link.ask(call)
        while !isDone(link.snapshot?.pause) { try await Task.sleep(for: .seconds(0.1)) }
    }
    guard !now.running.isEmpty else {
        try await show("none")
        try await change(.pause(until: .now + 3600, everything: false)) { $0 != nil }
        return try await show("idle")
    }
    try await show("some")
    try await change(.save(PauseRule())) { $0?.only == nil && $0?.waiting ?? 0 > 1 }
    try await show("all")
    try await change(.save(PauseRule(pattern: "nightly|e2e"))) { $0?.only != nil }
    try await change(.pause(until: nil, everything: true)) { $0?.only == nil && $0?.until == nil && $0?.waiting ?? 0 > 1 }
    try await show("open")
    let always = PauseHours(days: Set(Weekday.allCases), start: 0, end: 24 * 60 - 1)
    try await change(.save(PauseRule(usesHours: true, hours: always, pattern: "nightly|e2e"))) { $0 != nil }
    try await change(.resume) { $0 == nil }
    // New hours end what Resume began.
    try await change(.save(PauseRule(usesHours: true, hours: PauseHours(days: always.days, start: 1, end: 0), pattern: "nightly|e2e"))) { $0 != nil }
    try await show("hours")
    let jobs = try await link.ask(.jobs(JobQuery())).jobs
    try await sheet("pause-patterns", width: 560, height: 420) {
        Form {
            ForEach(["", "nightly|(", "nightly|", "^(a+)+$", "no such job", "^octo-org/api"], id: \.self) { pattern in
                Section { PatternPreview(pattern: pattern, jobs: jobs, withoutPattern: "Without a pattern, a pause holds all jobs.") }
            }
        }
            .formStyle(.grouped).scrollContentBackground(.hidden)
    }
}

/// For the scene `picky`: a pattern for the jobs of this Mac.
func rulePictures() async throws {
    let model = model([Machine(route: .thisMac, nickname: "Mac mini")])
    // A problem shows up when it lasts.
    while model.link?.snapshot?.problems.contains(where: { $0.kind == .jobsBehind }) != true { try await Task.sleep(for: .seconds(0.1)) }
    guard let link = model.link else { return }
    try await picture("rule-panel", size: CGSize(width: PanelView.width + 2 * PanelView.margin, height: 760)) { PanelView(model: model) }
    model.go(Place(.overview))
    try await page("rule-overview", model)
    model.go(Place(.limits))
    try await page("rule-limits", model, height: 1040)
    var run = try await link.ask(.runSettings)
    run.leavesMatches = true
    _ = try await link.ask(.save(run))
    try await page("rule-others", model, height: 1040)
}

/// Both sides of an invitation.
func invitationPictures(_ model: AppModel, folder: URL) async throws {
    guard let link = model.link, isWanted("invite") || isWanted("join") else { return }
    try await sheet("invite", width: 600, height: 340) { InviteSheet(link: link) }
    if let guest = try await link.ask(.guests).guests.first(where: { $0.name != nil }) {
        var invitation = try await link.ask(.invite)
        try await sheet("invite-waiting", width: 600, height: 400) { InviteSheet(link: link, invitation: invitation) }
        model.go(Place(.machines))
        try await page("invite-page", model)
        _ = try await link.ask(.removeGuest(invitation.id))
        invitation.id = guest.id
        try await sheet("invite-taken", width: 600, height: 340) { InviteSheet(link: link, invitation: invitation) }
        (invitation.id, invitation.name, invitation.address) = (UUID(), "Mac Studio", "ann@studio.local")
        let file = folder.appending(path: invitation.fileName)
        try invitation.write(to: file)
        try await sheet("join", width: 600, height: 360) { JoinSheet(model: model, file: file) }
        invitation.expiresAt = .now - 60
        try invitation.write(to: file)
        try await sheet("join-old", width: 600, height: 340) { JoinSheet(model: model, file: file) }
        try FileManager.default.removeItem(at: file)
    }
}

/// The way of an iPhone to its first message.
func phonePictures(_ model: AppModel, folder: URL) async throws {
    guard let link = model.link, isWanted("phone") else { return }
    try await sheet("phone-steps", width: 600, height: 380) { AddPhoneSheet(link: link) }
    let file = folder.appending(path: "iPhone.\(Invitation.fileExtension)")
    let somewhere = URL(string: "https://runnerlet.example/")!
    try JSONEncoder().encode(PhonePass(name: "iPhone", page: somewhere, endpoint: somewhere, p256dh: "", auth: "", key: "")).write(to: file)
    try await sheet("phone-found", width: 600, height: 300) { AddPhoneSheet(link: link, file: file) }
    try await sheet("phone-elsewhere", width: 600, height: 240) { AddPhoneSheet(link: nil, file: file) }
    try FileManager.default.removeItem(at: file)
}

/// The texts to copy, and the sheets around tokens and repositories.
func snippetPictures(_ link: MachineLink) async throws {
    let run = RunSettings()
    try await sheet("snippet-workflow", width: 640, height: 460) { SnippetSheet(snippet: .workflow(label: "mac-mini")) {} }
    try await sheet("snippet-prompt", width: 640, height: 560) {
        SnippetSheet(snippet: .prompt(AgentPrompt(repo: "octo-org/storefront", label: "mac-mini", otherImages: ["node"], run: run))) {}
    }
    try await sheet("snippet-command", width: 640, height: 260) { SnippetSheet(snippet: .command("ssh-copy-id -i ~/.ssh/id_ed25519.pub macmini.local")) {} }
    try await sheet("snippet-cards", width: 640, height: 220) {
        HStack(spacing: 12) {
            SnippetCard(snippet: .workflow(label: "mac-mini"))
            SnippetCard(snippet: .prompt(AgentPrompt(repo: nil, label: "mac-mini", run: run)))
        }
        .padding(20)
    }
    try await sheet("sheet-token-new", width: 600, height: 560) { TokenSheet(link: link) }
    let soon = Token(id: 1, name: "work", expiresAt: .now.addingTimeInterval(5 * 86_400), lastStatus: .ok, usedBy: [])
    try await sheet("sheet-token-renew", width: 600, height: 420) { TokenSheet(link: link, token: soon) }
    let (tokens, images) = (try await link.ask(.tokens).tokens, try await link.ask(.images).images)
    try await sheet("sheet-repos-add", width: 600, height: 560) { AddReposSheet(link: link, tokens: tokens, images: images, added: [], like: nil) {} }
    if let repo = try await link.ask(.repos).repos.first {
        try await sheet("sheet-repo-edit", width: 600, height: 460) { RepoSheet(link: link, draft: RepoDraft(repo: repo, settings: repo.settings), tokens: tokens, images: images) {} }
    }
    try await sheet("sheet-image-new", width: 600, height: 560) { ImageSheet(link: link, draft: .next(after: images), canBuild: true) {} }
    if let image = images.last {
        var renamed = image.recipe
        renamed.name += "-2"
        try await sheet("sheet-image-edit", width: 600, height: 560) { ImageSheet(link: link, draft: ImageDraft(image: image, recipe: renamed), canBuild: false) {} }
    }
    try await sheet("sheet-log", width: 760, height: 540) { LogSheet(link: link, shown: ShownLog(id: 1, image: "node", startedAt: .now.addingTimeInterval(-7200))) }
}

func menuBarPictures() throws {
    guard isWanted("menubar") else { return }
    typealias Reading = MenuBarLayout.Source.Reading
    let busy = Reading(busy: 1, slots: 2, cpu: Usage(mac: 0.62, jobs: 0.4), memory: Usage(mac: 0.55, jobs: 0.2))
    let idle = Reading(busy: 0, slots: 2, cpu: Usage(mac: 0.08, jobs: 0), memory: Usage(mac: 0.34, jobs: 0))
    let paused = Reading(busy: 0, slots: 2, cpu: idle.cpu, memory: idle.memory, isPaused: true)
    let full = Reading(busy: 3, slots: 3, cpu: Usage(mac: 0.97, jobs: 0.9), memory: Usage(mac: 0.88, jobs: 0.6))
    let (one, off) = ([MenuBarLayout.Source(name: "Mac mini", reading: busy)], [MenuBarLayout.Source(name: "Mac mini", reading: idle)])
    let many = one + [.init(name: "Lab", reading: full), .init(name: "Studio", reading: nil)]
    var styles: [(MenuBarStyle, [MenuBarLayout.Source])] = []
    func add(_ sources: [MenuBarLayout.Source], _ change: (inout MenuBarStyle) -> Void = { _ in }) {
        var style = MenuBarStyle(); change(&style); styles.append((style, sources))
    }
    add(one); add(off); add(many)
    add(one) { $0.names = .always }
    add(one) { ($0.jobs, $0.cpu, $0.memory) = (.number, .percent, .percent) }
    add(many) { ($0.jobs, $0.cpu, $0.memory) = (.number, .percent, .percent) }
    add(off) { $0.idle = .dim }
    add(off) { $0.idle = .icon }
    for change in [{ _ in }, { $0.idle = .icon }, { $0.idle = .dim }, { $0.colored = true }] as [(inout MenuBarStyle) -> Void] {
        add([.init(name: "Mac mini", reading: paused)], change)
    }
    add(one) { $0.colored = true }
    add(many) { $0.colored = true }
    add(one) { $0.colored = true; ($0.jobs, $0.cpu, $0.memory) = (.number, .percent, .percent) }
    let marks: [MenuBarLayout.Mark] = [
        .init(name: "web", result: .success), .init(name: "api", result: .failure), .init(name: "shop", result: .running),
        .init(name: "blog", result: nil), .init(name: "docs", result: .stopped), .init(name: "old", result: .success, isOnline: false),
    ]

    let images = styles.map { MenuBarImage(layout: MenuBarLayout($0.1, style: $0.0), inks: $0.0.colored ? Paint.shared.inks : nil).image }
        + [false, true].map { colored in
            var style = MenuBarStyle()
            style.colored = colored
            return MenuBarImage(layout: MenuBarLayout(one, marks: marks, style: style), inks: colored ? Paint.shared.inks : nil).image
        }
    let width = images.map(\.size.width).reduce(0, +) + CGFloat(images.count + 1) * 24
    let scale: CGFloat = 2.5
    let canvas = NSImage(size: NSSize(width: width * scale, height: 2 * 34 * scale), flipped: false) { _ in
        for (row, look) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
                (look == .aqua ? NSColor(white: 0.93, alpha: 1) : NSColor(white: 0.13, alpha: 1)).setFill()
                NSRect(x: 0, y: CGFloat(row) * 34 * scale, width: width * scale, height: 34 * scale).fill()
                var x: CGFloat = 24
                for image in images {
                    let box = NSRect(x: x * scale, y: (CGFloat(row) * 34 + 8) * scale, width: image.size.width * scale, height: 18 * scale)
                    if image.isTemplate && look == .darkAqua {
                        NSImage(size: box.size, flipped: false) { rect in
                            image.draw(in: rect); NSColor.white.setFill(); rect.fill(using: .sourceIn); return true
                        }.draw(in: box)
                    } else { image.draw(in: box) }
                    x += image.size.width + 24
                }
            }
        }
        return true
    }
    try saveSharp(canvas, "menubar")
}
