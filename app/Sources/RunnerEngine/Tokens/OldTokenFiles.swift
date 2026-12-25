import Foundation

/// The tokens of an older install, which kept each one in a file named after
/// its id. They are only read.
struct OldTokenFiles {
    let folder: URL

    /// Nil when the token has no file. One that others can read is not used,
    /// as ssh does.
    func secret(of id: Int64) throws -> (text: String, savedAt: Date)? {
        let path = folder.appending(path: "\(id)").path
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw failure(path)
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw failure(path) }
        guard info.st_mode & 0o077 == 0 else { throw Invalid("Others can read the token in \(path). Close it with chmod 600 first.") }
        let text = String(decoding: try file.readToEnd() ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : (text, Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)))
    }

    private func failure(_ path: String) -> Invalid { Invalid("The token in \(path) cannot be read: \(String(cString: strerror(errno))).") }
}
