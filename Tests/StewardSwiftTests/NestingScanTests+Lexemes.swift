import SwiftParser
import Testing
@testable import StewardSwift

/// Shapes spelled as the lexer splits and joins its tokens.
extension NestingScanTests {
    /// A `? :` with a trailing closure's label before each `:` but the
    /// last, `label`, and `after` it, nested past the limit.
    static func labelled(_ label: String, after: String = "") -> String {
        "let x = a" + String(repeating: " ? f {}\(label): {}\(after)", count: 600) + " ? a"
            + String(repeating: " : a", count: 601)
    }

    /// A `? :` whose middle operands each end in `cast`, a cast across a
    /// line, nested past the limit.
    static func casts(_ cast: String) -> String {
        "let a = true, b = 1\nlet v = " + String(repeating: "a ? \(cast) + ", count: 600) + "1"
            + String(repeating: " : 1", count: 600)
    }

    /// `->` nested past the limit, each followed by `unit`.
    static func arrows(_ unit: String) -> String {
        "typealias A = Int\nlet x: (A)" + String(repeating: unit, count: 600)
    }

    static let lexemeCases: [(String, NestingScan.Shape)] = [
        // A label is one name, however the lexer spells it.
        (labelled(" else"), .conditionalOperators),
        (labelled(" $a"), .conditionalOperators),
        (labelled(" $0"), .conditionalOperators),
        (labelled("\u{301}"), .conditionalOperators),
        // The pass that reads comments as code takes `é` for space, and a
        // comment's `;` ends its statements.
        (labelled(" a\u{E9}", after: " /*;*/"), .conditionalOperators),
        (labelled(" \u{E9}a", after: " /*;*/"), .conditionalOperators),
        // A control character is trivia; a byte order mark after a name's
        // character goes on the name; a placeholder can stand for a
        // closure, which a label follows; and a mark after a comment's end
        // starts a name.
        (labelled(" \u{01}x"), .conditionalOperators),
        (labelled(" x\u{7F}"), .conditionalOperators),
        (labelled(" x\u{FEFF}y"), .conditionalOperators),
        (labelled(" x: <#c#> y"), .conditionalOperators),
        (labelled("/**/\u{301}"), .conditionalOperators),
        // A placeholder can itself be a label's name; and a word after a
        // number, a raw identifier or a raw string is a token of its own,
        // as is one after marks the lexer starts a name with.
        (labelled(" <#x#>"), .conditionalOperators),
        (casts("1.5as\nDouble"), .conditionalOperators),
        (casts("`b`as\nInt"), .conditionalOperators),
        (casts("#\"s\"#as\nString"), .conditionalOperators),
        (casts("1.5\u{FEFF}as\nDouble"), .conditionalOperators),
        (casts("1.5_as\nDouble"), .conditionalOperators),
        (casts("1.5_\u{FEFF}as\nDouble"), .conditionalOperators),
        // A `.` that ends a longer operator is no member's, before a
        // number or a word; and an integer's part can end in `_`.
        (casts("0...1.5as\nDouble"), .conditionalOperators),
        (casts("0.\u{D7}.1.5as\nDouble"), .conditionalOperators),
        (casts("1_.5\u{FEFF}as\nDouble"), .conditionalOperators),
        ("let a = true\nlet v = " + String(repeating: ".\u{D7}.if ", count: 600) + "a", .prefixKeywords),
        ("let a = true\nlet v = " + String(repeating: ".\u{301}.if ", count: 600) + "a", .prefixKeywords),
        // A `<` after a `.` is an operator's alone; and U+3021 to U+302F go
        // on an operator they're glued to.
        (
            "let a = true, v = 1\nlet r = " + String(repeating: "..<if ", count: 600) + "a { 1 } else { 2 }\n",
            .prefixKeywords,
        ),
        (
            "let a = true, v = 1\nlet r = " + String(repeating: ".<if ", count: 600) + "a { 1 } else { 2 }\n",
            .prefixKeywords,
        ),
        (casts("0..<1.5as\nDouble"), .conditionalOperators),
        ("let a = true\nlet r = " + String(repeating: "+\u{3021}if ", count: 600) + "a {}\n", .prefixKeywords),
        ("let a = true\nlet r = " + String(repeating: ".\u{3021}.if ", count: 600) + "a {}\n", .prefixKeywords),
        // A name or an integer takes a word glued to it, across a byte
        // order mark too.
        (arrows(" -> x1\u{FEFF}func"), .functionTypes),
        (arrows(" -> $0\u{FEFF}func"), .functionTypes),
        (arrows(" -> \u{E9}1\u{FEFF}func"), .functionTypes),
        (arrows(" -> V<1\u{FEFF}func>"), .functionTypes),
        (arrows(" -> \u{E9}1func /*;*/"), .functionTypes),
        (arrows(" -> $1func /*;*/"), .functionTypes),
        (arrows(" -> x\u{301}1func /*;*/"), .functionTypes),
        (arrows(" -> V<1func> /*;*/"), .functionTypes),
        ("typealias A = Int\nlet x: (A)" + String(repeating: " -> /**/\u{301}func", count: 600), .functionTypes),
        ("typealias A = Int\nlet x: (A)" + String(repeating: " ->\u{FEFF}\u{301}func", count: 600), .functionTypes),
        ("let x = (" + String(repeating: "if a {}\u{01}, ", count: 600), .prefixKeywords),
        ("if case " + String(repeating: "let \u{01}", count: 600) + "x = a {}", .prefixKeywords),
        ("typealias A = Int\nlet x: (A)" + String(repeating: " -> func\u{FEFF}", count: 600), .functionTypes),
        ("typealias A = Int\nlet x: (A)" + String(repeating: " -> x\u{FEFF}func", count: 600), .functionTypes),
        // A lone `=` or `->` is never a postfix operator, and a `!` or `?`
        // bound to what's before it is a token of its own, as are marks on
        // a name.
        ("f(" + String(repeating: "if a= {\n}, ", count: 600), .prefixKeywords),
        ("f(" + String(repeating: "if a!= {\n}, ", count: 600), .prefixKeywords),
        ("f(" + String(repeating: "if a?= {\n}, ", count: 600), .prefixKeywords),
        ("f(" + String(repeating: "if a-> {\n}, ", count: 600), .prefixKeywords),
        ("f(" + String(repeating: "if a!-> {\n}, ", count: 600), .prefixKeywords),
        ("f(" + String(repeating: "if a\u{301}= {\n}, ", count: 600), .prefixKeywords),
        // A curly-quoted string ends where the lexer gives up on it: at a
        // tab or another control character, or an escape it doesn't know.
        ("let x = \u{201C}\t" + String(repeating: "try /*;*/ ", count: 600) + "a \u{201D}", .prefixKeywords),
        ("let x = \u{201C}\u{1}" + String(repeating: "try /*;*/ ", count: 600) + "a \u{201D}", .prefixKeywords),
        ("let x = \u{201C}\\q" + String(repeating: "try /*;*/ ", count: 600) + "a \u{201D}", .prefixKeywords),
        ("let x = \u{201C}\\u{D800}" + String(repeating: "try /*;*/ ", count: 600) + "a \u{201D}", .prefixKeywords),
    ]

    @Test("shapes spelled as the lexer splits and joins its tokens are counted", arguments: lexemeCases)
    func lexemes(source: String, shape: NestingScan.Shape) {
        #expect(NestingScan.firstExcess(in: source)?.shape == shape)
    }

    /// Starts of a source that a line end, escaped or not, ends, and the
    /// line, by line feeds, that what follows starts on.
    static let lineEndCases: [(start: String, line: Int)] = [
        ("// note\r", 1),
        ("let s = \"open\r", 1),
        ("let s = #\"open\r", 1),
        ("let s = \"\\(\"open\r", 1),
        ("let s = \"open\\\n", 2),
        ("let s = \"open\\\r", 1),
        ("let s = \"open\\\r\n", 2),
        ("let s = #\"open\\#\n", 2),
        ("let s = #\"open\\#\r", 1),
        ("let s = #\"open\\\n", 2),
    ]

    @Test(
        "a line comment and a single-line string end at a line end, escaped or not, as the lexer ends them",
        arguments: lineEndCases,
    )
    func lineEndEndsLine(start: String, line: Int) {
        let tokens = Parser.parse(source: start + "let x = [[a]]").tokens(viewMode: .sourceAccurate)
        #expect(tokens.contains { $0.tokenKind == .leftSquare })
        // `[` counts only in the pass that follows literals and comments.
        let source = start + "let x = " + Self.nested("[", "]", depth: 25)
        #expect(NestingScan.firstExcess(in: source) == Excess(shape: .squareBrackets, line: line))
    }

    @Test("a multi-line string goes on past a carriage return")
    func multilineStringPastCarriageReturn() {
        let tokens = Parser.parse(source: "let s = \"\"\"\r[[a]]\r\"\"\"\n").tokens(viewMode: .sourceAccurate)
        #expect(!tokens.contains { $0.tokenKind == .leftSquare })
        let source = "let s = \"\"\"\r" + Self.nested("[", "]", depth: 25) + "\r\"\"\"\n"
        #expect(NestingScan.firstExcess(in: source) == nil)
    }

    @Test("the line end that ends an unterminated string still ends its statement")
    func unterminatedStringEndsStatement() {
        let operators = String(repeating: "a ? ", count: 300)
        #expect(NestingScan.firstExcess(in: "let x = " + operators + "f \"open\n" + operators + "b\n") == nil)
    }

    @Test("postfix operators before blocks, and trailing closures' labels, in short statements, pass")
    func honestLexemes() {
        let source = "func f() {\n"
            + String(repeating: "    if a.b! { g() }\n    if c?.d == e { g() }\n    h { } x: { }\n", count: 600) + "}\n"
        #expect(NestingScan.firstExcess(in: source) == nil)
    }
}
