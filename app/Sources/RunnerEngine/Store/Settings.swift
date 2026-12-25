import Foundation
import RunnerWire

private enum SettingKey: String {
    case maxVMs = "run.max_vms"
    case memory = "run.mem"
    case cpus = "run.cpus"
    case pollSeconds = "run.poll_seconds"
    case jobPattern = "run.job_pattern"
    case leavesMatches = "run.leaves_matches"
    case alertSetup = "alerts.setup"
    case alertVM = "alerts.vm"
    case alertLifecycle = "alerts.lifecycle"
    case alertPressure = "alerts.pressure"
    case alertImage = "alerts.image"
    case lastAlertedEvent = "alerts.last_event_id"
    case pausePlan = "pause.plan"
}

/// What is written in the settings table. A value that was never saved, or
/// that cannot be read, is not there.
private struct Settings {
    var values: [String: String] = [:]

    subscript<T: LosslessStringConvertible>(_ key: SettingKey) -> T? {
        get { values[key.rawValue].flatMap(T.init) }
        set { values[key.rawValue] = newValue?.description }
    }
}

extension Store {
    private func settings() throws -> Settings {
        let rows = try use { try $0.rows("SELECT key, value FROM settings") { ($0[0] as String, $0[1] as String) } }
        return Settings(values: Dictionary(uniqueKeysWithValues: rows))
    }

    private func save(_ settings: Settings) throws {
        try use { database in
            try database.transaction {
                for (key, value) in settings.values {
                    try database.run(
                        "INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value", key, value)
                }
            }
        }
    }

    func runSettings() throws -> RunSettings {
        let saved = try settings()
        let standard = RunSettings()
        return RunSettings(
            maxVms: saved[.maxVMs] ?? standard.maxVms, memory: saved[.memory] ?? standard.memory, cpus: saved[.cpus] ?? standard.cpus,
            pollSeconds: saved[.pollSeconds] ?? standard.pollSeconds, jobPattern: saved[.jobPattern] ?? standard.jobPattern,
            leavesMatches: saved[.leavesMatches] ?? standard.leavesMatches)
    }

    func save(_ run: RunSettings) throws {
        let run = try run.checked()
        var settings = Settings()
        settings[.maxVMs] = run.maxVms
        settings[.memory] = run.memory
        settings[.cpus] = run.cpus
        settings[.pollSeconds] = run.pollSeconds
        settings[.jobPattern] = run.jobPattern
        settings[.leavesMatches] = run.leavesMatches
        try save(settings)
    }

    func alertSettings() throws -> AlertSettings {
        let saved = try settings()
        let standard = AlertSettings()
        return AlertSettings(
            setupProblems: saved[.alertSetup] ?? standard.setupProblems, vmTrouble: saved[.alertVM] ?? standard.vmTrouble,
            pressure: saved[.alertPressure] ?? standard.pressure, lifecycle: saved[.alertLifecycle] ?? standard.lifecycle,
            imageUpdated: saved[.alertImage] ?? standard.imageUpdated)
    }

    func save(_ alerts: AlertSettings) throws {
        var settings = Settings()
        settings[.alertSetup] = alerts.setupProblems
        settings[.alertVM] = alerts.vmTrouble
        settings[.alertPressure] = alerts.pressure
        settings[.alertLifecycle] = alerts.lifecycle
        settings[.alertImage] = alerts.imageUpdated
        try save(settings)
    }

    func pausePlan() throws -> PausePlan {
        let saved: String? = try settings()[.pausePlan]
        return saved.flatMap { try? JSONDecoder().decode(PausePlan.self, from: Data($0.utf8)) } ?? PausePlan()
    }

    func save(_ plan: PausePlan) throws {
        var settings = Settings()
        settings[.pausePlan] = String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
        try save(settings)
    }

    /// The last event that the push messages are through with. Nil before the
    /// first start.
    func lastAlertedEvent() throws -> Int64? { try settings()[.lastAlertedEvent] }

    func saveLastAlertedEvent(_ id: Int64) throws {
        var settings = Settings()
        settings[.lastAlertedEvent] = id
        try save(settings)
    }
}
