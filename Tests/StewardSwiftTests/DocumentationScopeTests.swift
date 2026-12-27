import StewardTesting
import Testing
@testable import StewardSwift

/// Which changes to the comments above a declaration mark it, against what
/// the compiler attaches to it.
@Suite("Doc comments in the scopes")
struct DocumentationScopeTests {
    @Test(
        "a change to a doc comment marks its declaration across blank lines and plain comments",
        arguments: [
            ("/// A\n\nfunc f() {}\n", "/// B\n\nfunc f() {}\n"),
            ("/// A\n\n// MARK: - F\n\nfunc f() {}\n", "/// B\n\n// MARK: - F\n\nfunc f() {}\n"),
            ("/// A\n\n// plain\n/// B\nfunc f() {}\n", "/// C\n\n// plain\n/// B\nfunc f() {}\n"),
            ("/**\n A\n */\n\nfunc f() {}\n", "/**\n B\n */\n\nfunc f() {}\n"),
            ("// plain\n/// A\n\nfunc f() {}\n", "// other\n/// A\n\nfunc f() {}\n"),
            // A line of it deleted, the first, the last or the one between.
            ("/// A\n/// B\n/// C\n\nfunc f() {}\n", "/// B\n/// C\n\nfunc f() {}\n"),
            ("/// A\n/// B\n/// C\n\nfunc f() {}\n", "/// A\n/// B\n\nfunc f() {}\n"),
            ("/// A\n/// B\n/// C\n\nfunc f() {}\n", "/// A\n/// C\n\nfunc f() {}\n"),
            // The whole of it deleted, which attaches the one above, or
            // with the blank line below it.
            ("/// A\n\n/// B\n\nfunc f() {}\n", "/// A\n\nfunc f() {}\n"),
            ("/// A\n\nfunc f() {}\n", "func f() {}\n"),
        ],
    )
    func attached(base: String, head: String) async throws {
        #expect(try await SwiftSourceScopeTests.kept(.changedDeclarations, from: base, to: head) == ["f"])
    }

    @Test(
        "a change to a comment that isn't the declaration's, a blank line above it or its doc comment, doesn't mark it",
        arguments: [
            ("// A\n\nfunc f() {}\n", "// B\n\nfunc f() {}\n"),
            ("/* A */\n\nfunc f() {}\n", "/* B */\n\nfunc f() {}\n"),
            ("// A\n\n/// Doc\n\nfunc f() {}\n", "// B\n\n/// Doc\n\nfunc f() {}\n"),
            ("/// A\n\n/// Doc\n\nfunc f() {}\n", "/// B\n\n/// Doc\n\nfunc f() {}\n"),
            ("/// A\n\n#if true\nfunc f() {}\n#endif\n", "/// B\n\n#if true\nfunc f() {}\n#endif\n"),
            // Deleted, with the blank line left behind.
            ("// A\n\nfunc f() {}\n", "\nfunc f() {}\n"),
            ("import A\nimport B\n\nfunc f() {}\n", "import A\n\nfunc f() {}\n"),
        ],
    )
    func detached(base: String, head: String) async throws {
        #expect(try await SwiftSourceScopeTests.kept(.changedDeclarations, from: base, to: head).isEmpty)
    }

    // The head has nothing left of the comment, and what's there is what a
    // deleted import or plain comment leaves too, as `detached` has it.
    @Test(
        "a whole doc comment deleted from above a blank line, or made a plain one, is the known false negative",
        arguments: ["\nfunc f() {}\n", "// A\n\nfunc f() {}\n"],
    )
    func deletedWhole(head: String) async throws {
        let kept = try await SwiftSourceScopeTests.kept(.changedDeclarations, from: "/// A\n\nfunc f() {}\n", to: head)
        #expect(kept.isEmpty)
    }

    @Test("an import and a statement have no doc comment: one above a blank line stays out")
    func undocumentable() async throws {
        let base = "/// Header.\n\nimport A\n\n/// Note.\n\nprint(1)\n"
        let head = base.replacing("Header", with: "Heading").replacing("Note", with: "Notes")
        let kept = try await SwiftSourceScopeTests.kept(
            .changedDeclarations,
            from: base,
            to: head,
            by: SwiftSourceScopeTests.lines(7),
        )
        #expect(kept == ["1", "5"])
    }

    @Test("under changedTypes a type's doc comment above a blank line changes the type, and what's in its braces")
    func types() async throws {
        let base = "/// A\n\nstruct S {\n    func a() {}\n}\n\n/// B\n\nstruct T {\n    func b() {}\n}\n"
        let head = base.replacing("/// A", with: "/// C")
        #expect(try await SwiftSourceScopeTests.kept(.changedTypes, from: base, to: head) == ["a"])
        let types = try await SwiftSourceScopeTests.kept(
            .changedDeclarations,
            from: base,
            to: head,
            by: SwiftSourceScopeTests.everyType,
        )
        #expect(types == ["S"])
    }

    // `SymbolGraphOracleTests` holds the shapes' texts to the compiler, so
    // this holds the scope to what the compiler attaches.
    @Test(
        "a line added to a doc comment, or deleted from it, marks its declaration, in every shape the compiler reads",
        arguments: DocumentationShape.all,
    )
    func everyLine(shape: DocumentationShape) throws {
        let source = shape.source(naming: "f") + "\n"
        // By scalar, as git counts lines: a CRLF is one `Character`.
        let lines = source.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let compared = try lines.indices.dropLast().filter { index in
            var others = lines
            others.remove(at: index)
            let without = others.joined(separator: "\n")
            guard
                let (with, keepsAdded) = try Self.reading(source, line: index + 1),
                let (text, keepsDeleted) = try Self.reading(without, line: index + 1, isDeletion: true),
                with != text
            else { return false }
            let line = "line \(index + 1), \(lines[index].debugDescription)"
            // A blank line added above a doc comment can cut one off it,
            // and is above it: what a new declaration above adds too.
            #expect(keepsAdded || lines[index].allSatisfy(\.isWhitespace), "\(line) added")
            // One deleted from above a blank line is the known false
            // negative, as in `deletedWhole`.
            #expect(keepsDeleted || others[index].allSatisfy(\.isWhitespace), "\(line) deleted")
            return true
        }
        #expect(!compared.isEmpty || shape.text?.isEmpty != false, "no line changes the doc comment")
    }

    /// The doc comment of `source`'s function `f`, and whether the default
    /// scope keeps a finding at it when a pull request adds `line`, or
    /// deletes what stood before it; nil when `source` has syntax errors or
    /// no `f`.
    private static func reading(
        _ source: String,
        line: Int,
        isDeletion: Bool = false,
    ) throws -> (documentation: String?, isKept: Bool)? {
        let file = try Sample.file(source)
        guard !file.syntax.hasError, let function = file.functions.first(where: { $0.name == "f" }) else { return nil }
        let scoped = ScopedFindings(
            file: file,
            changed: ChangedFile(
                path: file.path,
                contents: Array(source.utf8),
                changedLineNumbers: LineRangeSet(isDeletion ? [] : [line...line]),
                lineNumbersAfterDeletions: LineRangeSet(isDeletion ? [line...line] : []),
            ),
            scope: .changedDeclarations,
        )
        return (function.documentation, scoped.keeps(.message("", at: function.location)))
    }
}
