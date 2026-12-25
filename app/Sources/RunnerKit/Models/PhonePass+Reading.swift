import Foundation
import RunnerWire

/// What the page on the phone hands over. This only tells it from other files
/// and texts; the engine checks what is in it.
extension PhonePass {
    public init?(file: URL) {
        guard let data = Data(opened: file) else { return nil }
        self.init(data)
    }

    public init?(text: String) { self.init(Data(text.utf8)) }

    private init?(_ data: Data) {
        guard let pass = try? JSONDecoder.engine.decode(PhonePass.self, from: data) else { return nil }
        self = pass
    }
}

extension Data {
    /// A small file from outside that the user opened.
    init?(opened file: URL) {
        let isOpen = file.startAccessingSecurityScopedResource()
        defer { if isOpen { file.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: file), let data = try? handle.read(upToCount: 16 << 10) else { return nil }
        self = data
    }
}
