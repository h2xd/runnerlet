import RunnerWire

/// Brings messages to a phone. No error text ever holds its address or its
/// keys.
protocol Notifier: Sendable {
    /// Throws a `PushError` when the message did not get through.
    func send(_ message: PushMessage, to phone: PhonePass) async throws
}

struct PushMessage: Sendable, Equatable {
    /// How loud the phone is about it. A low one makes no sound.
    enum Priority: String, Sendable { case low, normal, high }

    var title: String
    var body: String
    var priority: Priority
}

enum PushError: Error, Equatable {
    /// The phone takes no messages any more: its user turned them off or
    /// deleted the page.
    case gone
    case refused(String)
    case unreachable(String)
}
