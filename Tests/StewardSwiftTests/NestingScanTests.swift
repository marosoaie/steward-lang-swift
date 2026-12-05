@testable import StewardSwift
import Testing

@Suite("Nesting scan")
struct NestingScanTests {
    typealias Excess = NestingScan.Excess

    static func nested(_ open: String, _ close: String, depth: Int, inner: String = "a") -> String {
        String(repeating: open, count: depth) + inner + String(repeating: close, count: depth)
    }

    static let excessCases: [(String, Excess)] = [
        ("let x = " + nested("[", "]", depth: 25), Excess(shape: .squareBrackets, line: 1)),
        ("let x: " + nested("A<", ">", depth: 513, inner: "B"), Excess(shape: .angleBrackets, line: 1)),
        ("let x: " + nested("A<\n", ">", depth: 513, inner: "B"), Excess(shape: .angleBrackets, line: 513)),
        ("let x = " + String(repeating: "a < ", count: 513) + "b", Excess(shape: .angleBrackets, line: 1)),
        (nested("#if A\n", "#endif\n", depth: 513, inner: ""), Excess(shape: .conditionalCompilation, line: 513)),
        // The parser reads `#if` wherever it stands, not only first on its line.
        (nested("/**/#if A\n", "#endif\n", depth: 513, inner: ""), Excess(shape: .conditionalCompilation, line: 513)),
        (
            nested("let a = 1; #if A\n", "#endif\n", depth: 513, inner: ""),
            Excess(shape: .conditionalCompilation, line: 513)
        ),
        (nested("\u{0C}#if A\n", "#endif\n", depth: 513, inner: ""), Excess(shape: .conditionalCompilation, line: 513)),
        (nested("#if A\r", "#endif\r", depth: 513, inner: ""), Excess(shape: .conditionalCompilation, line: 1)),
        ("let x = " + nested("\"\\(", ")\"", depth: 513), Excess(shape: .interpolation, line: 1)),
        ("let x = " + nested("#\"\\#(", ")\"#", depth: 513), Excess(shape: .interpolation, line: 1)),
        ("let x = " + nested("a ? ", " : a", depth: 513), Excess(shape: .conditionalOperators, line: 1)),
        ("let x = " + nested("a\n? ", "\n: a", depth: 513), Excess(shape: .conditionalOperators, line: 514)),
        ("let x = " + String(repeating: "try ", count: 513) + "f()", Excess(shape: .prefixKeywords, line: 1)),
        ("let x = " + String(repeating: "try! await ", count: 257) + "f()", Excess(shape: .prefixKeywords, line: 1)),
        ("let x = " + String(repeating: "consume /* c */ ", count: 513) + "a", Excess(shape: .prefixKeywords, line: 1)),
        ("let x = " + String(repeating: "each\n", count: 513) + "a", Excess(shape: .prefixKeywords, line: 513)),
        ("let x: " + String(repeating: "(A) -> ", count: 513) + "A", Excess(shape: .functionTypes, line: 1)),
        ("if a {}" + String(repeating: " else if a {}", count: 513), Excess(shape: .prefixKeywords, line: 1)),
        ("if a {\n}" + String(repeating: " else if a {\n}", count: 513), Excess(shape: .prefixKeywords, line: 513)),
        // An `if` inside each block doesn't end the chain around it.
        (
            "if a { if b {} }" + String(repeating: " else if a { if b {} else if c {} }", count: 513),
            Excess(shape: .prefixKeywords, line: 1)
        ),
    ]

    static let withinLimitCases: [String] = [
        "let x = " + nested("[", "]", depth: 20),
        "let x: " + nested("A<", ">", depth: 512, inner: "B"),
        nested("#if A\n", "#endif\n", depth: 512, inner: ""),
        "let x = " + nested("\"\\(", ")\"", depth: 512),
        "let x = " + nested("a ? ", " : a", depth: 512),
        "let x = " + String(repeating: "try ", count: 512) + "f()",
        "let x: " + String(repeating: "(A) -> ", count: 512) + "A",
        "if a {}" + String(repeating: " else if a {}", count: 511),
    ]

    /// Honest code with many of what the new counters count, none nested.
    static let honestCases: [String] = [
        // `?` that isn't an operator, and `? :` chained to the right.
        String(repeating: "let x = a?.b ?? c; let y: Int? = try? f()\n", count: 600),
        "let x = " + String(repeating: "a ? b : ", count: 600) + "c",
        // Keywords on operands of their own, and words that hold them.
        String(repeating: "let x = try await f()\n", count: 600),
        String(repeating: "retry(awaiting: tryAgain, eachTime: copyAll)\n", count: 600),
        // Arrows in many declarations, members and a tuple's elements.
        "protocol P {\n" + String(repeating: "    func f(_ g: (Int) -> Int) -> Int\n", count: 600) + "}\n",
        "struct S {\n" + String(repeating: "    let f: (Int) -> Int\n", count: 600) + "}\n",
        // Many short chains.
        String(repeating: "if a {} else if b {} else {}\nfoo()\n", count: 600),
        "func f() {\n" + String(repeating: "    if a {} else if b {}\n", count: 600) + "}\n",
        // Statements that end, with comments between them, and prose that
        // holds the words.
        "func f() {\n" + String(repeating: "    if a { b() }\n    // note\n", count: 600) + "}\n",
        "func f() {\n" + String(repeating: "    if a { b() }\n    /* note */\n", count: 600) + "}\n",
        "func f() {\n"
            + String(repeating: "    if a {\n        b()\n    }\n\n    // Each copy, if any.\n", count: 600) + "}\n",
        "struct S {\n"
            + String(repeating: "    /// Each copy, if any, and each try.\n    func f() { if a {} }\n", count: 600)
            + "}\n",
        "func f() {\n" + String(repeating: "    guard let x = try? g() else { return }\n", count: 600) + "}\n",
        "func f() {\n" + String(repeating: "    switch a { case b: c() default: d() }\n", count: 600) + "}\n",
        // Placeholders in strings, statements after blocks that don't start
        // with a word, a variable named like a keyword, and `??`.
        "enum Q {\n" + String(repeating: "    static let q = \"SELECT a WHERE a = ? AND b = ?\"\n", count: 600) + "}\n",
        "func f() {\n" + String(repeating: "    if v == nil { fail() }\n    #expect(x)\n", count: 600) + "}\n",
        "func f() {\n    var copy = self\n" + String(repeating: "    copy.field = 1\n", count: 600) + "}\n",
        String(repeating: "let x = a ?? b ?? c\nlet y = c ? a: b\n", count: 600),
        // Tables of strings, one to a line, whose words the second pass reads.
        "let tips = [\n" + String(repeating: "    \"Please try again\",\n", count: 600) + "]\n",
        "let states = [\n" + String(repeating: "    \"idle -> running\",\n", count: 600) + "]\n",
        "let prompts = [\n" + String(repeating: "    \"Voulez-vous continuer ?\",\n", count: 600) + "]\n",
        // Blocks after a literal, a postfix operator, a generic type and a
        // trailing closure, and a `repeat` loop, each ending its `if`.
        "func f() {\n" + String(repeating: "    if a == 1 { g() }\n    if a == \"x\" { g() }\n", count: 600) + "}\n",
        "func f() {\n"
            + String(repeating: "    if a! == b { try g() }\n    if let b = a as? Int? { try g() }\n", count: 600)
            + "}\n",
        "func f() {\n    if x is Array<Int> { g() }\n" + String(repeating: "    try g()\n", count: 600) + "}\n",
        "func f() {\n" + String(repeating: "    if xs.contains { $0 > 1 } { try g() }\n", count: 600) + "}\n",
        "func f() {\n    repeat { n += 1 } while n < 3\n" + String(repeating: "    try g()\n", count: 600) + "}\n",
        // Lines of arrows in a string, which the second pass reads as code.
        "let edges = \"\"\"\n" + String(repeating: "A1 -> B\n", count: 600) + "\"\"\"\n",
        "let rocks = \"\"\"\n" + String(repeating: "498,4 -> 498,6 -> 496,6\n", count: 600) + "\"\"\"\n",
        // Raw identifiers, whose text is a name's.
        String(repeating: "func `can't fail; won't throw: try if`() {}\n", count: 600),
    ]

    /// Shapes nested past their limits through brackets, lines and comments,
    /// with the shape each is refused for.
    static let carriedCases: [(String, NestingScan.Shape)] = [
        ("let x = " + nested("a ? { ", " } : a", depth: 600), .conditionalOperators),
        ("x = " + nested("a ? b = ", " : a", depth: 600), .conditionalOperators),
        ("let x = " + nested("try f { ", " }", depth: 600), .prefixKeywords),
        ("let x: " + nested("((A) -> ", ")", depth: 600, inner: "A"), .functionTypes),
        ("let x = " + nested("if ", " {}", depth: 600), .prefixKeywords),
        ("let x = " + nested("switch ", " {}", depth: 600), .prefixKeywords),
        ("let x = " + String(repeating: "repeat a + ", count: 600) + "a", .prefixKeywords),
        ("if case " + String(repeating: "let ", count: 600) + "x = y {}", .prefixKeywords),
        (
            "let x = " + String(repeating: String(repeating: "try ", count: 400) + "if a,\n", count: 2) + "a {} {}",
            .prefixKeywords
        ),
        ("let x = " + String(repeating: "try\n// c\n", count: 600) + "a", .prefixKeywords),
        // Spelled as the lexer reads them: a `?` bound to nothing before it,
        // whatever follows; pattern words beyond `let` and `var`; space the
        // lexer skips; and a declaration word that is a name.
        (
            "let x = " + String(repeating: "a ?", count: 600) + "a" + String(repeating: " :a", count: 600),
            .conditionalOperators
        ),
        ("let x = " + nested("a ?\u{0B}", " : a", depth: 600), .conditionalOperators),
        ("let x = " + nested("a/**/? ", " : a", depth: 600), .conditionalOperators),
        ("for " + String(repeating: "inout ", count: 600) + "x in y {}", .prefixKeywords),
        ("if case " + String(repeating: "borrowing ", count: 600) + "x = y {}", .prefixKeywords),
        ("if case " + String(repeating: "let\u{0C}", count: 600) + "x = y {}", .prefixKeywords),
        ("if case " + String(repeating: "let\u{0}", count: 600) + "x = y {}", .prefixKeywords),
        ("let x = " + String(repeating: "try\u{A0}", count: 600) + "a", .prefixKeywords),
        ("if case " + String(repeating: "let\u{2028}", count: 600) + "x = y {}", .prefixKeywords),
        ("if a {}" + String(repeating: "\n\u{A0}else if a {}", count: 600), .prefixKeywords),
        ("let x: " + String(repeating: "(A) -> A.init -> ", count: 600) + "A", .functionTypes),
        ("let x: " + String(repeating: "@`var` (A) -> ", count: 600) + "A", .functionTypes),
        // A line that goes on, a label's colon, an operator's dot, a block
        // inside a condition, and a member's name after space.
        (
            "let x = " + String(repeating: "a ? b + b\nis T || ", count: 600) + "a"
                + String(repeating: " : a", count: 600),
            .conditionalOperators
        ),
        (
            "let x = " + String(repeating: "a ? b as\nT ? ", count: 600) + "a"
                + String(repeating: " : a : a", count: 600),
            .conditionalOperators
        ),
        (
            "let x = " + String(repeating: "a ? f {} x: {} + ", count: 600) + "a"
                + String(repeating: " : a", count: 600),
            .conditionalOperators
        ),
        ("let x = " + String(repeating: "if a...", count: 600) + nested("a {}", " {}", depth: 600), .prefixKeywords),
        (
            "let x = " + String(repeating: String(repeating: "if a == ", count: 400) + "if a {}\nas T == ", count: 2)
                + "a" + String(repeating: " {}", count: 802),
            .prefixKeywords
        ),
        ("let x: " + String(repeating: "(A) -> A. init -> ", count: 600) + "A", .functionTypes),
        // `if`s still pending after an inner one's blocks, across a line
        // that goes on or one the parser reads on from; blocks that are
        // trailing closures; lines that go on with an arrow's effects; and
        // raw identifiers, and a member's name after a comment.
        (
            "let x = " + String(repeating: String(repeating: "if ", count: 300) + "a {} else {}\nas T == ", count: 3)
                + "a",
            .prefixKeywords
        ),
        (
            "let x = " + String(repeating: String(repeating: "if ", count: 300) + "a {} else {}\nfoo == ", count: 3)
                + "a",
            .prefixKeywords
        ),
        (
            "let x = " + String(
                repeating: String(repeating: "if ", count: 300) + String(repeating: "a {} == ", count: 300)
                    + "a {} else {}\nfoo == ",
                count: 3
            ) + "a",
            .prefixKeywords
        ),
        (
            "let x = " + String(repeating: String(repeating: "a ? ", count: 300) + "a\nthrows -> ", count: 3) + "a",
            .conditionalOperators
        ),
        ("let x = " + String(repeating: "`;` ? ", count: 600) + "a", .conditionalOperators),
        ("let x = " + String(repeating: "`:` ? `:` ? ", count: 300) + "a", .conditionalOperators),
        ("let x: " + String(repeating: "@`;` (A) -> ", count: 600) + "A", .functionTypes),
        ("let x: " + String(repeating: "@`a let` (A) -> ", count: 600) + "A", .functionTypes),
        ("let x: " + String(repeating: "(A) -> @A./**/let ", count: 600) + "A", .functionTypes),
        // A comment's end unbinds the operator after it.
        ("f(" + String(repeating: "if a/**/+ {\n}, ", count: 600), .prefixKeywords),
    ]

    static let commentAndStringCases: [String] = [
        "// " + nested("[", "]", depth: 40),
        "/* " + nested("[", "]", depth: 40) + " /* nested */ still a comment */",
        "let s = \"" + String(repeating: "[", count: 40) + "\"",
        "let s = \"\"\"\n" + String(repeating: "[", count: 40) + "\n\"\"\"",
        "let s = #\"" + String(repeating: "[\\(", count: 40) + "\"#",
        "let s = \"#if A\"\n" + String(repeating: "let t = \"#if A\"\n", count: 600),
        "let s = \"\\\"" + String(repeating: "[", count: 40) + "\"",
    ]

    static let comparisonCases: [String] = [
        String(repeating: "if a < b { c() }\n", count: 600),
        String(repeating: "x = a < b; ", count: 600),
        String(repeating: "let x = a < b\n", count: 600),
        String(repeating: "for i in 0..<n {}\n", count: 600),
        String(repeating: "a <<= 1; b <= c\n", count: 600),
    ]

    @Test("real files pass the scan", .enabled(if: Corpus.isNetworkAllowed))
    func realFiles() async throws {
        let files = try await Corpus.argumentParserFiles() + Corpus.ownFiles
        let excesses = files.compactMap { file in NestingScan.firstExcess(in: file.source).map { (file.path, $0) } }
        #expect(excesses.isEmpty, "\(excesses)")
    }

    @Test(
        "each shape past its limit is found, at the line where it goes past",
        arguments: excessCases
    )
    func excess(source: String, excess: Excess) {
        #expect(NestingScan.firstExcess(in: source) == excess)
    }

    @Test(
        "shapes up to their limits pass",
        arguments: withinLimitCases
    )
    func withinLimits(source: String) {
        #expect(NestingScan.firstExcess(in: source) == nil)
    }

    @Test("honest code with many of what the new counters count, none nested, passes", arguments: honestCases)
    func honest(source: String) {
        #expect(NestingScan.firstExcess(in: source) == nil)
    }

    @Test("shapes carried through brackets, lines and comments are counted", arguments: carriedCases)
    func carried(source: String, shape: NestingScan.Shape) {
        #expect(NestingScan.firstExcess(in: source)?.shape == shape)
    }

    @Test("nested arrays are budgeted over the whole file")
    func squareBracketBudget() {
        let site = "let x = " + Self.nested("[", "]", depth: 16) + "\n"
        #expect(NestingScan.firstExcess(in: String(repeating: site, count: 30)) == nil)
        #expect(NestingScan.firstExcess(in: String(repeating: site, count: 40))?.shape == .squareBrackets)
    }

    @Test(
        "square brackets in comments and string literals don't count",
        arguments: commentAndStringCases
    )
    func commentsAndStrings(source: String) {
        #expect(NestingScan.firstExcess(in: source) == nil)
    }

    @Test(
        "comparisons don't add up past braces, semicolons and assignments",
        arguments: comparisonCases
    )
    func comparisons(source: String) {
        #expect(NestingScan.firstExcess(in: source) == nil)
    }

    @Test(
        "the shapes that crash are counted however literals hide them",
        arguments: [
            // A regex literal holding a quote puts a string-following scan
            // out of step for the rest of its line.
            "let r = /\"/; let x = " + nested("\"\\(", ")\"", depth: 513, inner: "1"),
            "let r = /\"/; let x: " + nested("A<", ">", depth: 513, inner: "B"),
            "let r = /\"/; let x = " + nested("a ? ", " : a", depth: 513),
            "let r = /\"/; let x = " + String(repeating: "try ", count: 513) + "f()",
        ]
    )
    func hiddenByLiterals(source: String) {
        #expect(NestingScan.firstExcess(in: source) != nil)
    }

    @Test("an unterminated string ends at its line, as the parser recovers")
    func unterminatedString() {
        let source = "let s = \"open\n" + "let x = " + Self.nested("[", "]", depth: 25)
        #expect(NestingScan.firstExcess(in: source) == Excess(shape: .squareBrackets, line: 2))
    }

    // A quarter of a megabyte: a scan quadratic in it would take hours. The
    // scan takes well under a second a megabyte in a debug build, on macOS
    // and in the swift:6.2 container alike; the limit is generous because
    // its clock starts before the body has a thread, and a loaded runner
    // can leave the body waiting for one, which the limit counts and the
    // measure around the scan doesn't.
    @Test(
        "the scan takes linear time on input made of what it looks at",
        // Five minutes, as the slow suites beside it have: on a loaded Linux
        // runner the test has reported 149 s, nearly all of it waiting for
        // threads.
        .timeLimit(.minutes(5)),
        arguments: ["#", "\"", "/*", "\\(", "<", "[]", "\"\\(", "#\"", "\n#if A", "\u{201C}a "]
    )
    func linear(unit: String) {
        let source = String(repeating: unit, count: 250_000 / unit.utf8.count)
        let elapsed = ContinuousClock().measure { _ = NestingScan.firstExcess(in: source) }
        #expect(elapsed < .seconds(30), "250 KB of \(unit.debugDescription) took \(elapsed)")
    }
}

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

    @Test("postfix operators before blocks, and trailing closures' labels, in short statements, pass")
    func honestLexemes() {
        let source = "func f() {\n"
            + String(repeating: "    if a.b! { g() }\n    if c?.d == e { g() }\n    h { } x: { }\n", count: 600) + "}\n"
        #expect(NestingScan.firstExcess(in: source) == nil)
    }
}
