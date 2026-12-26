import Foundation
import Observation

/// What the user chose for the app on this Mac.
public struct AppSettings: Codable, Equatable, Sendable {
    public var machines: [Machine] = []
    public var menuBar = MenuBarStyle()
    public var panel = PanelStyle()
    public var colors = ColorMode.standard
    public var widgets: [RepoWidget] = []
    /// The data folder of the version before the app, while its tokens still
    /// lie there as plain files.
    public var oldTokens: URL?
    /// The hint for the limits that the user put away, as its `topic`.
    public var hiddenHint: String?
    /// Whether the app asks GitHub once a day for a new version of itself.
    public var looksForUpdates = true
    /// The newest release that the app heard of.
    public var newestVersion: String?
    /// The release whose hint in the panel the user put away.
    public var hiddenVersion: String?
    public init() {}

    /// Adds a Mac that this one was invited to. When it is there already, it
    /// keeps its place, its name and its widgets, and the result is its older
    /// ID, whose key is of no use any more.
    public mutating func watch(_ machine: Machine) -> Machine.ID? {
        let address = machine.route.host?.lowercased()
        guard let place = machines.firstIndex(where: { $0.route.host?.lowercased() == address }) else {
            machines.append(machine)
            return nil
        }
        let old = machines[place]
        machines[place] = Machine(
            id: machine.id, route: machine.route, nickname: old.nickname.isEmpty ? machine.nickname : old.nickname, inMenuBar: old.inMenuBar)
        for index in widgets.indices where widgets[index].id.machine == old.id { widgets[index].id.machine = machine.id }
        return old.id
    }
}

/// How the menu bar item looks.
public struct MenuBarStyle: Codable, Equatable, Sendable {
    public enum Jobs: String, Codable, CaseIterable, Sendable { case slots, number, off }
    public enum Meter: String, Codable, CaseIterable, Sendable { case bar, percent, off }
    /// Whose CPU and RAM the meters show.
    public enum Scope: String, Codable, CaseIterable, Sendable { case both, jobs, mac }
    /// `automatic` shows names as soon as there is more than one Mac.
    public enum Names: String, Codable, CaseIterable, Sendable { case automatic, always, never }
    public enum Idle: String, Codable, CaseIterable, Sendable { case same, dim, icon }

    public var jobs = Jobs.slots
    public var cpu = Meter.bar
    public var memory = Meter.bar
    public var scope = Scope.both
    public var names = Names.automatic
    public var colored = false
    public var idle = Idle.same
    /// Shows a mark while something waits for the user.
    public var marksToDos = true
    public init() {}
}

/// What the panel shows, from top to bottom.
public struct PanelStyle: Codable, Equatable, Sendable {
    public enum Section: String, Codable, CaseIterable, Sendable, Identifiable {
        case usage, running, repos, recent, history
        public var id: Self { self }
    }
    public struct Row: Codable, Equatable, Sendable, Identifiable {
        public var section: Section
        public var shown = true
        public var id: Section { section }
    }

    public var rows = Section.allCases.map { Row(section: $0) }
    public var recentCount = 3
    public init() {}
}

/// Keeps the settings in the user defaults. The menu bar process and the
/// window process each have a store, and each sees the changes of the other.
@MainActor @Observable
public final class SettingsStore {
    public var value: AppSettings {
        didSet { if value != oldValue, value != Self.load(defaults) { save() } }
    }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var watcher: DefaultsWatcher?
    private static let key = "settings"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        value = Self.load(defaults) ?? AppSettings()
        watcher = DefaultsWatcher(defaults, key: Self.key) { [weak self] in
            Task { @MainActor in self?.readAgain() }
        }
    }

    private static func load(_ defaults: UserDefaults) -> AppSettings? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
    }

    private func readAgain() {
        if let saved = Self.load(defaults), saved != value { value = saved }
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(value), forKey: Self.key)
    }
}

/// Reports every change of one user default, also from other processes.
private final class DefaultsWatcher: NSObject {
    private let defaults: UserDefaults
    private let key: String
    private let changed: @Sendable () -> Void

    init(_ defaults: UserDefaults, key: String, changed: @escaping @Sendable () -> Void) {
        (self.defaults, self.key, self.changed) = (defaults, key, changed)
        super.init()
        defaults.addObserver(self, forKeyPath: key, context: nil)
    }

    deinit { defaults.removeObserver(self, forKeyPath: key) }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        changed()
    }
}

// MARK: Reading settings of another version of the app

// A setting that is missing or unknown gets its default, so that an update
// never throws the other settings away.

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, or fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }

    /// Leaves out the elements that this version does not know.
    func list<T: Decodable>(_ key: Key, or fallback: [T]) -> [T] {
        value(key, or: Optional<[Lenient<T>]>.none)?.compactMap(\.known) ?? fallback
    }
}

private struct Lenient<T: Decodable>: Decodable {
    var known: T?
    init(from decoder: any Decoder) { known = try? T(from: decoder) }
}

extension AppSettings {
    public init(from decoder: any Decoder) throws {
        let from = try decoder.container(keyedBy: CodingKeys.self)
        machines = from.list(.machines, or: machines)
        menuBar = from.value(.menuBar, or: menuBar)
        panel = from.value(.panel, or: panel)
        colors = from.value(.colors, or: colors)
        widgets = from.list(.widgets, or: widgets)
        oldTokens = from.value(.oldTokens, or: oldTokens)
        hiddenHint = from.value(.hiddenHint, or: hiddenHint)
        looksForUpdates = from.value(.looksForUpdates, or: looksForUpdates)
        newestVersion = from.value(.newestVersion, or: newestVersion)
        hiddenVersion = from.value(.hiddenVersion, or: hiddenVersion)
    }
}

extension MenuBarStyle {
    public init(from decoder: any Decoder) throws {
        let from = try decoder.container(keyedBy: CodingKeys.self)
        jobs = from.value(.jobs, or: jobs)
        cpu = from.value(.cpu, or: cpu)
        memory = from.value(.memory, or: memory)
        scope = from.value(.scope, or: scope)
        names = from.value(.names, or: names)
        colored = from.value(.colored, or: colored)
        idle = from.value(.idle, or: idle)
        marksToDos = from.value(.marksToDos, or: marksToDos)
    }
}

extension PanelStyle {
    public init(from decoder: any Decoder) throws {
        let from = try decoder.container(keyedBy: CodingKeys.self)
        let saved = from.list(.rows, or: rows)
        rows = saved + rows.filter { row in !saved.contains { $0.section == row.section } }
        recentCount = from.value(.recentCount, or: recentCount)
    }
}
