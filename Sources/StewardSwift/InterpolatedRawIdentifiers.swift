import SwiftSyntax

/// Raw identifiers in a string's interpolation that a compiler reads as
/// code: it finds an interpolation's end by a scan that counts
/// parentheses, reads quotes and comments, and knows no raw identifier.
enum InterpolatedRawIdentifiers {
    /// The line of the first raw identifier among `nodes`, a tree's in
    /// order, that is inside a string's interpolation and whose text that
    /// scan doesn't leave as it found it; nil when there's none.
    static func firstReadAsCode(in nodes: [Syntax], lines: SourceLines) -> Int? {
        var interpolationEnd = 0
        // Imperative: the nodes in order, with where the interpolation the
        // next one could be in ends; interpolations nest in order.
        for node in nodes {
            if let segment = node.as(ExpressionSegmentSyntax.self) {
                interpolationEnd = Swift.max(interpolationEnd, segment.endPosition.utf8Offset)
            } else if let token = node.as(TokenSyntax.self), token.position.utf8Offset < interpolationEnd,
                      token.text.hasPrefix("`"), !isLeftAsFound(token.text) {
                return lines.line(atUTF8Offset: token.positionAfterSkippingLeadingTrivia.utf8Offset)
            }
        }
        return nil
    }

    /// Whether the scan leaves `name`'s text, between its backticks, as it
    /// found it: every parenthesis it opens closed and none closed that it
    /// didn't open, every `"` or `'` closed by its like, no escape, and
    /// nothing begun outside a quote that this check doesn't follow.
    static func isLeftAsFound(_ name: String) -> Bool {
        let text = Array(name.utf8.dropFirst().dropLast())
        guard !text.contains(UInt8(ascii: "\\")) else { return false }
        var depth = 0
        var quote: UInt8?
        // Imperative: a byte at a time, as the scan reads them.
        for (index, byte) in text.enumerated() {
            if let open = quote {
                if byte == open { quote = nil }
                continue
            }
            if startsUnfollowed(text, at: index) { return false }
            switch byte {
            case UInt8(ascii: "("):
                depth += 1
            case UInt8(ascii: ")"):
                depth -= 1
                if depth < 0 { return false }
            case UInt8(ascii: "\""), UInt8(ascii: "'"):
                quote = byte
            default:
                break
            }
        }
        return depth == 0 && quote == nil
    }

    /// Whether the byte at `index` in `text`, outside a quote, starts what
    /// the scan reads and this check doesn't follow: a comment, or a raw
    /// string's or a multi-line string's opening.
    private static func startsUnfollowed(_ text: [UInt8], at index: Int) -> Bool {
        let rest = text[index...]
        let opensRawString = rest.first == UInt8(ascii: "\"") && index > 0 && text[index - 1] == UInt8(ascii: "#")
        return opensRawString || ["//", "/*", "\"\"\""].contains { rest.starts(with: $0.utf8) }
    }
}
