import SwiftSyntax

/// Raw identifiers in a string's interpolation that a compiler reads as
/// code: it finds an interpolation's end by a scan that counts
/// parentheses and reads quotes, and knows no raw identifier.
enum InterpolatedRawIdentifiers {
    /// The characters such a scan reads in a raw identifier as code: a
    /// parenthesis, which it counts, and a quote or a backslash, which
    /// open or escape a string for it.
    static let codeCharacters: Set<Character> = ["(", ")", "\"", "'", "\\"]

    /// The line of the first raw identifier among `nodes`, a tree's, that
    /// is inside a string's interpolation and holds one of
    /// `codeCharacters`; nil when none does.
    static func firstReadAsCode(in nodes: [Syntax], lines: SourceLines) -> Int? {
        nodes.lazy.compactMap { $0.as(TokenSyntax.self) }
            .first { token in
                token.text.hasPrefix("`") && token.text.contains(where: codeCharacters.contains)
                    && sequence(first: Syntax(token), next: \.parent).contains { $0.is(ExpressionSegmentSyntax.self) }
            }
            .map { lines.line(atUTF8Offset: $0.positionAfterSkippingLeadingTrivia.utf8Offset) }
    }
}
