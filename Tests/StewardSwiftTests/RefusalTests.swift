import Foundation
import Testing
@testable import StewardSwift

@Suite("Refusals")
struct RefusalTests {
    typealias Refusal = SwiftFile.Refusal

    static func nested(_ open: String, _ close: String, depth: Int, inner: String) -> String {
        String(repeating: open, count: depth) + inner + String(repeating: close, count: depth)
    }

    static let shapes: [(String, Refusal)] = [
        (
            "let a = 1\nlet x = " + nested("[", "]", depth: 22, inner: "1"),
            .nestingTooDeep(.squareBrackets, line: 2, limit: 1 << 22),
        ),
        ("let x: " + nested("A<", ">", depth: 600, inner: "B"), .nestingTooDeep(.angleBrackets, line: 1, limit: 512)),
        (
            nested("#if A\n", "#endif\n", depth: 600, inner: ""),
            .nestingTooDeep(.conditionalCompilation, line: 513, limit: 512),
        ),
        (
            nested("/**/#if A\n", "#endif\n", depth: 600, inner: ""),
            .nestingTooDeep(.conditionalCompilation, line: 513, limit: 512),
        ),
        (
            "let x = " + nested("\"\\(", ")\"", depth: 600, inner: "1"),
            .nestingTooDeep(.interpolation, line: 1, limit: 512),
        ),
        // Without their counters, these would be read and refused only
        // after the parse, as too deep a tree: at a few thousand levels,
        // they overflow the parse's stack first.
        (
            "let a = true\nlet x = " + nested("a ? ", " : a", depth: 600, inner: "a"),
            .nestingTooDeep(.conditionalOperators, line: 2, limit: 512),
        ),
        (
            "func f() throws -> Int { 1 }\nlet x = " + String(repeating: "try ", count: 600) + "f()",
            .nestingTooDeep(.prefixKeywords, line: 2, limit: 512),
        ),
        (
            "typealias A = Int\nlet x: " + String(repeating: "(A) -> ", count: 600) + "A",
            .nestingTooDeep(.functionTypes, line: 2, limit: 512),
        ),
        (
            "let a = true\nif a {}" + String(repeating: " else if a {}", count: 600),
            .nestingTooDeep(.prefixKeywords, line: 2, limit: 512),
        ),
    ]

    @Test("a shape nested past its limit is refused before parsing, with its line and limit", arguments: shapes)
    func nestingTooDeep(source: String, refusal: Refusal) {
        #expect(throws: refusal) { try SwiftFile(source: source, path: "Sources/Deep.swift") }
    }

    @Test("source with syntax errors isn't refused: it's read, and says so")
    func syntaxErrorsAreRead() throws {
        let file = try SwiftFile(source: "func load( {\nfunc after() {}", path: "Sources/Broken.swift")
        #expect(file.syntax.hasError)
        #expect(file.functions.map(\.name).contains("after"))
    }

    @Test("the time limit is two seconds and 50 µs a byte")
    func timeLimit() {
        #expect(SwiftFile.timeLimit(forUTF8Count: 0) == .seconds(2))
        #expect(SwiftFile.timeLimit(forUTF8Count: 1_000_000) == .seconds(52))
        #expect(SwiftFile.timeLimit(forUTF8Count: .max) > .seconds(52))
    }

    @Test(
        "a parse that runs out of time is refused, and no other starts until it ends",
        // Five minutes, as the slow suites beside it have: alone the test takes
        // 6 s, and a slow runner's contention adds to that.
        .timeLimit(.minutes(5)),
    )
    func timeOutAndRunaway() throws {
        // About a megabyte of ordinary code: a few seconds to parse in a debug
        // build, far more than a millisecond.
        let slow = String(repeating: "let value = first + second * third - fourth\n", count: 24_000)
        let gate = ParseGate()
        #expect(throws: Refusal.timedOut(limit: .milliseconds(1))) {
            try SwiftFile.read(source: slow, path: "Slow.swift", timeLimit: .milliseconds(1), gate: gate)
        }
        #expect(!gate.isOpen)
        #expect(throws: Refusal.earlierParseStillRunning) {
            try SwiftFile.read(source: "func f() {}", path: "Next.swift", timeLimit: .seconds(10), gate: gate)
        }
        // The runaway ends on its own, and the gate opens again. The wait
        // blocks its thread: a test that suspends resumes behind every case
        // already queued, which other tests' parses can hold for as long as
        // the run lasts, and the time limit counts that.
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(90)
        while !gate.isOpen, clock.now < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        #expect(gate.isOpen)
        let file = try SwiftFile.read(source: "func f() {}", path: "Next.swift", timeLimit: .seconds(10), gate: gate)
        #expect(file.functions.map(\.name) == ["f"])
    }

    @Test(
        "a refusal says what to change",
        arguments: [
            (Refusal.nestingTooDeep(.squareBrackets, line: 7, limit: 1 << 22), "Line 7 nests `[` too deeply"),
            (.nestingTooDeep(.angleBrackets, line: 3, limit: 512), "Line 3 goes past 512 unclosed `<`"),
            (.nestingTooDeep(.conditionalOperators, line: 3, limit: 512), "past 512 nested `? :` operators"),
            (.nestingTooDeep(.prefixKeywords, line: 3, limit: 512), "past 512 nested keywords such as `try`"),
            (.nestingTooDeep(.functionTypes, line: 3, limit: 512), "past 512 nested `->` function types"),
            (.syntaxTreeTooDeep(depth: 600, limit: 512), "600 levels deep, past the 512"),
            (.nestedPastParserLimit(limit: 256), "more than 256 levels deep"),
            (.timedOut(limit: .seconds(52)), "didn't finish within 52 s"),
            (.earlierParseStillRunning, "An earlier file's parse ran out of time"),
            (.regexFollowedAcrossLines(line: 2), "Line 2 has a `/…/` literal"),
            (.rawIdentifierReadAsCode(line: 4), "Line 4 has a raw identifier"),
        ],
    )
    func descriptions(refusal: Refusal, text: String) {
        #expect(refusal.description.contains(text), "\(refusal.description)")
    }
}
