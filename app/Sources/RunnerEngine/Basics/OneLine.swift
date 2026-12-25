import RunnerWire

extension String {
    /// Text that others wrote, as one line that shows all that is in it. A
    /// name on GitHub is free text from whoever can push. Some characters in
    /// it would begin a new line in the log, or turn around the words next to
    /// it. A text that is cut is too long to be searched by a `JobPattern`.
    func line(upTo length: Int = JobPattern.longestName) -> String {
        var line = ""
        for scalar in unicodeScalars {
            if scalar.isVisible {
                line.unicodeScalars.append(scalar)
            } else if scalar.properties.isWhitespace {
                line += " "
            }
        }
        guard line.utf16.count > length else { return line }
        return String(decoding: line.utf16.prefix(length), as: UTF16.self) + "…"
    }
}
