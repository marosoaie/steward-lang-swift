@testable import StewardSwift
import Testing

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
    /// skips; and past it inside a bracket opened in a `<`, after a `>`.
    static let mismatchedCloserCases: [String] = [
        "{" + String(repeating: "{(}", count: 513) + "}\nlet x = " + String(repeating: "A<@X(]) ", count: 513),
        "{" + String(repeating: "{(}", count: 513) + "}\nh(" + String(repeating: "A<@X(]) ", count: 513) + ")",
        "{" + String(repeating: "{(}", count: 513) + "}\nlet x = "
            + String(repeating: "A<@convention(]) ", count: 513),
        "\n" + "let x = " + String(repeating: "A<", count: 512) + "f(1 > 2, A<b)",
        // Past the parser's limit of levels, a close takes back no `<`.
        "let r = #/" + String(repeating: "(", count: 1_000) + "/#\nlet x = "
            + String(repeating: "A<@X(#/)/#) ", count: 1_000),
    ]

    @Test("a closer counts only for its own bracket, and a `>` for a `<` at its level",
          arguments: mismatchedCloserCases)
    func closersOfOtherBrackets(source: String) {
        #expect(NestingScan.firstExcess(in: source) == Excess(shape: .angleBrackets, line: 2))
    }

    @Test("`<` through brackets up to the limit pass")
    func angleBracketsThroughLevelsWithinLimit() {
        #expect(NestingScan.firstExcess(in: "let x = " + String(repeating: "A<@X(1 > 2) ", count: 512)) == nil)
    }

    /// Comparisons in parentheses and brackets, which end with them.
    static let levelHonestCases: [String] = [
        "func f() {\n" + String(repeating: "    #expect(a < b)\n", count: 600) + "}\n",
        String(repeating: "print(a < b, [c < d])\n", count: 600),
        String(repeating: "[a < b]\n", count: 600),
        String(repeating: "\"\\(a < b)\"\n", count: 600),
        "let x = A<f(" + String(repeating: "a ? b, ", count: 600) + ")>\n",
    ]

    @Test("comparisons in brackets end with them", arguments: levelHonestCases)
    func comparisonsInBrackets(source: String) {
        #expect(NestingScan.firstExcess(in: source) == nil)
    }
}
