@testable import StewardSwift
import SwiftParser
import Testing

/// A source in which a comment or literal that starts after a bare-slash
/// regex literal, on its line, runs onto later lines is refused.
@Suite("Regex lines")
struct RegexLinesTests {
    /// Sources refused, with the line of the regex literal.
    static let refused: [(String, Int)] = [
        ("#if compiler(>=99)\nlet r = /a\"/ /* \"\n#endif\nclass Later {}\n#if compiler(>=99)\n// */\n#endif\n", 2),
        ("#if compiler(>=99)\nlet r = /a\"/ /* \"\n#endif\nclass Later {}\n#if compiler(>=99)\n*/\n#endif\n", 2),
        ("func g(_ op: (Int, Int) -> Int, _ s: String) {}\n"
            + "func f() { g(/,\"/ /* \")\n}\nclass Later {}\n// */ ) }\n", 2),
        ("let r = /a/ /* open\nclass Later {}\n*/\n", 1),
        ("let r = /a/ /** open\nclass Later {}\n*/\n", 1),
        ("let r = /a/; let s = \"\"\"\nclass Later {}\n\"\"\"\n", 1),
        ("let r = /a/; let t = #/\nclass Later {}\n/#\n", 1),
        // After a literal that closes on the line.
        ("let r = /a/; let s = \"b\" /* open\nclass Later {}\n*/\n", 1),
        ("#if compiler(>=99)\nlet r = /a\"/; let s = \"b\" /* \"\n#endif\nclass Later {}\n"
            + "#if compiler(>=99)\n// */\n#endif\n", 2),
        // A carriage return ends a line too.
        ("let r = /a/ /* open\rclass Later {}\r*/\r", 1),
        ("let a = /x/\nlet r = /a/ /* open\nclass Later {}\n*/\n", 2),
    ]

    /// Sources read.
    static let read: [String] = [
        "let r = /[a-z]+/\nclass Kept {}\n",
        "let r = /a/ // a comment\nclass Kept {}\n",
        "let r = /a/ /* closed */\nclass Kept {}\n",
        "let r = /a/ /* closed */ ; let s = \"x\"\nclass Kept {}\n",
        // In a string that starts before it.
        "let s = \"\"\"\n\\(/a/) /* \nclass Kept {}\n\"\"\"\n",
        // An extended literal reads alike.
        "let r = #/a/# /* open\nclass X {}\n*/\n",
        // The source ends on its line.
        "let r = /a/ /* closed */",
        // On one line, after other comments.
        "/* before\n*/ let r = /a/\nclass Kept {}\n",
        // A literal or comment that starts on the next line.
        "let rs = [\n    /a/,\n    /b/,\n]\n",
        "let xs = [/a/,\n\"\"\"\nclass Kept {}\n\"\"\"]\n",
        "let xs = [/a/,\n#/\nclass Kept {}\n/#]\n",
        "let r = /a/\n/* a\ncomment */\nclass Kept {}\n",
        // What the parser doesn't take for a regex.
        "#if compiler(>=99)\nlet r = /a//*\n#endif\nclass Later {}\n#if compiler(>=99)\n*/\n#endif\n",
        "#if compiler(>=99)\nlet r = /a#endif// \"\"\"\nclass Later {}\n#if compiler(>=99)\n// \"\"\"\n#endif\n",
    ]

    @Test("a comment or literal after a /…/ literal that runs onto later lines refuses the source", arguments: refused)
    func refusesAcrossLines(source: String, line: Int) {
        #expect(throws: SwiftFile.Refusal.regexFollowedAcrossLines(line: line)) {
            try SwiftFile(source: source, path: "A.swift")
        }
    }

    @Test("a /…/ literal whose line ends in plain code, or in what started before it, is read", arguments: read)
    func readsOtherwise(source: String) throws {
        _ = try SwiftFile(source: source, path: "A.swift")
    }

    @Test(
        "a file of many regex literals is checked in linear time: 16,000 take under seven times 4,000's",
        arguments: ["\n", ";", "; "]
    )
    func manyRegexes(separator: String) {
        let checking = { (count: Int) -> () -> Int? in
            // On lines of their own, or all on one line, with no line feed
            // at the end.
            let source = (0..<count).map { "let r\($0) = /a/" }.joined(separator: separator)
            let tree = Parser.parse(source: source)
            let nodes = Array(tree.preorder())
            let lines = SourceLines(source: source)
            return { RegexLines.firstFollowedAcrossLines(in: nodes, source: source, lines: lines) }
        }
        let (quarter, full) = (checking(4_000), checking(16_000))
        #expect(full() == nil)
        // The faster of five, each way, taken in turns. A linear check
        // takes four times as long for four times the literals; a search
        // from the root for each would take sixteen.
        let clock = ContinuousClock()
        let rounds = (0..<5).map { _ in (clock.measure { _ = quarter() }, clock.measure { _ = full() }) }
        let (quarterTime, fullTime) = (rounds.map(\.0).min() ?? .zero, rounds.map(\.1).min() ?? .zero)
        #expect(fullTime < quarterTime * 7, "\(fullTime) for 16,000 literals, \(quarterTime) for 4,000")
    }

    @Test("the refusal says where, and what to move")
    func description() {
        #expect("\(SwiftFile.Refusal.regexFollowedAcrossLines(line: 7))" == """
            Line 7 has a `/…/` literal followed by a comment or literal that runs onto later lines, so the \
            lines after it can't be read reliably. Put the comment or literal on a line of its own.
            """)
    }
}
