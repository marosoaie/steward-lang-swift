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

    @Test("`<` through brackets up to the limit pass")
    func angleBracketsThroughLevelsWithinLimit() {
        #expect(NestingScan.firstExcess(in: "let x = " + String(repeating: "A<@X(1 > 2) ", count: 512)) == nil)
    }

    /// Comparisons in parentheses and brackets, which end with them.
    static let levelHonestCases: [String] = [
        "func f() {\n" + String(repeating: "    #expect(a < b)\n", count: 600) + "}\n",
        String(repeating: "print(a < b, [c < d])\n", count: 600),
    ]

    @Test("comparisons in brackets end with them", arguments: levelHonestCases)
    func comparisonsInBrackets(source: String) {
        #expect(NestingScan.firstExcess(in: source) == nil)
    }
}
