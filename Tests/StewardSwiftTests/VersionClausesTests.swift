import SwiftParser
import SwiftSyntax
import Testing
@testable import StewardSwift

/// Which syntax errors a rule reads a file past: those in `#if` clauses a
/// compiler parses only at the version their condition names.
@Suite("Version clauses")
struct VersionClausesTests {
    static let junk = "this is ) not swift {{"

    /// The lines of the clauses that hold every error in `source`, or nil.
    static func lines(_ source: String) -> [Int]? {
        let tree = Parser.parse(source: source)
        let lines = SourceLines(source: source)
        return VersionClauses.holdingEveryError(in: tree, lines: lines)
            .map { $0.map { lines.line(of: $0.clause.poundKeyword) } }
    }

    /// Each builds with Swift 6.4.2: the compiler doesn't parse the junk.
    static let readPastSources: [(String, [Int])] = [
        ("#if compiler(>=99)\n\(junk)\n#endif\nfunc real() {}\n", [1]),
        ("#if swift(>=99)\n\(junk)\n#endif\n", [1]),
        ("#if _compiler_version(\"9999.0.0\")\n\(junk)\n#endif\n", [1]),
        ("#if (compiler(>=99))\n\(junk)\n#endif\n", [1]),
        ("#if `compiler`(>=99)\n\(junk)\n#endif\n", [1]),
        ("#if `swift`(>=99)\n\(junk)\n#endif\n", [1]),
        ("#if `_compiler_version`(\"9999.0.0\")\n\(junk)\n#endif\n", [1]),
        ("#if !compiler(<99)\n\(junk)\n#endif\n", [1]),
        ("#if compiler(>=99) && os(macOS)\n\(junk)\n#endif\n", [1]),
        ("#if NEVERSET && compiler(>=99)\n\(junk)\n#endif\n", [1]),
        ("#if compiler(>=99) || swift(>=99)\n\(junk)\n#endif\n", [1]),
        ("#if NEVERSET\n#if compiler(>=99)\n\(junk)\n#endif\n#endif\n", [2]),
        ("struct S {\n#if compiler(>=99)\n\(junk)\n#endif\nfunc real() {}\n}\n", [2]),
        ("#if compiler(<99)\nfunc a() {}\n#else\n\(junk)\n#endif\n", [3]),
        ("#if compiler(<99)\nfunc a() {}\n#elseif NEVERSET\n\(junk)\n#endif\n", [3]),
        ("#if compiler(<99)\nfunc a() {}\n#elseif os(macOS)\nfunc b() {}\n#else\n\(junk)\n#endif\n", [5]),
        ("#if compiler(<99) || NEVERSET\nfunc a() {}\n#else\n\(junk)\n#endif\n", [3]),
        ("#if NEVERSET\nfunc a() {}\n#elseif compiler(<99)\nfunc b() {}\n#else\n\(junk)\n#endif\n", [5]),
        // Brackets left open or closed alone stay in the clause.
        ("struct S {\n#if compiler(>=99)\n}\n#endif\nfunc real() {}\n}\n", [2]),
        ("#if compiler(>=99)\nfunc f() {\n#endif\nfunc real() {}\n", [1]),
        ("#if compiler(>=99)\nstruct T {\n#endif\nfunc real() {}\n", [1]),
        ("#if compiler(>=99)\nlet x = {\n#endif\nfunc real() {}\n", [1]),
        ("#if compiler(>=99)\n\(junk)\n#endif\n#if swift(>=99)\n\(junk)\n#endif\n", [1, 4]),
        // A comment that starts on the directive's line, and ends after it.
        ("#if compiler(>=99) /* for a later\n   compiler */\n\(junk)\n#endif\n", [1]),
        // Junk before an `#else`, in the clause before it. (An unclosed
        // `{` there leads swift-syntax 602 past the `#endif`, and the file
        // is skipped.)
        ("#if compiler(>=99)\nlet x = future syntax here ) ]\n#else\nfunc b() {}\n#endif\n", [1]),
        ("#if compiler(>=99)\nlet x = future syntax here ) ]\n#elseif os(macOS)\nfunc b() {}\n#endif\n", [1]),
        ("#if compiler(>=99)\n)\n#else\n#endif\nclass Loose {}\n", [1]),
        ("#if compiler(>=99)\n)\n#elseif os(macOS)\nfunc b() {}\n#endif\nclass Loose {}\n", [1]),
        // A lexical error in the code, too.
        ("#if compiler(>=99)\nlet x = 0xGG\n#endif\n", [1]),
        ("func a() {}\n", []),
    ]

    @Test(
        "errors in a clause whose condition, or an earlier clause's, names a compiler version are read past",
        arguments: readPastSources,
    )
    func readPast(source: String, lines: [Int]) {
        #expect(Self.lines(source) == lines)
    }

    static let notReadPastSources: [String] = [
        "#if os(Windows)\n\(junk)\n#endif\n",
        "#if os(macOS)\nfunc a() {}\n#else\n\(junk)\n#endif\n",
        "#if canImport(Foundation, _version: 99999)\n\(junk)\n#endif\n",
        "#if hasFeature(NoSuchFeatureEver)\n\(junk)\n#endif\n",
        "#if compiler(>=99)\nfunc a() {}\n#endif\n\(junk)\n",
        "#if compiler(>=99)\nfunc a() {}\n",
        "func a( {\n",
        // Lexical errors, on a token that is there.
        "let x = 0xGG\n",
        "func a() {}\n/*",
        // An `#if` in a declaration's attributes, or a postfix chain, whose
        // code can't be left out.
        "/// Documented.\n#if compiler(>=99)\n@available(*, introduced: )\n#endif\npublic func f() {}\n",
        "struct S {\n#if compiler(>=99)\n@available(*, introduced: )\n#endif\nfunc f() {}\n}\n",
        "let x = foo\n#if compiler(>=99)\n.future syntax here ) ]\n#else\n.bar()\n#endif\n",
        "let x = foo\n#if compiler(>=99)\n.future(0xGG)\n#else\n.bar()\n#endif\n",
        // A directive's line is always parsed.
        "#if compiler(>=99) )\nfunc a() {}\n#endif\n",
        "#if compiler(<99)\nfunc a() {}\n#else garbage\nfunc b() {}\n#endif\n",
    ]

    @Test("errors anywhere else keep the file from the check", arguments: notReadPastSources)
    func notReadPast(source: String) {
        #expect(Self.lines(source) == nil)
    }

    @Test("blanking a block keeps every line, and leaves a source with no error")
    func blanking() throws {
        let source = "struct S {\n#if compiler(>=99) // later\nprivate func ( é\n#endif\nfunc real() {}\n}\n"
        let tree = Parser.parse(source: source)
        let lines = SourceLines(source: source)
        let clauses = try #require(VersionClauses.holdingEveryError(in: tree, lines: lines))
        let blanked = VersionClauses.blanking(clauses, in: source)
        let blankLine = String(repeating: " ", count: "private func ( é".utf8.count)
        #expect(blanked == "struct S {\n#if compiler(>=99) // later\n\(blankLine)\n#endif\nfunc real() {}\n}\n")
        #expect(blanked.utf8.count == source.utf8.count)
        #expect(!Parser.parse(source: blanked).hasError)
    }

    @Test("an #endif mid-line ends the block, as the compiler reads it, so code after it is read")
    func midLineEndif() throws {
        for junk in ["garbage ( #endif", "garbage /\n#endif"] {
            let source = "#if compiler(>=99)\n\(junk)\nfunc real() {}\n"
            #expect(Self.lines(source) == [1], "\(junk)")
            #expect(try SwiftFile(source: source, path: "A.swift").functions.map(\.name) == ["real"], "\(junk)")
        }
    }

    @Test("a string, a regex or a comment across an #endif is one token, as the compiler reads it")
    func tokenAcrossEndif() throws {
        for (open, close) in [("let s = \"\"\"", "\"\"\""), ("let r = #/", "/#"), ("/*", "*/")] {
            let source = "#if compiler(>=99)\n\(open)\n#endif\nfunc real() {}\n\(close)\n#endif\nfunc after() {}\n"
            let file = try SwiftFile(source: source, path: "A.swift")
            #expect(!file.syntax.hasError, "\(open)")
            #expect(file.functions.map(\.name) == ["after"], "\(open)")
        }
    }
}
