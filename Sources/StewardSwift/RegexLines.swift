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
        let bytes = Array(source.utf8)
        // In source order, each with its trivia, they cover the source, so
        // a search finds the token at a byte in O(log n): `token(at:)`
        // searches from the root, linear in a long list of statements.
        let tokens = nodes.compactMap { $0.as(TokenSyntax.self) }
        return regexes.first { isFollowedAcrossLines($0, tokens: tokens, bytes: bytes) }.map { lines.line(of: $0) }
    }

    /// Whether the line `regex` ends on ends inside a comment, or a string
    /// or regex literal, that starts after it. A line ends at a line feed
    /// or a carriage return, as the parser and compilers end one.
    private static func isFollowedAcrossLines(
        _ regex: RegexLiteralExprSyntax,
        tokens: [TokenSyntax],
        bytes: [UInt8]
    ) -> Bool {
        let end = regex.endPositionBeforeTrailingTrivia.utf8Offset
        // A source that ends on the regex's line has no later line.
        guard end < bytes.count,
              let lineEnd = bytes[end...].firstIndex(where: { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }),
              let token = token(at: lineEnd, in: tokens)
        else { return false }
        let literal = ([Syntax(token)] + Array(token.ancestors)).first { node in
            (node.is(StringLiteralExprSyntax.self) || node.is(RegexLiteralExprSyntax.self))
                && node.positionAfterSkippingLeadingTrivia.utf8Offset >= end
        }
        // A literal that closes on the line can be followed by a comment
        // in its last token's trivia.
        if let literal, literal.endPositionBeforeTrailingTrivia.utf8Offset > lineEnd {
            return true
        }
        return isInComment(lineEnd, startingFrom: end, around: token)
    }

    /// The token among `tokens`, in source order, whose text or trivia
    /// holds the byte at `offset`.
    private static func token(at offset: Int, in tokens: [TokenSyntax]) -> TokenSyntax? {
        // A binary search for the last token that starts at or before
        // `offset`.
        var low = 0
        var high = tokens.count
        while low < high {
            let middle = low + (high - low) / 2
            if tokens[middle].position.utf8Offset <= offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        guard low > 0, offset < tokens[low - 1].endPosition.utf8Offset else { return nil }
        return tokens[low - 1]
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
