import SwiftSyntax

/// The bare-slash regex literals (`/…/`) of a source, and what follows
/// one on its line.
///
/// The parser reads `/…/` as a regex literal wherever one can start, and a
/// compiler doesn't always, so the rest of such a line can read
/// differently too. Where a comment, or a string or regex literal, starts
/// after one on its line and runs onto later lines, the reading of those
/// lines rests on the literal, and a source with one is refused.
enum RegexLines {
    /// The line of the first bare-slash regex literal among `nodes`, a
    /// tree's nodes in preorder, whose line ends inside a comment or a
    /// literal that starts after it; nil when there's none.
    static func firstFollowedAcrossLines(in nodes: [Syntax], source: String, lines: SourceLines) -> Int? {
        let regexes = nodes.compactMap { $0.as(RegexLiteralExprSyntax.self) }.filter { $0.openingPounds == nil }
        guard !regexes.isEmpty else { return nil }
        // Where each line ends, found once, so literals that share a line
        // don't each scan to its end.
        let lineEnds = source.utf8.enumerated().compactMap { offset, byte in
            byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") ? offset : nil
        }
        // In source order, each with its trivia, they cover the source, so
        // a search finds the token at a byte in O(log n): `token(at:)`
        // searches from the root, linear in a long list of statements.
        let tokens = nodes.compactMap { $0.as(TokenSyntax.self) }
        return regexes.first { isFollowedAcrossLines($0, tokens: tokens, lineEnds: lineEnds) }
            .map { lines.line(of: $0) }
    }

    /// Whether the line `regex` ends on ends inside a comment, or a string
    /// or regex literal, that starts after it on that line. A line ends at
    /// a line feed or a carriage return, as the parser and compilers end
    /// one; `lineEnds` are their offsets, in order.
    private static func isFollowedAcrossLines(
        _ regex: RegexLiteralExprSyntax,
        tokens: [TokenSyntax],
        lineEnds: [Int]
    ) -> Bool {
        let end = regex.endPositionBeforeTrailingTrivia.utf8Offset
        // A source that ends on the regex's line has no later line.
        let next = firstIndex(in: lineEnds) { $0 >= end }
        guard next < lineEnds.count else { return false }
        let lineEnd = lineEnds[next]
        let following = firstIndex(in: tokens) { $0.position.utf8Offset > lineEnd }
        guard following > 0, lineEnd < tokens[following - 1].endPosition.utf8Offset else { return false }
        let token = tokens[following - 1]
        // The line feed is the next line's first token's trivia, so a
        // literal that starts there isn't on the regex's line.
        let literal = ([Syntax(token)] + Array(token.ancestors)).first { node in
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            return (node.is(StringLiteralExprSyntax.self) || node.is(RegexLiteralExprSyntax.self))
                && start >= end && start < lineEnd
        }
        // A literal that closes on the line can be followed by a comment
        // in its last token's trivia.
        if let literal, literal.endPositionBeforeTrailingTrivia.utf8Offset > lineEnd {
            return true
        }
        return isInComment(lineEnd, startingFrom: end, around: token)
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

    /// Whether the byte at `offset`, in `token`'s trivia, is in a block
    /// comment that starts at or after `start`.
    private static func isInComment(_ offset: Int, startingFrom start: Int, around token: TokenSyntax) -> Bool {
        let textStart = token.positionAfterSkippingLeadingTrivia.utf8Offset
        let textEnd = token.endPositionBeforeTrailingTrivia.utf8Offset
        guard offset < textStart || offset >= textEnd else { return false }
        let (trivia, triviaStart) = offset < textStart
            ? (token.leadingTrivia, token.position.utf8Offset)
            : (token.trailingTrivia, textEnd)
        // The offset at which each piece starts, paired with the piece.
        let starts = trivia.pieces.reduce(into: (starts: [Int](), next: triviaStart)) { walk, piece in
            walk.starts.append(walk.next)
            walk.next += piece.sourceLength.utf8Length
        }.starts
        return zip(trivia.pieces, starts).contains { piece, pieceStart in
            guard offset >= pieceStart, offset < pieceStart + piece.sourceLength.utf8Length else { return false }
            switch piece {
            case .blockComment, .docBlockComment: return pieceStart >= start
            default: return false
            }
        }
    }
}
