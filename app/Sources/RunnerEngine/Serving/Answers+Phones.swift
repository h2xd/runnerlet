import RunnerWire

/// More than one try of the push service takes.
private let sendLimit: Duration = .seconds(20)

extension Answers {
    func addPhone(_ pass: PhonePass) async throws -> Done {
        let phone = try await limited { [phones] in try await phones.add(pass) }
        note("connected \(phone.name) for messages")
        return Done(message: "\(phone.name) is connected.")
    }

    func testPhone(_ id: Phone.ID) async throws -> Done {
        do {
            try await limited { [phones] in try await phones.test(id) }
        } catch StoreError.notFound {
            throw Refusal("This iPhone takes no messages any more, so it is not in the list now. You can add it again.")
        }
        return Done(message: "Sent. Look at your iPhone.")
    }

    func removePhone(_ id: Phone.ID) throws -> Done {
        // The runner takes one out by itself when it takes no more messages.
        let name: String
        do {
            name = try store.phone(id).pass.name
        } catch StoreError.notFound {
            return Done(message: "It gets no more messages.")
        }
        try store.removePhone(id)
        note("removed \(name), which gets no more messages")
        return Done(message: "\(name) gets no more messages.")
    }

    private func limited<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        do {
            return try await withTimeout(sendLimit, work)
        } catch is TimedOut {
            throw Refusal("The message did not get through: it took too long.")
        }
    }
}
