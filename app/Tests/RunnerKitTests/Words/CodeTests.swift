import Foundation
import RunnerWire
import Testing

@testable import RunnerKit

@Suite struct CodeTests {
    private func pieces(_ line: String, _ language: Code.Language) -> [Code.Piece] { Code(line, language).lines[0] }

    @Test(arguments: [
        (FirstWorkflow.text(label: "mac-mini"), Code.Language.yaml),
        (AgentPrompt(repo: "octo/web", label: "mac-mini", otherImages: ["node"], run: RunSettings()).text, .markdown),
        ("  a  && b -c\n\n# d ", .shell),
    ])
    func thePiecesAreTheTextAgain(text: String, language: Code.Language) {
        let lines = Code(text, language).lines.map { $0.map(\.text).joined() }
        #expect(lines.joined(separator: "\n") == text.trimmingCharacters(in: .newlines))
    }

    @Test func yaml() {
        #expect(pieces("    runs-on: mac-mini", .yaml) == [.init("    "), .init("runs-on", .key), .init(":"), .init(" "), .init("mac-mini", .string)])
        #expect(pieces("- enabled: true", .yaml).last == .init("true", .constant))
        #expect(pieces("  - run: a: b", .yaml).last == .init("a: b", .string), "only the first word is the key")
        #expect(pieces("- https://a.b", .yaml) == [.init("- "), .init("https://a.b", .string)])
        #expect(pieces("  # why", .yaml).last == .init("# why", .comment))
    }

    @Test func shell() {
        let kinds = pieces("container system start && ls -l", .shell).filter { $0.text != " " }.map(\.kind)
        #expect(kinds == [.command, .plain, .plain, .plain, .command, .constant])
    }

    @Test func aFenceInMarkdownHasItsOwnLanguage() {
        let lines = Code("# A `b`\nc `d`\n```yaml\ne: f\n```\ng: h", .markdown).lines
        #expect(lines[0] == [.init("# A `b`", .heading)])
        #expect(lines[1] == [.init("c "), .init("`d`", .string)])
        #expect(lines[2][0].kind == .comment && lines[3][0] == .init("e", .key))
        #expect(lines[5] == [.init("g: h")])
    }
}

@Suite struct AgentPromptTests {
    private func prompt(_ repo: String?, images: [String] = []) -> String {
        AgentPrompt(repo: repo, label: "attic", otherImages: images, run: RunSettings(memory: "4g", cpus: 6)).text
    }

    @Test func saysWhatTheRunnerIs() {
        let text = prompt("octo/web")
        #expect(text.contains("the repository octo/web") && text.contains("`runs-on: attic`"))
        #expect(text.contains("6 cores") && text.contains("4 GB"))
        #expect(text.contains(FirstWorkflow.path) && text.contains(FirstWorkflow.text(label: "attic")))
        #expect(prompt(nil).contains("of this repository "))
    }

    @Test func namesTheOtherImagesOnlyWhenThereAreSome() {
        #expect(prompt(nil, images: ["node", "browser"]).contains("`node`, `browser`") && prompt(nil, images: ["node"]).contains("`runs-on: attic-node`"))
        #expect(!prompt(nil).contains("More images"))
    }

    @Test func asksAboutThePublicFirst() throws {
        let text = prompt(nil)
        let (check, change) = (try #require(text.range(of: "Require approval for all external contributors")), try #require(text.range(of: "Add `\(FirstWorkflow.path)`")))
        #expect(check.lowerBound < change.lowerBound)
    }
}
