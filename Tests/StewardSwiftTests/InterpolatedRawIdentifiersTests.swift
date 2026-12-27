import Testing
@testable import StewardSwift

/// A source with a raw identifier in a string's interpolation that a
/// compiler reads as code is refused.
@Suite("Interpolated raw identifiers")
struct InterpolatedRawIdentifiersTests {
    /// Sources refused, with the line of the raw identifier.
    static let refused: [(String, Int)] = [
        (
            "#if compiler(>=99)\nlet s = \"\\(`a(b`)\" /*\n#endif\nclass Later {}\n"
                + "#if compiler(>=99)\n// */\n#endif\n",
            2,
        ),
        (
            "#if compiler(>=99)\nlet s = \"\\(`a'b`)\" /*\n#endif\nclass Later {}\n"
                + "#if compiler(>=99)\n// */\n#endif\n",
            2,
        ),
        ("let a = 1\nlet s = \"x \\(`a)b`) y\"\n", 2),
        ("let s = \"\"\"\n\\(`a\"b`)\n\"\"\"\n", 2),
        ("let s = \"\\(f(\"\\(`a\\\\b`)\"))\"\n", 1),
        ("let s = \"\\(`a\"\\\"b`)\"\n", 1),
        // A comment's start, in a raw string, a closure and a nested
        // string's interpolation too.
        (
            "#if compiler(>=99)\nlet s = \"\\(`a//b`)\" /*\n#endif\nclass Later {}\n"
                + "#if compiler(>=99)\n// */\n#endif\n",
            2,
        ),
        (
            "#if compiler(>=99)\nlet s = \"\"\"\n\\(`a/*b`)\n\"\"\"\n#endif\nclass Later {}\n"
                + "#if compiler(>=99)\n// */)\n/*\n\"\"\"\n*/\n#endif\n",
            3,
        ),
        ("let s = #\"\\#(`a//b`)\"#\n", 1),
        ("let s = \"\\({ `a//b` }())\"\n", 1),
        ("let s = \"\\(f(\"\\(`a/*b`)\"))\"\n", 1),
        // A raw string's and a multi-line string's opening, which a
        // compiler's scan reads too.
        ("let s = \"\\(`a#\"b\"c`)\"\n", 1),
        ("let s = \"\\(`a\"\"\"\"b`)\"\n", 1),
        // A name after a nested interpolation has closed, in the outer
        // one; each name on its own, though the next would pair it; and
        // the first that isn't read, after one that is.
        ("let s = \"\\(f(\"\\(x)\"), `a(b`)\"\n", 1),
        ("let s = \"\\(`a(b` + `c)d`)\"\n", 1),
        ("let s = \"\"\"\n\\(`a(b)` +\n`c(d`)\n\"\"\"\n", 3),
        // A `)` that closes a parenthesis opened before the name.
        ("let s = \"\\(f(`a)b`))\"\n", 1),
    ]

    @Test(
        "a raw identifier in a string's interpolation holding what a compiler reads as code is refused",
        arguments: refused,
    )
    func refusesReadAsCode(source: String, line: Int) {
        #expect(throws: SwiftFile.Refusal.rawIdentifierReadAsCode(line: line)) {
            try SwiftFile(source: source, path: "A.swift")
        }
    }

    /// Sources read: raw identifiers in interpolations that hold none of
    /// those, and ones that hold them outside an interpolation.
    static let read: [String] = [
        "let `a b` = 1\nlet s = \"\\(`a b`)\"\n",
        // Parentheses and quotes that balance, which a compiler's scan
        // leaves as it found them, and a lone `/`.
        "func `adds (two) numbers`() -> Int { 2 }\nlet t = \"got \\(`adds (two) numbers`())\"\n",
        "let s = \"\\(`a(b)`)\"\n",
        "let s = \"\\(`says \"hi\"`)\"\n",
        "let s = \"\\(`it is 'x' ok`)\"\n",
        "let s = \"\\(`a/b`)\"\n",
        "let s = \"\\(`a\"\"b`)\"\n",
        "let s = \"\\(`if`)\"\n",
        "func `a(b`() {}\nlet t = `a(b`\n",
        "let s = \"`a(b`\"\n",
        // An unpaired name after an interpolation has closed.
        "let s = \"\\(x)\" + `a(b`\nfunc `c)d`() {}\n",
        // A nested string's text that starts with a backtick, which isn't
        // a name.
        "func f(_ a: Bool) -> String {\n    \"\\(a ? \"`foo(` opens\" : \"none\")\"\n}\n",
        "let s = \"use \\(x > 0 ? \"`)` closes\" : \"`\\\"` quote\")\"\n",
        "let s = \"\"\"\n  \\(flag ? \"`foo(` opens\" : \"none\")\n  \"\"\"\n",
        // What a quote in a name hides: a parenthesis, the other quote, a
        // comment's start, and a `#` before its close.
        "let s = \"\\(`(\")\")`)\"\n",
        "let s = \"\\(`'('`)\"\n",
        "let s = \"\\(`\"it's\"`)\"\n",
        "let s = \"\\(`\"//\"`)\"\n",
        "let s = \"\\(`\"/*\"`)\"\n",
        "let s = \"\\(`\"a#\"`)\"\n",
        // A name after an extended regex literal in a single-line
        // string, whose interpolation a compiler's scan ends by the
        // line's end.
        "let s = \"\\(f(#/\"/#, `\"x\"`))\"\n",
    ]

    @Test("raw identifiers a compiler reads as the parser does are read", arguments: read)
    func readsOthers(source: String) throws {
        _ = try SwiftFile(source: source, path: "A.swift")
    }

    /// Sources with a raw identifier after a regex literal in the same
    /// interpolation, which this check reads as from code, and the
    /// regex-line check refuses at the literal's line.
    static let afterRegex: [String] = [
        "#if compiler(>=99)\nlet s = \"\\(f(#/\"/#, `\"/*\"`))\"\n#endif\nclass Later {}\n"
            + "#if compiler(>=99)\n// */\n#endif\n",
        "#if compiler(>=99)\nlet s = \"\\(f(/\"/, `\"/*\"`))\"\n#endif\nclass Later {}\n"
            + "#if compiler(>=99)\n// */\n#endif\n",
        "#if compiler(>=99)\nlet s = \"\\(f(#/'/#, `'/*'`))\"\n#endif\nclass Later {}\n"
            + "#if compiler(>=99)\n// */\n#endif\n",
    ]

    @Test("a raw identifier after a regex literal in its interpolation is refused", arguments: afterRegex)
    func refusesAfterRegex(source: String) {
        #expect(throws: SwiftFile.Refusal.regexFollowedAcrossLines(line: 2)) {
            try SwiftFile(source: source, path: "A.swift")
        }
    }

    @Test("the refusal says where, and what to change")
    func description() {
        #expect("\(SwiftFile.Refusal.rawIdentifierReadAsCode(line: 4))" == """
            Line 4 has a raw identifier in a string's interpolation whose text a compiler, finding the \
            interpolation's end, reads as code: it opens a parenthesis, or a `\"` or `'` quote, that it doesn't \
            close, closes a parenthesis it didn't open, starts a comment or a raw or multi-line string, or holds a \
            backslash, so the lines after it can't be read reliably. Rename it, or move it out of the string.
            """)
    }
}
