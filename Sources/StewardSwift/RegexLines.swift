import SwiftSyntax

/// The bare-slash regex literals (`/…/`) of a source, and what follows
/// one on its line.
///
/// The parser reads `/…/` as a regex literal wherever one can start, and a
/// compiler doesn't always, so from such a literal to the end of its line
/// the two can read the bytes differently, each finding a comment or a
/// literal where the other doesn't. One that runs onto later lines would
/// change how those lines read. Three openers run on: a block comment
/// (`/*`), a multi-line string (`"""`, raw or not) and a multi-line
/// extended regex (a `#/` that ends its line). So a source is refused
/// where one of them is on a `/…/` literal's line, from the literal on,
/// in whichever reading. An interpolation in a multi-line string runs on
/// too, until the parenthesis that closes it, and the two readings can
/// count the literal's parentheses differently, so a `/…/` literal inside
/// one is refused as well.
enum RegexLines {
    /// A literal, and the end of its line: nil for a source that ends on
    /// its line, which has no line after it.
    private struct Span {
        var regex: RegexLiteralExprSyntax
        var start: Int
        var end: Int?
    }

    /// The line of the first bare-slash regex literal among `nodes`, a
    /// tree's nodes in preorder, that is inside a multi-line string's
    /// interpolation, or whose line, from the literal on, holds `/*`,
    /// `"""` or a `#/` that ends it; nil when there's none. A line ends at
    /// a line feed or a carriage return, as the parser and compilers end
    /// one.
    static func firstFollowedAcrossLines(in nodes: [Syntax], source: String, lines: SourceLines) -> Int? {
        let regexes = nodes.compactMap { $0.as(RegexLiteralExprSyntax.self) }.filter { $0.openingPounds == nil }
        guard !regexes.isEmpty else { return nil }
        let bytes = Array(source.utf8)
        let lineEnds = bytes.indices.filter { bytes[$0] == UInt8(ascii: "\n") || bytes[$0] == UInt8(ascii: "\r") }
        let spans = regexes.map { regex in
            let start = regex.positionAfterSkippingLeadingTrivia.utf8Offset
            let next = firstIndex(in: lineEnds) { $0 >= start }
            return Span(regex: regex, start: start, end: next < lineEnds.count ? lineEnds[next] : nil)
        }
        // In source order, a line's literals come together, and the first
        // one's span holds the others': only it is scanned, so each line is
        // scanned once.
        let firsts = spans.indices.filter { $0 == 0 || spans[$0 - 1].end != spans[$0].end }.map { spans[$0] }
        let refused = regexes.filter(isInMultilineInterpolation) + firsts.filter { span in
            span.end.map { opensAcrossLines(bytes[span.start..<$0]) } ?? false
        }
        .map(\.regex)
        return refused.map { lines.line(of: $0) }.min()
    }

    /// Whether `regex` is inside an interpolation of a multi-line string,
    /// at any depth: one walk of its ancestors, which the tree's depth
    /// limit bounds. An interpolation's string is its segment list's
    /// parent.
    private static func isInMultilineInterpolation(_ regex: RegexLiteralExprSyntax) -> Bool {
        regex.ancestors.contains { node in
            node.is(ExpressionSegmentSyntax.self)
                && node.parent?.parent?.as(StringLiteralExprSyntax.self)?.openingQuote.tokenKind
                    == .multilineStringQuote
        }
    }

    /// Whether `line`, a line from a literal on, holds `/*` or `"""`, or
    /// ends in `#/` before any spaces and tabs.
    private static func opensAcrossLines(_ line: ArraySlice<UInt8>) -> Bool {
        let isOpener = line.indices.contains { index in
            line[index...].starts(with: "/*".utf8) || line[index...].starts(with: "\"\"\"".utf8)
        }
        let trimmed = line.reversed().drop { $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\t") }
        return isOpener || trimmed.starts(with: "/#".utf8)
    }

    /// The index of the first element of `sorted` that `isAtOrPast`
    /// holds for, or its count, when it holds for none, then for every
    /// element after the first that it holds for: a binary search.
    private static func firstIndex<Element>(in sorted: [Element], where isAtOrPast: (Element) -> Bool) -> Int {
        var low = 0
        var high = sorted.count
        while low < high {
            let middle = low + (high - low) / 2
            if isAtOrPast(sorted[middle]) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }
}
