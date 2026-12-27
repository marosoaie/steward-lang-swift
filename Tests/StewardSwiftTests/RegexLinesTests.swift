import SwiftParser
import Testing
@testable import StewardSwift

/// A source in which a comment or literal that starts after a bare-slash
/// regex literal, on its line, runs onto later lines is refused.
@Suite("Regex lines")
struct RegexLinesTests {
    /// Sources refused, with the line of the regex literal.
    static let refused: [(String, Int)] = [
        ("#if compiler(>=99)\nlet r = /a\"/ /* \"\n#endif\nclass Later {}\n#if compiler(>=99)\n// */\n#endif\n", 2),
        ("#if compiler(>=99)\nlet r = /a\"/ /* \"\n#endif\nclass Later {}\n#if compiler(>=99)\n*/\n#endif\n", 2),
        (
            "func g(_ op: (Int, Int) -> Int, _ s: String) {}\n"
                + "func f() { g(/,\"/ /* \")\n}\nclass Later {}\n// */ ) }\n",
            2,
        ),
        ("let r = /a/ /* open\nclass Later {}\n*/\n", 1),
        ("let r = /a/ /** open\nclass Later {}\n*/\n", 1),
        ("let r = /a/; let s = \"\"\"\nclass Later {}\n\"\"\"\n", 1),
        ("let r = /a/; let t = #/\nclass Later {}\n/#\n", 1),
        // After a literal that closes on the line.
        ("let r = /a/; let s = \"b\" /* open\nclass Later {}\n*/\n", 1),
        (
            "#if compiler(>=99)\nlet r = /a\"/; let s = \"b\" /* \"\n#endif\nclass Later {}\n"
                + "#if compiler(>=99)\n// */\n#endif\n",
            2,
        ),
        // A carriage return ends a line too.
        ("let r = /a/ /* open\rclass Later {}\r*/\r", 1),
        ("let a = /x/\nlet r = /a/ /* open\nclass Later {}\n*/\n", 2),
        // An opener inside the literal, or in a string another reading of
        // the line closes before it.
        (
            "prefix operator /\nprefix func / (s: String) -> String { s }\nlet r = /\"/ + \" /*\"\n"
                + "let s = \"\"\"\n*/\nclass Later {}\n/*\n\"\"\"\n// */\n",
            3,
        ),
        (
            "#if compiler(>=99)\nlet r = /a\\/* b/\n#endif\nlet s = \"\"\"\n*/\n#endif\n"
                + "class Later {}\n/*\n\"\"\"\n// */\n",
            2,
        ),
        (
            "#if compiler(>=99)\nlet r = /x #/\n#endif\nlet s = \"\"\"\n/#\n#endif\n"
                + "class Later {}\n/*\n\"\"\"\n// */\n",
            2,
        ),
        ("let r = /a/; let t = #/   \nclass Later {}\n/#\n", 1),
        // In a multi-line string's interpolation, which the two readings
        // can close on different lines, at any depth.
        (
            "func g(_ a: (Int, Int) -> Int, _ b: ((Int, Int) -> Int, Int)) -> Int { 0 }\nlet s = \"\"\"\n"
                + "\\(g(/, (/, 1))\n+ { () -> Int in class Later {}; return 0 }())\n\"\"\"\n",
            3,
        ),
        ("let s = #\"\"\"\n\\#(f(\"\\(/a/)\"))\n\"\"\"#\n", 2),
        // Conservatively, an opener closed on the line, or in a string.
        ("let r = /a/ /* closed */\nclass Kept {}\n", 1),
        ("let r = /a/ /* closed */ ; let s = \"x\"\nclass Kept {}\n", 1),
        ("let s = \"\"\"\n\\(/a/) /* \nclass Kept {}\n\"\"\"\n", 2),
        // Braces that, read as code, as a compiler that doesn't take the
        // literal for one reads it, don't nest: in Swift 5 mode, with
        // `/` operators, the struct closes on line 6.
        (
            Self.operators("Int") + "let one = 1\nprivate struct P { static let a = /one } ; let b = one/\n"
                + "public func undocumented() -> Int { 0 }\nlet c = /one; do { let d = one/ }\n",
            6,
        ),
        ("let r = /x } struct Q { y/\nclass Later {}\n", 1),
        ("let r = /x {/\nclass Later {}\nlet s = /}/\n", 1),
        // Read so, a string, raw identifier, comment or extended regex that
        // doesn't close in the literal, then a brace on its line: the struct
        // is a string to a compiler in Swift 5 mode, and code to the parser.
        (
            Self.operators("String") + "let a = /\"/ ; private struct H { let b = /\"/\n"
                + "public func undocumented() -> Int { 0 }\nlet c = /\"/ ; } ; let d = /\"/\n",
            5,
        ),
        ("let r = /#\"/ ; struct H {} ; let s = \"\"\n", 1),
        ("let r = /`/ ; struct H { let s = /`/\n", 1),
        ("let r = /a\\// ; struct H {\n}\n", 1),
        ("let r = /^#/ ; struct H { let s = #/a/# }\n", 1),
        ("let r = /\"\\(/ ; struct H {\n}\n", 1),
        // Not a brace: what follows the open string closes it, and moves a
        // comment's text into code.
        (
            "func g(_ op: (Int, Int) -> Int, _ s: String) -> Int { 0 }\npublic struct LoadResult { public init() {} }\n"
                + "let q = g(/,\"/) // \"); public struct Hidden\n{\n  public init() {}\n"
                + "  public func undocumented() -> LoadResult { LoadResult() }\n}\nprint(Hidden().undocumented())\n",
            3,
        ),
        (
            "#if compiler(>=99)\nlet r = /a\"/; #endif // \"\npublic class Decoy { public func documented() {} }\n"
                + "#if compiler(>=99)\nlet r2 = /a\"/ // \" #endif\n#endif\nprint(\"built\")\n",
            2,
        ),
        // A directive in the literal, which a compiler skipping the block
        // reads as one.
        (
            "#if compiler(>=99)\nlet r = /a#if b/\n#endif\npublic class Decoy { public func documented() {} }\n"
                + "#if compiler(>=99)\nlet r2 = /a#endif/\n#endif\nprint(\"built\")\n",
            2,
        ),
        // A directive on the literal's line, which a compiler skipping the
        // block reads or doesn't whatever the literal holds.
        (
            "public struct A {\n#if compiler(>=99)\n  struct B {\n    let q = /\"/; #if compiler(>=99)\n"
                + "#else\n    public func undocumented() -> Int { 7 }\n#endif\n#if compiler(>=99)\n"
                + "    let q3 = /\"/; #endif\n  }\n#endif\n}\nprint(A().undocumented())\n",
            4,
        ),
        (
            "#if compiler(>=99)\nlet r = /\"/; #endif\npublic class Decoy { public func documented() {} }\n"
                + "let q = /\"/; #if compiler(>=99)\n#endif\nprint(\"built\")\n",
            2,
        ),
        (
            "public struct A {\n#if compiler(>=99)\n  struct B {\n"
                + "    let r = /`\\\"`/ + \"#elseif true //\"\n    public func undocumented() -> Int { 7 }\n"
                + "#if compiler(>=99)\n    let q = /\"/; #endif\n  }\n#endif\n#if compiler(>=99)\n"
                + "  let q2 = /\"/; #if compiler(>=99)\n#endif\n#endif\n}\nprint(A().undocumented())\n",
            4,
        ),
        (
            "public struct A {\n#if compiler(>=99)\n  struct B {\n"
                + "    let r = /'\"' \"/ + \"#elseif true //\"\n    public func undocumented() -> Int { 7 }\n"
                + "#if compiler(>=99)\n    let q = /\"/; #endif\n  }\n#endif\n#if compiler(>=99)\n"
                + "  let q2 = /\"/; #if compiler(>=99)\n#endif\n#endif\n}\nprint(A().undocumented())\n",
            4,
        ),
        (
            "#if compiler(>=99)\nlet r = /`\\\"`/ + \"#elseif true //\"\n"
                + "public class Loose { public func undocumented() {} }\n#endif\nprint(Loose())\n",
            2,
        ),
        ("#if compiler(>=99)\nlet r = /'/; #endif // '\nclass Loose {}\n#endif\n", 2),
        // A literal the parser leaves as text it couldn't place, where a
        // declaration's name or a directive's argument should be.
        ("#if compiler(>=99)\nfunc f(/a\"/) /* \"\n#endif\nclass Later {}\n#if compiler(>=99)\n// */\n#endif\n", 2),
        ("#if compiler(>=99)\nstruct /a\"/ /* \"\n#endif\nclass Later {}\n#if compiler(>=99)\n// */\n#endif\n", 2),
        ("#if compiler(>=99)\nextension /a\"/ /* \"\n#endif\nclass Later {}\n#if compiler(>=99)\n// */\n#endif\n", 2),
        (
            "#if compiler(>=99)\n#sourceLocation(file: /a\"/ /* \"\n#endif\nclass Later {}\n#if compiler(>=99)\n"
                + "// */\n#endif\n",
            2,
        ),
        // A bare literal after an extended literal's closing `#`, and an
        // interpolation in the bytes, read as code, of a literal that ends
        // its line.
        (
            "#if compiler(>=99)\nlet r = #/a/#\n/b\"/ /* \"\n#endif\nclass Loose {}\n"
                + "#if compiler(>=99)\n// */\n#endif\n",
            3,
        ),
        (
            "prefix operator /\npostfix operator /\nprefix func / (v: Int) -> Int { v }\n"
                + "prefix func / (s: String) -> [Int] { [s.count] }\npostfix func / (v: Int) -> Int { v }\n"
                + "private struct P { let a = /1 + \"(\\(1)\".count }; let q = 1/\npublic struct LoadResult {}\n"
                + "public class Loose { public func load() -> LoadResult { LoadResult() } }\n"
                + "let w = /\"(\\(1)\" + [1].map { x in x/\n}\n",
            6,
        ),
        // An extended literal in an interpolation, whose end a compiler
        // finds by a scan that knows no regex literal: with an opener after
        // it on its line, in a one-line string, and in a multi-line one.
        (
            "#if compiler(>=99)\nlet s = \"\\(#/\"/# + /* \")\"\n#endif\nclass Loose {}\n"
                + "#if compiler(>=99)\n// */ 1)\"\n#endif\n",
            2,
        ),
        (
            "#if compiler(>=99)\nlet s = \"\\(#/\"\"\"/#)\"\n/*\n\"\"\"\n#endif\nclass Loose {}\n"
                + "#if compiler(>=99)\n// */\n#endif\n",
            2,
        ),
        (
            "#if compiler(>=99)\nlet s = \"\"\"\n\\( #/)\"\"\"/# )\n#endif\nclass Loose {}\n"
                + "#if compiler(>=99)\n/*\n\"\"\"\n// */\n#endif\n",
            3,
        ),
        // A literal in a one-line string's interpolation, whose bytes, read
        // as code, hold parentheses that don't nest: a compiler ends the
        // interpolation elsewhere.
        (
            "func q(_ a: (Int, Int) -> Int, _ b: (Int, Int) -> Int) -> Int { 0 }\n"
                + "func h(_ s: String) -> Int { 0 }\nfunc k(_ c: () -> Void) -> Int { 0 }\npublic struct Outer {\n"
                + "    let v = \"\\(q(/, (/)) + h(\" + k { \"))\"\n    public class Loose {}\n"
                + "    public func member() {}\n    let w = \"\\(q(/, (/)) + h(\" }; let z = \"))\"\n}\n",
            5,
        ),
        // Conservatively, an escaped `(` in a literal in an interpolation.
        ("let s = \"\\(s.contains(/\\(/))\"\nclass Kept {}\n", 1),
        // Conservatively, a `"` and then `\(` with a brace after it.
        ("let r = /\"\\(\\d{2}\\)\"/\nclass Kept {}\n", 1),
        // Conservatively, an escaped `/` before the closing one, read as a
        // comment, with code after it.
        ("if s.contains(/https:\\/\\//) { return true }\n", 1),
    ]

    /// Declarations of `/` as a prefix and a postfix operator on `type`.
    static func operators(_ type: String) -> String {
        "prefix operator /\npostfix operator /\nprefix func / (value: \(type)) -> \(type) { value }\n"
            + "postfix func / (value: \(type)) -> \(type) { value }\n"
    }

    /// Sources read.
    static let read: [String] = [
        "let r = /[a-z]+/\nclass Kept {}\n",
        "let r = /a/ // a comment\nclass Kept {}\n",
        "let r = /a/ ; let s = \"/\" // a comment\nclass Kept {}\n",
        // In a one-line string's interpolation, which can't run on.
        "let s = \"\\(f(/a/))\"\nclass Kept {}\n",
        // An extended literal reads alike, but in an interpolation with an
        // opener or a directive after it, or in a multi-line string's.
        "let r = #/a/# /* open\nclass X {}\n*/\n",
        "let s = \"\\(text.firstMatch(of: #/[0-9]+/#) != nil)\"\nclass Kept {}\n",
        "let s = \"\\(a.contains(#/x/#)) \\(b.contains(#/y/#))\"\nclass Kept {}\n",
        // Parentheses that nest in a literal in an interpolation.
        "let s = \"\\(text.firstMatch(of: /(a|b)+/) != nil)\"\nclass Kept {}\n",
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
        // Braces that nest, read as code, and strings and raw identifiers
        // that close in the literal, or have no brace after them.
        "if s.contains(/\\{(\\w+)\\}/) {\n}\n",
        "if s.contains(/a{2,3}/) {\n}\n",
        "let r = /[{}]/\nclass Kept {}\n",
        "if s.contains(/\"a\"/) {\n}\n",
        "if s.contains(/#\"a\"#/) {\n}\n",
        "if s.contains(/`a`/) {\n}\n",
        "let r = /\"/\nclass Kept {}\n",
        "let r = #/\"/# ; struct S {}\n",
        // Open with nothing after it on the line that could close it: a
        // compiler that reads it as code can't build it.
        "if s.contains(/\"/) {\n}\n",
        "if s.contains(/^#/) {\n}\n",
        "let r = /#\"/ ; struct H {\n}\n",
        "if s.contains(/`/) {\n}\n",
        "let r = /a#ifdef/\nlet s = /#elsewhere/\n",
        // An interpolation, read as code, with no brace after it and
        // nothing after the literal on its line.
        "let r = /\"(\\(a)\"/\nclass Kept {}\n",
        "let pin = text.firstMatch(\n    of: /git\", (\\.from\\(\"([0-9]+)\\.0\"\\))/\n)\n",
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
        arguments: [
            ("\n", false, "/a/"),
            (";", false, "/a/"),
            ("; ", false, "/a/"),
            (";", true, "/a/"),
            (";", false, "/\"/ {}"),
        ],
    )
    func manyRegexes(separator: String, trailed: Bool, literal: String) {
        let checking = { (count: Int) -> () -> Int? in
            // On lines of their own, or all on one line, with no line feed
            // at the end, or with one and then as many lines of comments.
            let trailer = trailed ? "\n" + String(repeating: "// c\n", count: count) + "let z = 1\n" : ""
            let source = (0..<count).map { "let r\($0) = \(literal)" }.joined(separator: separator) + trailer
            let tree = Parser.parse(source: source)
            let nodes = Array(tree.preorder())
            let lines = SourceLines(source: source)
            return { RegexLines.firstFollowedAcrossLines(in: nodes, source: source, lines: lines) }
        }
        let (quarter, full) = (checking(4_000), checking(16_000))
        #expect(full() == (literal == "/a/" ? nil : 1))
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
            Line 7 has a `/…/` literal, or a `#/…/#` one in an interpolation, and, after its start, `/*`, \
            `\"\"\"` or a `#/` that ends the line, which can open a comment or literal that runs onto later lines, \
            or a directive; or one that, read as code, holds braces that don't nest, or opens a string, comment \
            or literal that the rest of its line can close; or one inside a multi-line string's interpolation; \
            so the lines after it can't be read reliably. Put the comment, literal, directive or `/…/` on a line \
            of its own, or the regex literal outside the string.
            """)
    }
}
