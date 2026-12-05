import Foundation
@testable import StewardSwift
import StewardTesting
import Synchronization
import Testing

extension SwiftSourceRuleTests {
    @Test("a comment after a /…/ literal that runs onto later lines is a failure whatever the skip kind")
    func regexFollowedAcrossLines() async throws {
        let source = "let r = /a/ /* open\nclass Later {}\n*/\n"
        let context = try Self.created(["Sources/Never.swift": source, "Sources/Z.swift": Self.good])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: .message, Self.everyFunction)
        let refusal = SwiftFile.Refusal.regexFollowedAcrossLines(line: 1)
        #expect(try await rule.evaluate(context) == [
            .failure("Rule “Functions” couldn't read `Sources/Never.swift`. \(refusal)",
                     at: Location(path: "Sources/Never.swift")),
            .message("a", at: Location(path: "Sources/Z.swift", line: 1)),
        ])
    }

    @Test(
        "a version block a compiler could end elsewhere, through a /…/ the parser doesn't read, isn't read past",
        arguments: [Finding.Kind.warning, .failure]
    )
    func regexOpenerInVersionBlock(kind: Finding.Kind) async throws {
        let source = "#if compiler(>=6.0)\nfunc f() -> Regex<Substring> {\n  return/\"\"\"/\n}\n#endif\n"
            + "public class Loose {}\n#if compiler(>=6.0)\nfunc h() -> Any { /\"\"\"/ }\n#endif\n"
        let context = try Self.created(["Sources/Never.swift": source])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: kind, Self.everyFunction)
        let refusal = SwiftFile.Refusal.regexFollowedAcrossLines(line: 3)
        #expect(try await rule.evaluate(context) == [
            .failure("Rule “Functions” couldn't read `Sources/Never.swift`. \(refusal)",
                     at: Location(path: "Sources/Never.swift")),
        ])
    }

    @Test("a /…/ the parser leaves unplaced in a version block is refused, not read past, whatever the skip kind")
    func unplacedRegexInVersionBlock() async throws {
        let source = "#if compiler(>=99)\nfunc f(/a\"/) /* \"\n#endif\npublic class Loose {}\n"
            + "#if compiler(>=99)\n// */\n#endif\n"
        let context = try Self.created(["Sources/Never.swift": source])
        let rule = Rule.swiftSource("Functions", reportingSkipsAs: .warning, Self.everyFunction)
        let refusal = SwiftFile.Refusal.regexFollowedAcrossLines(line: 2)
        #expect(try await rule.evaluate(context) == [
            .failure("Rule “Functions” couldn't read `Sources/Never.swift`. \(refusal)",
                     at: Location(path: "Sources/Never.swift")),
        ])
    }
}
