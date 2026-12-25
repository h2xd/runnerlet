import Observation
import ServiceManagement

/// Opens the app when the user logs in. macOS keeps the choice, and the user
/// can also change it in System Settings.
@MainActor @Observable
public final class LoginItem {
    public enum State: Equatable, Sendable {
        case on, off
        /// The user turned it off in System Settings, so only they can turn it on.
        case blocked
    }

    public private(set) var state: State
    public private(set) var problem: String?

    /// False for an item that only looks like one.
    @ObservationIgnored private let isReal: Bool

    public init() { (state, isReal) = (Self.now, true) }

    /// For development and for pictures: changes nothing on this Mac.
    public init(showing state: State) { (self.state, isReal) = (state, false) }

    private static var now: State {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .blocked
        default: .off
        }
    }

    public func refresh() { if isReal { state = Self.now } }

    public func set(_ isOn: Bool) {
        problem = nil
        guard isReal else { return state = isOn ? .on : .off }
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = error.localizedDescription
        }
        refresh()
    }

    public func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
