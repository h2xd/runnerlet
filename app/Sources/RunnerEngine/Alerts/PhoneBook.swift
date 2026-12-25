import Foundation
import RunnerWire

/// The phones that hear from this engine.
struct PhoneBook: Sendable {
    let store: Store
    let notifier: any Notifier
    let clock: any EngineClock
    let machine: String

    func isEmpty() throws -> Bool { try store.phones().isEmpty }

    func list() throws -> PhoneList {
        PhoneList(phones: try store.phones().map { Phone(id: $0.id, name: $0.pass.name, addedAt: $0.addedAt) })
    }

    /// Saves a phone once a first message got through to it.
    func add(_ pass: PhonePass) async throws -> PhonePass {
        let pass = try pass.checked()
        do {
            try await notifier.send(
                PushMessage(title: "\(pass.name) is connected", body: "\(machine) tells you here when something needs you.", priority: .normal), to: pass)
        } catch PushError.gone {
            throw Invalid("\(pass.name) takes no messages from Runnerlet any more. Open Runnerlet on it, turn them on again and send it once more.")
        } catch {
            throw Invalid("The first message did not get through: \(error.reason).")
        }
        try store.addPhone(pass, at: clock.now)
        return pass
    }

    func test(_ id: PhoneRow.ID) async throws {
        let phone = try store.phone(id)
        do {
            try await send(PushMessage(title: "It works", body: "This is a test from \(machine).", priority: .normal), to: phone)
        } catch PushError.gone {
            throw Invalid("\(phone.pass.name) takes no messages from Runnerlet any more, so it is not in the list now. You can add it again.")
        } catch {
            throw Invalid("The test message did not get through: \(error.reason).")
        }
    }

    /// Sends a message to every phone. Throws when none of them got it.
    func tell(_ message: PushMessage) async throws {
        var failure: (any Error)?
        var gotThrough = false
        for phone in try store.phones() {
            do {
                try await send(message, to: phone)
                gotThrough = true
            } catch {
                if Task.isCancelled { throw error }
                Log.warning("message to phone \(phone.id): \(error.reason)")
                failure = error
            }
        }
        if !gotThrough, let failure { throw failure }
    }

    /// Forgets a phone that takes no more messages.
    private func send(_ message: PushMessage, to phone: PhoneRow) async throws {
        do {
            try await notifier.send(message, to: phone.pass)
        } catch PushError.gone {
            try store.removePhone(phone.id)
            try store.addEvent(.setup, "removed \(phone.pass.name), which takes no messages any more", at: clock.now)
            throw PushError.gone
        }
    }
}
