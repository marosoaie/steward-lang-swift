import StewardSwift
import StewardTesting
import Testing
@testable import ReadmeDangerfile

/// The README's worked rules, each run on a pull request that creates a
/// file with what it looks for, and what it should let pass.
@Suite("The README: worked rules")
struct WorkedRulesTests {
    /// The findings `rule` makes on a pull request that creates `path`.
    static func findings(_ rule: Rule, _ path: String, _ source: String) async throws -> [Finding] {
        try await rule.evaluate(try SourceChange.context(from: [:], to: [path: source]))
    }

    @Test("a function that returns LoadResult is async")
    func asyncLoaders() async throws {
        let source = """
            struct FeedLoader {
                func load() -> LoadResult { .empty }
                func reload() async -> LoadResult { .empty }
            }

            """
        #expect(try await Self.findings(Checks.asyncLoaders, "Sources/FeedLoader.swift", source) == [
            .failure(
                "`load` returns `LoadResult`, so it's `async`.",
                at: Location(path: "Sources/FeedLoader.swift", line: 2),
            ),
        ])
    }

    @Test("private members come last in their type or extension")
    func privateLast() async throws {
        let source = """
            struct Feed {
                private var cache: [Item] = []
                func refresh() {}
                private func merge() {}
            }

            extension Feed {
                func clear() {}
            }

            """
        #expect(try await Self.findings(Checks.privateLast, "Sources/Feed.swift", source) == [
            .warning("`refresh` follows a private member.", at: Location(path: "Sources/Feed.swift", line: 3)),
        ])
    }

    @Test("a class is final unless it's open")
    func finalClasses() async throws {
        let source = """
            class Cache {}
            final class Store {}
            open class Base {}
            struct Value {}

            """
        #expect(try await Self.findings(Checks.finalClasses, "Sources/Cache.swift", source) == [
            .warning("Class `Cache` isn't `final`.", at: Location(path: "Sources/Cache.swift", line: 1)),
        ])
    }

    @Test("a public struct has a public initializer")
    func publicInitializers() async throws {
        let source = """
            public struct Item {
                public var name: String
            }

            public struct Tag {
                public var name: String
                public init(name: String) { self.name = name }
            }

            struct Internal {}

            """
        #expect(try await Self.findings(Checks.publicInitializers, "Sources/Item.swift", source) == [
            .warning(
                "Public struct `Item` has no public initializer.",
                at: Location(path: "Sources/Item.swift", line: 1),
            ),
        ])
        // The gap the README names: a public extension makes the struct
        // nested in it public, and the struct's own lines don't change.
        let exposed = try SourceChange.context(
            from: ["Sources/Feed.swift": "extension Feed {\n    struct Page {}\n}\n"],
            to: ["Sources/Feed.swift": "public extension Feed {\n    struct Page {}\n}\n"],
        )
        #expect(try await Checks.publicInitializers.evaluate(exposed).isEmpty)
        // And what the default scope spares: a top-level struct the pull
        // request didn't touch.
        let elsewhere = try SourceChange.context(
            from: ["Sources/Feed.swift": "public struct Feed {}\n\nfunc helper() {}\n"],
            to: ["Sources/Feed.swift": "public struct Feed {}\n\nfunc helper() { print(1) }\n"],
        )
        #expect(try await Checks.publicInitializers.evaluate(elsewhere).isEmpty)
    }

    @Test("no @testable import outside Tests/")
    func testableImports() async throws {
        let source = "import Foundation\n@testable import FeedKit\n"
        #expect(try await Self.findings(Checks.testableImports, "Sources/App/App.swift", source) == [
            .failure("`@testable import FeedKit` is for tests.", at: Location(path: "Sources/App/App.swift", line: 2)),
        ])
        #expect(try await Self.findings(Checks.testableImports, "Tests/AppTests/AppTests.swift", source).isEmpty)
        // A move out of Tests/ changes no line, and still breaks the rule.
        let moved = try SourceChange.context(
            from: ["Tests/AppTests/Helpers.swift": source],
            to: ["Sources/App/Helpers.swift": source],
        )
        #expect(try await Checks.testableImports.evaluate(moved) == [
            .failure(
                "`@testable import FeedKit` is for tests.",
                at: Location(path: "Sources/App/Helpers.swift", line: 2),
            ),
        ])
    }

    @Test("a Bool parameter is a flag")
    func flagParameters() async throws {
        let source = "func load(force: Bool, from url: URL) {}\n"
        #expect(try await Self.findings(Checks.flagParameters, "Sources/Loader.swift", source) == [
            .message("`force` is a `Bool` flag.", at: Location(path: "Sources/Loader.swift", line: 1)),
        ])
    }

    @Test("a public function has a doc comment")
    func documentedPublicAPI() async throws {
        let source = """
            /// Loads the feed.
            public func load() {}

            @discardableResult
            public func reload() -> Bool { true }

            func helper() {}

            """
        #expect(try await Self.findings(Checks.documentedPublicAPI, "Sources/Feed.swift", source) == [
            .warning("Public function `reload` has no doc comment.", at: Location(path: "Sources/Feed.swift", line: 5)),
        ])
        // The gap the README names: a public extension makes the functions
        // in it public, and their own lines don't change.
        let exposed = try SourceChange.context(
            from: ["Sources/Feed.swift": "extension Feed {\n    func load() {}\n}\n"],
            to: ["Sources/Feed.swift": "public extension Feed {\n    func load() {}\n}\n"],
        )
        #expect(try await Checks.documentedPublicAPI.evaluate(exposed).isEmpty)
        // And its second: a protocol that becomes public makes its
        // requirements public, and their lines don't change.
        let requirement = try SourceChange.context(
            from: ["Sources/Feed.swift": "protocol Loading {\n    func load()\n}\n"],
            to: ["Sources/Feed.swift": "public protocol Loading {\n    func load()\n}\n"],
        )
        #expect(try await Checks.documentedPublicAPI.evaluate(requirement).isEmpty)
    }
}
