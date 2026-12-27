import SwiftParser
import SwiftSyntax
import Testing
@testable import StewardSwift

/// How the scan reads a character that isn't ASCII, held to the lexer.
@Suite("Characters that aren't ASCII")
struct NonASCIICharacterTests {
    /// Every scalar from U+0080 to U+30FF, and one in 251 past it.
    static let scalars: [Unicode.Scalar] = (Array(0x80...0x30FF) + Array(stride(from: 0x3100, to: 0x11_0000, by: 251)))
        .compactMap { Unicode.Scalar(UInt32($0)) }
        .filter { $0.value != 0x201C }

    @Test("each character reads as the lexer reads it between two names: an operator, a name, or trivia")
    func oracle() {
        let disagreeing = Self.scalars.filter { scalar in
            let tokens = Parser.parse(source: "a \(Character(scalar)) a").tokens(viewMode: .sourceAccurate)
                .filter { $0.tokenKind != .endOfFile }
            let lexed: NonASCIICharacter.Kind = if tokens.count == 2 {
                .trivia
            } else if case .identifier = tokens[1].tokenKind {
                .name
            } else {
                .operatorCharacter
            }
            let read = NonASCIICharacter.kind(of: scalar.value)
            // A combining mark with space before it is a name's lexeme.
            return (read == .mark ? .name : read) != lexed
        }
        #expect(disagreeing.isEmpty, "\(disagreeing.prefix(20).map { String($0.value, radix: 16) })")
    }

    /// Shapes nested past their limits through operators that aren't
    /// ASCII, which go on an expression as `+` does: after a trailing
    /// closure in a condition, before a closure, and at a line's start in a
    /// `? :`'s middle operand.
    static let operatorCases: [(String, NestingScan.Shape)] = [
        ("let f = 1\n" + String(repeating: "if f { $0 } \u{2260}\n", count: 600) + "a {}\n", .prefixKeywords),
        (String(repeating: "if a \u{2260} {\n0 }\n\u{2260} ", count: 600) + "a {}\n", .prefixKeywords),
        (
            "let x = a" + String(repeating: " ? a\n\u{2260} a", count: 600) + String(repeating: " : a", count: 600),
            .conditionalOperators,
        ),
        // A byte order mark is trivia; a word glued to a name's character is
        // that name, never a keyword; and a curly-quoted string and an editor
        // placeholder are each one name, whatever they hold.
        (
            "let x = a" + String(repeating: "\n\u{FEFF} ? a", count: 600) + String(repeating: " : a", count: 600),
            .conditionalOperators,
        ),
        ("let x: " + String(repeating: "\u{E9}var -> ", count: 600) + "A", .functionTypes),
        ("let x: " + String(repeating: "var\u{E9} -> ", count: 600) + "A", .functionTypes),
        (
            "let x = a" + String(repeating: " ? \u{201C};\u{201D}", count: 600) + String(repeating: " : a", count: 600),
            .conditionalOperators,
        ),
        (
            "let x = a" + String(repeating: " ? <#;#>", count: 600) + String(repeating: " : a", count: 600),
            .conditionalOperators,
        ),
        // A combining mark goes on the operator before it, so a word after
        // both is a keyword; an opening curly quote, glued before a word or
        // after one, starts a lexeme of its own.
        (
            "let x = " + String(repeating: "if +\u{301}", count: 600) + "a" + String(repeating: " {}", count: 600),
            .prefixKeywords,
        ),
        (
            "let x = " + String(repeating: "if\u{201C}a\u{201D} == ", count: 600) + "a"
                + String(repeating: " {}", count: 600),
            .prefixKeywords,
        ),
        (
            "let x = " + String(repeating: "a == \u{201C}if ", count: 600) + "a" + String(repeating: " {}", count: 600),
            .prefixKeywords,
        ),
        // A no-break space unbinds the operator after it, which a block then
        // follows as an operand, not as a statement's.
        ("f(" + String(repeating: "if a + b\u{A0}+ {\n}, ", count: 600), .prefixKeywords),
        ("f(" + String(repeating: "if a + b\u{A0}\u{B0} {\n}, ", count: 600), .prefixKeywords),
    ]

    /// Names, operators and spaces that aren't ASCII, in many short
    /// statements.
    static let honestCases: [String] = [
        "func f() throws {\n"
            + String(repeating: "    let \u{503C} = try g()\n    if \u{503C} == caf\u{E9} { try h() }\n", count: 600)
            + "}\n",
        "func f() throws {\n" + String(repeating: "    if a \u{2260} b { try h() }\n", count: 600) + "}\n",
        "func f() throws {\n" + String(repeating: "    let a\u{A0}= try g()\n", count: 600) + "}\n",
        // Prose in comments, a comment after a block, a postfix operator,
        // and words glued to names' characters.
        "func f() throws {\n"
            + String(repeating: "    let \u{503C} = try g() // \u{8AAC}\u{660E}\u{3002}\n", count: 600) + "}\n",
        "func f() throws {\n    if skip { return } // not on CI\n"
            + String(repeating: "    let a = try g()\n", count: 600) + "}\n",
        "func f() {\n" + String(repeating: "    if a\u{B0} { g() }\n", count: 600) + "}\n",
        "func f() throws {\n    if x == categor\u{ED}as { g() }\n"
            + String(repeating: "    let a = try g()\n", count: 600) + "}\n",
        // URLs in strings, whose `//` the pass reading literals as code
        // reads as a comment's.
        "func f() async throws {\n"
            + String(repeating: "    let r = try await fetch(\"https://example.com/items\")\n", count: 600) + "}\n",
    ]

    @Test("an operator that isn't ASCII goes on an expression in the scan, as `+` does", arguments: operatorCases)
    func operatorsGoOn(source: String, shape: NestingScan.Shape) {
        #expect(NestingScan.firstExcess(in: source)?.shape == shape)
    }

    @Test("names, operators and spaces that aren't ASCII, in short statements, pass the scan", arguments: honestCases)
    func honest(source: String) {
        #expect(NestingScan.firstExcess(in: source) == nil)
    }

    @Test("the lexer's own cases: a no-break space and a byte order mark are trivia, a curly quote a lexeme")
    func specialCases() {
        #expect(NonASCIICharacter.kind(of: 0xA0) == .trivia)
        #expect(NonASCIICharacter.kind(of: 0xFEFF) == .trivia)
        #expect(NonASCIICharacter.kind(of: 0x201C) == .name)
        #expect(NonASCIICharacter.kind(of: 0x201D) == .operatorCharacter)
    }

    @Test("bytes that aren't UTF-8 are one byte of trivia; a character takes its bytes")
    func lengths() {
        #expect(NonASCIICharacter.read(in: [0xFF, 0x41], at: 0) == (.trivia, 1))
        #expect(NonASCIICharacter.read(in: [0xE0, 0x80, 0xAB], at: 0).kind == .trivia)
        #expect(NonASCIICharacter.read(in: Array("\u{2260}".utf8), at: 0) == (.operatorCharacter, 3))
        #expect(NonASCIICharacter.read(in: Array("\u{1F642}".utf8), at: 0) == (.name, 4))
    }
}
