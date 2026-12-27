import Foundation
import StewardTesting
import Synchronization
import Testing
@testable import StewardSwift

extension SwiftSourceRuleTests {
    @Test("a comment after a /…/ literal that runs onto later lines is a failure whatever the skip kind")
    func regexFollowedAcrossLines() async throws {
        let source = "let r = /a/ /* open\nclass Later {}\n*/\n"
        let context = try Self.created(["Sources/Never.swift": source, "Sources/Z.swift": Self.good])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: .message, Self.everyFunction)
        let refusal = SwiftFile.Refusal.regexFollowedAcrossLines(line: 1)
        #expect(try await rule.evaluate(context) == [
            .failure(
                "Rule “Functions” couldn't read `Sources/Never.swift`. \(refusal)",
                at: Location(path: "Sources/Never.swift"),
            ),
            .message("a", at: Location(path: "Sources/Z.swift", line: 1)),
        ])
    }

    @Test(
        "a version block a compiler could end elsewhere, through a /…/ the parser doesn't read, isn't read past",
        arguments: [Finding.Kind.warning, .failure],
    )
    func regexOpenerInVersionBlock(kind: Finding.Kind) async throws {
        let source = "#if compiler(>=6.0)\nfunc f() -> Regex<Substring> {\n  return/\"\"\"/\n}\n#endif\n"
            + "public class Loose {}\n#if compiler(>=6.0)\nfunc h() -> Any { /\"\"\"/ }\n#endif\n"
        let context = try Self.created(["Sources/Never.swift": source])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: kind, Self.everyFunction)
        let refusal = SwiftFile.Refusal.regexFollowedAcrossLines(line: 3)
        #expect(try await rule.evaluate(context) == [
            .failure(
                "Rule “Functions” couldn't read `Sources/Never.swift`. \(refusal)",
                at: Location(path: "Sources/Never.swift"),
            ),
        ])
    }

    @Test(
        "a version block with a directive after a / the parser reads as an operator isn't read past",
        arguments: [Finding.Kind.warning, .failure],
    )
    func regexDirectiveInVersionBlock(kind: Finding.Kind) async throws {
        let source = "#if compiler(>=6.0)\nfunc f() -> Any {\n  return/#if x/\n}\n#endif\npublic class Loose {}\n"
            + "#if compiler(>=6.0)\nfunc g() -> Any { return/#endif/ }\n#endif\n"
        let context = try Self.created(["Sources/Never.swift": source])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: kind, Self.everyFunction)
        let found = try await rule.evaluate(context)
        #if canImport(SwiftSyntax603)
        let refusal = SwiftFile.Refusal.regexFollowedAcrossLines(line: 3)
        #expect(found == [
            .failure(
                "Rule “Functions” couldn't read `Sources/Never.swift`. \(refusal)",
                at: Location(path: "Sources/Never.swift"),
            ),
        ])
        #else
        // swift-syntax 602 doesn't read past such a block: the file is
        // skipped whole.
        #expect(found.map(\.kind) == [kind])
        #expect(found.first?.text.contains("skipped `Sources/Never.swift`, with syntax errors") == true)
        #endif
    }

    /// Version blocks whose directives the parser read past, in text it ran
    /// on.
    static let foreignDirectiveSources: [String] = [
        "#if compiler(>=6.0)\nfunc f() { _ = try!/\"\\(\"/ }\n#endif\npublic class Loose {}\n"
            + "#if compiler(>=6.0)\n#endif\n",
        "#if compiler(>=99)\nr = \"\\(\"\n#endif\npublic class Loose {}\n#if compiler(>=99)\n#endif\n",
        // Directives after code, a comment or a form feed on their lines.
        "#if compiler(>=99)\nr = \"\\(\"\nx #endif\npublic class Loose {}\n/* */ #if compiler(>=99)\n#endif\n",
        "#if compiler(>=99)\nr = \"\\(\"\n/* */ #endif\npublic class Loose {}\n/* */ #if compiler(>=99)\n"
            + "#endif\n",
        "#if compiler(>=99)\nr = \"\\(\"\n\u{0C}#endif\npublic class Loose {}\n\u{0C}#if compiler(>=99)\n"
            + "#endif\n",
        // A directive's name in a comment or a string, which the parser
        // may be out of step on, counts too.
        "#if compiler(>=99)\nfunc f() {\n    let x = ~~~ new syntax 1 2\n    /* As in:\n    #if DEBUG\n"
            + "    #endif\n    */\n}\n#endif\nclass Kept {}\n",
        "#if compiler(>=99)\nfunc f() -> String {\n    let x = ~~~ new syntax 1 2\n    return \"\"\"\n"
            + "    #if os(Linux)\n    #endif\n    \"\"\"\n}\n#endif\nclass Kept {}\n",
    ]

    @Test(
        "a version block with a directive the parser doesn't read as one, anywhere in it, is skipped with its file",
        arguments: foreignDirectiveSources,
    )
    func foreignDirectiveInVersionBlock(source: String) async throws {
        let context = try Self.created(["Sources/Never.swift": source])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: .warning, Self.everyFunction)
        let found = try await rule.evaluate(context)
        #expect(found.map(\.kind) == [.warning])
        #expect(found.first?.text.contains("skipped `Sources/Never.swift`, with syntax errors") == true, "\(found)")
    }

    /// Version blocks with a literal the parser couldn't read, a string's
    /// or a regex's, or a lexeme the lexer couldn't, whose end a compiler
    /// skipping the block finds elsewhere.
    static let brokenLiteralSources: [String] = [
        "#if compiler(>=99)\nlet s = \"\\(1\" #if X\n#endif\nclass Loose {}\n#if compiler(>=99)\n"
            + "let t = \"\\(1\" #endif\n#endif\n",
        "struct S {\n#if compiler(>=99)\nlet s = \"\\(1\" #if X\n#endif\nfunc load() -> LoadResult { fatalError() }\n"
            + "#if compiler(>=99)\nlet t = \"\\(1\" #endif\n#endif\n}\nstruct LoadResult {}\n",
        "#if compiler(>=99)\nlet s = \"\"\"\n\\(x\n\"\"\"\n#endif\n/*\n\"\"\"\n)\n\"\"\"\n#endif\nclass Loose {}\n"
            + "let t = \"*/\" // \"\n",
        "#if compiler(>=99)\nlet s = \"\"\"\n\\(x // )\n\"\"\"\n#endif\n/*\n\"\"\"\n)\n\"\"\"\n#endif\nclass Loose {}\n"
            + "let t = \"*/\" // \"\n",
        // A string the parser left outside a literal, an extended regex
        // with a `#` too many, and an opening curly quote.
        "struct S {\n#if compiler(>=99)\n} \"\\(1 } #if X\n#endif\nfunc load() -> LoadResult { fatalError() }\n"
            + "#if compiler(>=99)\n} \"\\(1 } #endif\n#endif\n}\nstruct LoadResult {}\n",
        "struct S {\n#if compiler(>=99)\nlet r = #/a/##\"\" #if X\n#endif\n"
            + "func load() -> LoadResult { fatalError() }\n"
            + "#if compiler(>=99)\nlet t = #/a/##\"\" #endif\n#endif\n}\nstruct LoadResult {}\n",
        "struct S {\n#if compiler(>=99)\nlet s = \u{201C}\\\"\" #if X\n#endif\n"
            + "func load() -> LoadResult { fatalError() }\n"
            + "#if compiler(>=99)\nlet t = \u{201C}\\\"\" #endif\n#endif\n}\nstruct LoadResult {}\n",
        // A raw identifier in an interpolation the parser couldn't read as
        // a name: after an `@`, and in an attribute's or a directive's
        // string.
        "#if compiler(>=99)\nlet s = \"\\(@`a(b`)\" /*\n#endif\nclass Later {}\n#if compiler(>=99)\n// */\n#endif\n",
        "#if compiler(>=99)\n@available(*, deprecated, message: \"x\\(`a(b`)\") /*\n#endif\nclass Later {}\n"
            + "#if compiler(>=99)\n// */\n#endif\n",
        "#if compiler(>=99)\n#sourceLocation(file: \"x\\(`a(b`)\", line: 1) /*\n#endif\nclass Later {}\n"
            + "#if compiler(>=99)\n// */\n#endif\n",
    ]

    @Test(
        "a version block with a literal the parser couldn't read, or a lexeme the lexer couldn't, is skipped",
        arguments: brokenLiteralSources,
    )
    func brokenLiteralInVersionBlock(source: String) async throws {
        let context = try Self.created(["Sources/Never.swift": source])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: .warning, Self.everyFunction)
        let found = try await rule.evaluate(context)
        #expect(found.map(\.kind) == [.warning])
        #expect(found.first?.text.contains("skipped `Sources/Never.swift`, with syntax errors") == true, "\(found)")
    }

    /// Version blocks with errors beside, and holding, a raw string's
    /// interpolation, whose pounds are its own.
    static let rawInterpolationSources: [String] = [
        "struct S {\n  let x = 1\n  var json: String { #\"{\"a\": \\#(x)}\"# }\n#if compiler(>=99)\n"
            + "  func f() -> some new Thing ~~ {}\n#endif\n  func load() {}\n}\n",
        "#if compiler(>=99)\nlet y = ~~~ new 1 2\nlet s = #\"raw \\#(x)\"#\n#endif\nfunc load() {}\n",
    ]

    @Test(
        "a version block with errors beside, or holding, a raw string's interpolation is read past",
        arguments: rawInterpolationSources,
    )
    func rawInterpolationNearVersionBlock(source: String) async throws {
        let context = try Self.created(["Sources/A.swift": source])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: .warning, Self.everyFunction)
        let found = try await rule.evaluate(context)
        #expect(found.map(\.text).contains("load"), "\(found)")
    }

    /// Version blocks whose comments or strings hold `/*`, `"""` or a
    /// directive, and whose `/` operators have space after them.
    static let commentSources: [String] = [
        "#if compiler(>=99)\n/// Doc.\nfunc f() {\n    /* note */\n    let x = ~~~ new syntax 1 2\n}\n#endif\n"
            + "class Kept {}\n",
        "#if compiler(>=99)\nfunc f() {\n    let x = ~~~ new syntax 1 2\n}\n// See https://a/ for \"\"\" strings\n"
            + "func g() {}\n#endif\nclass Kept {}\n",
        "#if compiler(>=99)\nfunc f() {\n    let x = ~~~ new syntax 1 2 // or #if x\n}\n#endif\nclass Kept {}\n",
        "#if compiler(>=99)\nfunc f() {\n    let x = ~~~ new syntax 1 2\n    let s = \"a/b /* c\"\n}\n#endif\n"
            + "class Kept {}\n",
        "#if compiler(>=99)\nfunc f(total: Int) {\n    let x = ~~~ new syntax 1 2\n"
            + "    let half = total / 2 /* rounds down */\n}\n#endif\nclass Kept {}\n",
        "#if compiler(>=99)\nfunc f(total: Int) {\n    let x = ~~~ new syntax 1 2\n"
            + "    let half = total / 2 // as in the #if below\n}\n#endif\nclass Kept {}\n",
    ]

    @Test(
        "a version block whose comments or strings hold `/*`, `\"\"\"` or a directive isn't refused",
        arguments: commentSources,
    )
    func commentsInVersionBlock(source: String) throws {
        let file = try SwiftFile(source: source, path: "A.swift")
        let lines = file.sourceLines
        let blocks = try #require(VersionClauses.holdingEveryError(in: file.syntax, lines: lines))
        let tokens = Array(file.syntax.tokens(viewMode: .sourceAccurate))
        #expect(RegexLines.firstOpenerAfterSlash(in: blocks, tokens: tokens, source: source, lines: lines) == nil)
    }

    @Test("a /…/ the parser leaves unplaced in a version block is refused, not read past, whatever the skip kind")
    func unplacedRegexInVersionBlock() async throws {
        let source = "#if compiler(>=99)\nfunc f(/a\"/) /* \"\n#endif\npublic class Loose {}\n"
            + "#if compiler(>=99)\n// */\n#endif\n"
        let context = try Self.created(["Sources/Never.swift": source])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: .warning, Self.everyFunction)
        let refusal = SwiftFile.Refusal.regexFollowedAcrossLines(line: 2)
        #expect(try await rule.evaluate(context) == [
            .failure(
                "Rule “Functions” couldn't read `Sources/Never.swift`. \(refusal)",
                at: Location(path: "Sources/Never.swift"),
            ),
        ])
    }
}
