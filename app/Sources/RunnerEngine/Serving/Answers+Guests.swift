import Foundation
import RunnerWire

extension Answers {
    func invite() async throws -> Invitation {
        let invitation = try await guests.invite(at: clock.now)
        note("invited another Mac to watch")
        return invitation
    }

    func removeGuest(_ id: UUID) async throws -> Done {
        let name = try guests.book.guests(at: clock.now).first { $0.id == id }?.name
        try guests.book.remove(id, at: clock.now)
        guard let name else { return Done(message: "The invitation does not work any more.") }
        await changes.hangUpWatchers()
        note("\(name) may not watch any more")
        return Done(message: "\(name) may not watch any more.")
    }
}
