import Foundation
import Observation

/// The links to all the Macs in the settings.
@MainActor @Observable
public final class Fleet {
    public private(set) var links: [MachineLink] = []
    @ObservationIgnored private let makeLink: (Machine) -> MachineLink

    public init(makeLink: @escaping (Machine) -> MachineLink = { MachineLink($0) }) {
        self.makeLink = makeLink
    }

    /// Follows the settings. A Mac with the same route keeps its connection.
    public func follow(_ machines: [Machine]) {
        let old = links
        let next = machines.map { machine in
            if let same = old.first(where: { $0.id == machine.id && $0.machine.route == machine.route }) {
                same.machine = machine
                return same
            }
            let link = makeLink(machine)
            link.start()
            return link
        }
        for link in old where !next.contains(where: { $0 === link }) { link.stop() }
        links = next
    }

    public func retryNow() { for link in links where !link.isOnline { link.retryNow() } }

    public subscript(id: Machine.ID?) -> MachineLink? { links.first { $0.id == id } }
}
