import Foundation

/// A text for a file or a tool, cut into the pieces that get a color.
public struct Code: Equatable, Sendable {
    public enum Language: Equatable, Sendable { case yaml, shell, markdown }

    public struct Piece: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case plain, key, string, constant, command, heading, comment }
        public var text: String
        public var kind: Kind
        public init(_ text: String, _ kind: Kind = .plain) { (self.text, self.kind) = (text, kind) }
    }

    public let text: String
    public let language: Language
    /// Put together, the pieces of a line are the line again.
    public let lines: [[Piece]]

    public init(_ text: String, _ language: Language) {
        (self.text, self.language) = (text, language)
        var fence: Language?
        lines = text.trimmingCharacters(in: .newlines).split(separator: "\n", omittingEmptySubsequences: false).map { line in
            guard language == .markdown else { return Self.pieces(of: line, language) }
            let marks = line.drop { $0 == " " }
            if marks.hasPrefix("```") {
                fence = fence == nil ? (marks.dropFirst(3) == "yaml" ? .yaml : .shell) : nil
                return [Piece(String(line), .comment)]
            }
            return Self.pieces(of: line, fence ?? .markdown)
        }
    }

    private static func pieces(of line: Substring, _ language: Language) -> [Piece] {
        let pieces = switch language {
        case .yaml: yaml(line)
        case .shell: shell(line)
        case .markdown: markdown(line)
        }
        return pieces.filter { !$0.text.isEmpty }
    }

    private static func yaml(_ line: Substring) -> [Piece] {
        let start = line.prefix { $0 == " " || $0 == "-" }
        let rest = line[start.endIndex...]
        if rest.hasPrefix("#") { return [Piece(String(start)), Piece(String(rest), .comment)] }
        guard let colon = rest.firstIndex(of: ":"), rest[..<colon].allSatisfy({ $0.isLetter || $0.isNumber || "-_".contains($0) }),
              rest.index(after: colon) == rest.endIndex || rest[rest.index(after: colon)] == " " else {
            return [Piece(String(start)), Piece(String(rest), rest.isEmpty ? .plain : .string)]
        }
        let value = rest[rest.index(after: colon)...]
        return [Piece(String(start)), Piece(String(rest[..<colon]), .key), Piece(":")] + yamlValue(value)
    }

    private static func yamlValue(_ value: Substring) -> [Piece] {
        let space = value.prefix { $0 == " " }
        let word = value[space.endIndex...]
        let isConstant = ["true", "false", "null"].contains(word) || Double(word) != nil
        return [Piece(String(space)), Piece(String(word), isConstant ? .constant : .string)]
    }

    private static func shell(_ line: Substring) -> [Piece] {
        if line.drop(while: { $0 == " " }).hasPrefix("#") { return [Piece(String(line), .comment)] }
        var isCommand = true
        return line.split(separator: " ", omittingEmptySubsequences: false).enumerated().flatMap { place, word in
            defer { if !word.isEmpty { isCommand = ["&&", "||", "|", ";"].contains(word) } }
            let kind: Piece.Kind = isCommand && !word.isEmpty ? .command : word.hasPrefix("-") ? .constant : .plain
            return [Piece(place == 0 ? "" : " "), Piece(String(word), kind)]
        }
    }

    private static func markdown(_ line: Substring) -> [Piece] {
        if line.hasPrefix("#") { return [Piece(String(line), .heading)] }
        return line.split(separator: "`", omittingEmptySubsequences: false).enumerated().map { place, part in
            place.isMultiple(of: 2) ? Piece(String(part)) : Piece("`\(part)`", .string)
        }
    }
}
