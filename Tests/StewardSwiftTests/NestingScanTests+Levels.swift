import Testing
@testable import StewardSwift

/// `<` counted at the level of brackets it's in.
extension NestingScanTests {
    /// `<` past the limit, each open through a bracket opened after it,
    /// whatever closes or ends inside that bracket.
    static let levelExcessCases: [String] = [
        "let x = " + String(repeating: "A<@X(1 > 2) ", count: 513),
        "let x = " + String(repeating: "A<@X({}) ", count: 513),
        "let x = " + String(repeating: "A<@X(a = 1; b) ", count: 513),
    ]

    @Test("a `<` stays open through a bracket opened after it, whatever ends inside", arguments: levelExcessCases)
    func angleBracketsThroughLevels(source: String) {
        #expect(NestingScan.firstExcess(in: source) == Excess(shape: .angleBrackets, line: 1))
    }

    /// `<` past the limit after brackets left open inside a block, with a
    /// closer in each that its own bracket didn't open, which the parser
    /// skips; past it inside a bracket opened in a `<`, after a `>`; and
    /// past it around an interpolation that holds a `}`, which closes no
    /// block outside it.
    static let mismatchedCloserCases: [String] = [
        "{" + String(repeating: "{(}", count: 513) + "}\nlet x = " + String(repeating: "A<@X(]) ", count: 513),
        "{" + String(repeating: "{(}", count: 513) + "}\nh(" + String(repeating: "A<@X(]) ", count: 513) + ")",
        "{" + String(repeating: "{(}", count: 513) + "}\nlet x = "
            + String(repeating: "A<@convention(]) ", count: 513),
        "\n" + "let x = " + String(repeating: "A<", count: 512) + "f(1 > 2, A<b)",
        "{\nlet x = " + String(repeating: "A<", count: 300) + "f(\"\\(a })\") " + String(repeating: "A<", count: 213),
    ]

    @Test(
        "a closer counts only for its own bracket, and a `>` for a `<` at its level",
        arguments: mismatchedCloserCases,
    )
    func closersOfOtherBrackets(source: String) {
        #expect(NestingScan.firstExcess(in: source) == Excess(shape: .angleBrackets, line: 2))
    }

    /// Shapes counted in brackets whose closes take back more, in all,
    /// than a file's budget, and the line where one goes past its limit.
    static let takeBackCases: [(source: String, excess: Excess)] = [
        (
            String(repeating: "f(\n", count: 6) + "let x = "
                + String(repeating: String(repeating: "A<@X() ", count: 511) + "A<@X(')') ", count: 6),
            Excess(shape: .angleBrackets, line: 7),
        ),
        (
            "let x = " + (0..<6).map { open in
                "A<@X(#/(/#) " + String(repeating: "A<@X() ", count: 510 - open) + "A<@X(#/)/#) "
            }.joined(),
            Excess(shape: .angleBrackets, line: 1),
        ),
        (
            "let r = #/" + String(repeating: "{", count: 6) + "/#\nlet x = "
                + String(repeating: String(repeating: "A<@X() ", count: 511) + "A<@X(#/}/#) ", count: 6),
            Excess(shape: .angleBrackets, line: 2),
        ),
        (
            "let r = #/" + String(repeating: "(", count: NestingScan.takeBackBudget + 513) + "/#\nlet x = "
                + String(repeating: "A<@X(#/)/#) ", count: NestingScan.takeBackBudget + 513),
            Excess(shape: .angleBrackets, line: 2),
        ),
        (
            String(repeating: "f(\n", count: 6) + "let x = "
                + String(repeating: String(repeating: "a ? ", count: 512) + "')' ", count: 6) + "b",
            Excess(shape: .conditionalOperators, line: 7),
        ),
    ]

    @Test("what closes take back of the counted shapes is bounded in a file", arguments: takeBackCases)
    func takeBackBudget(source: String, excess: Excess) {
        #expect(NestingScan.firstExcess(in: source) == excess)
    }

    @Test("`<` through brackets up to the limit pass")
    func angleBracketsThroughLevelsWithinLimit() {
        #expect(NestingScan.firstExcess(in: "let x = " + String(repeating: "A<@X(1 > 2) ", count: 512)) == nil)
    }

    /// Comparisons in parentheses and brackets, which end with them, and
    /// brackets left open inside a block or an interpolation, which its
    /// end closes.
    static let levelHonestCases: [String] = [
        "func f() {\n" + String(repeating: "    #expect(a < b)\n", count: 600) + "}\n",
        String(repeating: "print(a < b, [c < d])\n", count: 600),
        String(repeating: "[a < b]\n", count: 600),
        String(repeating: "\"\\(a < b)\"\n", count: 600),
        "let x = A<f(" + String(repeating: "a ? b, ", count: 600) + ")>\n",
        "func f() {\n" + String(repeating: "    if a { print(\"(\") }\n", count: 600) + "}\n",
        "func f() {\n" + String(repeating: "    #expect(a < b, \"\\(x[\"[\"])\")\n", count: 600) + "}\n",
    ]

    @Test("comparisons in brackets end with them", arguments: levelHonestCases)
    func comparisonsInBrackets(source: String) {
        #expect(NestingScan.firstExcess(in: source) == nil)
    }

    /// `? :` operators in an interpolation, before a `{` it leaves open or
    /// after a `}` that opened no block in it: the interpolation's end
    /// closes the `{`, the `}` closes nothing, and the operators end with
    /// the interpolation.
    static let interpolationEndCases: [String] = [
        "let s = \"\\(" + String(repeating: "a ? ", count: 300) + "{)\" " + String(repeating: "a ? ", count: 213),
        "let s = \"\\(}" + String(repeating: "a ? ", count: 300) + ")\" " + String(repeating: "a ? ", count: 213),
    ]

    @Test(
        "an interpolation's end closes a `{` left open in it, and a `}` in it closes nothing",
        arguments: interpolationEndCases,
    )
    func interpolationEnds(source: String) {
        #expect(NestingScan.firstExcess(in: source) == nil)
    }

    // As `linear(unit:)`: a `}` that finds no level of its own, with no
    // `{` open or an interpolation inside the last, mustn't search the
    // levels open again each time.
    @Test(
        "the scan takes linear time on closers that find no level of their own",
        .timeLimit(.minutes(5)),
        arguments: ["", "let s = \"\\("],
    )
    func linearClosers(prefix: String) {
        let source = prefix + String(repeating: "(", count: 30_000) + String(repeating: "}", count: 30_000)
        let elapsed = ContinuousClock().measure { _ = NestingScan.firstExcess(in: source) }
        #expect(elapsed < .seconds(30), "60 KB of `(` then `}` after \(prefix.debugDescription) took \(elapsed)")
    }
}
