@testable import StewardSwift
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

    @Test("the refusal says where, and what to move")
    func description() {
        #expect("\(SwiftFile.Refusal.regexFollowedAcrossLines(line: 7))" == """
            Line 7 has a `/…/` literal followed by a comment or literal that runs onto later lines, so the \
            lines after it can't be read reliably. Put the comment or literal on a line of its own.
            """)
    }
}
