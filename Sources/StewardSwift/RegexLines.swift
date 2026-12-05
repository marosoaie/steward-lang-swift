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
///
/// Braces and directives run on too. A compiler that doesn't take the
/// literal for one reads its bytes as code, so one whose braces, read
/// so, don't nest closes or opens a block the parser doesn't, and the
/// lines after it are read in another. A compiler skipping an inactive
/// block reads its lines only for directives, where a string left open
/// isn't an error, so the two readings can disagree on whether a
/// directive stands anywhere on the literal's line, from the literal on:
/// a literal with `#if`, `#elseif`, `#else` or `#endif` there is
/// refused, whatever it holds. One
/// that, read so, opens a string, a raw identifier, an extended regex or
/// a comment that doesn't close in it takes what follows on its line,
/// up to what closes that, where the parser takes it for code. So a
/// source is refused there too, unless nothing after it on its line can
/// close what it opens, which such a compiler can't then build.
///
/// A compiler finds a string interpolation's end by a scan that knows no
/// regex literal, so an extended literal (`#/…/#`) inside one is read
/// differently too: it is refused inside a multi-line string's
/// interpolation, and where an opener or a directive follows it on its
/// line. Elsewhere both read it alike.
enum RegexLines {
    /// A literal, where its text ends, and the end of its line: nil for a
    /// source that ends on its line, which has no line after it.
    private struct Span {
        /// The literal's opening slash, or its `#`.
        var regex: Syntax
        /// Whether the literal is a bare-slash one, whose bytes a compiler
        /// can read as code.
        var isBare: Bool
        /// Whether it's in a string's interpolation, whose end a compiler
        /// finds by its parentheses.
        var isInInterpolation: Bool
        var start: Int
        var textEnd: Int
        var end: Int?
    }

    /// A literal's first token and its last, and whether it's a bare-slash
    /// one.
    private struct Literal {
        var opening: TokenSyntax
        var closing: TokenSyntax
        var isBare: Bool
        var isInInterpolation: Bool
    }

    /// How code reads a literal's bytes: to their end, with its braces
    /// nested; with a brace that closes what it didn't open, or one left
    /// open; or into a string, raw identifier, extended regex or comment
    /// that doesn't close in them.
    private enum CodeReading {
        case nested
        case unnested
        /// What, after the literal on its line, would let what's open
        /// close and code go on: nil when anything would.
        case open(closer: [UInt8]?)
    }

    /// Where reading code goes on from a byte: to the next one to read, or
    /// to an end, the bytes' reading.
    private enum Step {
        case next(Int)
        case end(CodeReading)
    }

    /// The line of the first bare-slash regex literal among `nodes`, a
    /// tree's nodes in preorder, that is inside a multi-line string's
    /// interpolation, whose line, from the literal on, holds `/*`, `"""`, a
    /// `#/` that ends it or a directive, or whose bytes, read as code, move
    /// code; nil
    /// when there's none. A line ends at a line feed or a carriage return,
    /// as the parser and compilers end one.
    static func firstFollowedAcrossLines(in nodes: [Syntax], source: String, lines: SourceLines) -> Int? {
        let regexes = literals(in: nodes.compactMap { $0.as(TokenSyntax.self) })
        guard !regexes.isEmpty else { return nil }
        let bytes = Array(source.utf8)
        let lineEnds = bytes.indices.filter { bytes[$0] == UInt8(ascii: "\n") || bytes[$0] == UInt8(ascii: "\r") }
        let closers = Dictionary(
            uniqueKeysWithValues: [[UInt8(ascii: "\"")], [UInt8(ascii: "`")], Array("/#".utf8)].map { closer in
                (closer, bytes.indices.filter { bytes[$0...].starts(with: closer) })
            }
        )
        let directives = bytes.indices.filter {
            bytes[$0] == UInt8(ascii: "#") && isDirective(bytes[($0 + 1)...])
        }
        let spans = regexes.map { literal in
            let start = literal.opening.positionAfterSkippingLeadingTrivia.utf8Offset
            let next = firstIndex(in: lineEnds) { $0 >= start }
            return Span(
                regex: Syntax(literal.opening),
                isBare: literal.isBare,
                isInInterpolation: literal.isInInterpolation,
                start: start,
                textEnd: literal.closing.endPositionBeforeTrailingTrivia.utf8Offset,
                end: next < lineEnds.count ? lineEnds[next] : nil
            )
        }
        // In source order, a line's literals come together, and the first
        // one's span holds the others': only it is scanned, so each line is
        // scanned once.
        let firsts = spans.indices.filter { $0 == 0 || spans[$0 - 1].end != spans[$0].end }.map { spans[$0] }
        let refused = spans.map(\.regex).filter(isInMultilineInterpolation) + firsts.filter { span in
            span.end.map { opensAcrossLines(bytes[span.start..<$0]) } ?? false
        }
        .map(\.regex)
            + spans.filter { span in
                (span.isBare && movesCode(span, in: bytes, closers: closers))
                    || isFollowed(span, by: directives, in: bytes)
            }
            .map(\.regex)
        return refused.map { lines.line(of: $0) }.min()
    }

    /// The line of the first operator in `blocks`, code a reading leaves
    /// out, that holds a `/` with `/*`, `"""`, a `#/` that ends the line or a
    /// directive after it on its line; nil when there's none. `tokens` are
    /// the tree's, in source order. A compiler can read a `/…/` literal from
    /// such a `/` where the parser reads an operator, and then end the block
    /// in another place than the parser does. A `/` in a comment or a
    /// string starts no literal, so it isn't one. Each line is scanned once.
    static func firstOpenerAfterSlash(
        in blocks: [VersionClauses.Block],
        tokens: [TokenSyntax],
        source: String,
        lines: SourceLines
    ) -> Int? {
        guard !blocks.isEmpty else { return nil }
        let bytes = Array(source.utf8)
        let ranges = blocks.map { $0.start.utf8Offset..<$0.end.utf8Offset }
        var scannedTo = 0
        // Imperative: each line is scanned once, from its first such `/`.
        for token in tokens where isOperator(token) {
            let start = token.positionAfterSkippingLeadingTrivia.utf8Offset
            let block = firstIndex(in: ranges) { $0.lowerBound > start } - 1
            guard block >= 0, ranges[block].contains(start),
                  let slash = token.text.utf8.firstIndex(of: UInt8(ascii: "/"))
                    .map({ start + token.text.utf8.distance(from: token.text.utf8.startIndex, to: $0) }),
                  slash >= scannedTo, slash < bytes.count,
                  // A bare literal can't start with a space or a tab.
                  slash + 1 >= bytes.count
                    || (bytes[slash + 1] != UInt8(ascii: " ") && bytes[slash + 1] != UInt8(ascii: "\t"))
            else { continue }
            let lineEnd = bytes[slash...].firstIndex { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }
                ?? bytes.count
            scannedTo = lineEnd
            let rest = bytes[slash..<lineEnd]
            let holdsDirective = rest.indices.contains { index in
                rest[index] == UInt8(ascii: "#") && isDirective(bytes[(index + 1)...])
            }
            if opensAcrossLines(rest) || holdsDirective { return lines.line(atUTF8Offset: slash) }
        }
        return nil
    }

    /// Whether `token` is an operator, or text the parser couldn't read.
    private static func isOperator(_ token: TokenSyntax) -> Bool {
        switch token.tokenKind {
        case .binaryOperator, .prefixOperator, .postfixOperator, .unknown: true
        default: false
        }
    }

    /// The bare-slash literals among `tokens`, a tree's tokens in source
    /// order, and the extended ones inside a string's interpolation, by
    /// their first token and their last, and whether each is bare: a `/`
    /// the lexer read as a regex's opening, with a pattern after it,
    /// through the `/` that closes it, and for an extended one the `#`s
    /// around them. Tokens tell them, so a literal the parser left as text
    /// it couldn't place counts as one it placed.
    private static func literals(in tokens: [TokenSyntax]) -> [Literal] {
        tokens.indices.compactMap { index in
            guard tokens[index].tokenKind == .regexSlash, index + 1 < tokens.count,
                  case .regexLiteralPattern = tokens[index + 1].tokenKind
            else { return nil }
            let closingSlash = index + 2 < tokens.count && tokens[index + 2].tokenKind == .regexSlash
                ? index + 2 : index + 1
            let isInInterpolation = Syntax(tokens[index]).ancestors.contains { $0.is(ExpressionSegmentSyntax.self) }
            // An extended literal's opening `#` stands right against its
            // slash; a closing one before a bare literal doesn't.
            guard index > 0, case .regexPoundDelimiter = tokens[index - 1].tokenKind,
                  tokens[index - 1].endPositionBeforeTrailingTrivia == tokens[index].positionAfterSkippingLeadingTrivia
            else {
                return Literal(
                    opening: tokens[index], closing: tokens[closingSlash], isBare: true,
                    isInInterpolation: isInInterpolation
                )
            }
            guard isInInterpolation else { return nil }
            let hasClosingPound = closingSlash + 1 < tokens.count
                && { if case .regexPoundDelimiter = tokens[closingSlash + 1].tokenKind { true } else { false } }()
            return Literal(
                opening: tokens[index - 1],
                closing: tokens[hasClosingPound ? closingSlash + 1 : closingSlash],
                isBare: false,
                isInInterpolation: true
            )
        }
    }

    /// Whether `regex` is inside an interpolation of a multi-line string,
    /// at any depth: one walk of its ancestors, which the tree's depth
    /// limit bounds. An interpolation's string is its segment list's
    /// parent.
    private static func isInMultilineInterpolation(_ regex: Syntax) -> Bool {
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

    /// Whether one of `positions`, in order, is on `span`'s line, from its
    /// literal's start on.
    private static func isFollowed(_ span: Span, by positions: [Int], in bytes: [UInt8]) -> Bool {
        let next = firstIndex(in: positions) { $0 >= span.start }
        return next < positions.count && positions[next] < span.end ?? bytes.count
    }

    /// Whether a compiler that doesn't take `span`'s literal for one reads
    /// code other than the parser does: in the literal, when its braces,
    /// read as code, don't nest; or after it on its
    /// line, when its bytes, read so, end in a string, raw identifier,
    /// extended regex or comment that what follows could close. Without
    /// such a closer, a string, identifier or regex left open fails that
    /// compiler's build. One that runs past its line's end does too.
    /// `closers` are where each closer is, in order.
    private static func movesCode(_ span: Span, in bytes: [UInt8], closers: [[UInt8]: [Int]]) -> Bool {
        let lineEnd = span.end ?? bytes.count
        // A literal the parser left unplaced can run past its line, which
        // is what this guards against.
        guard span.textEnd <= lineEnd else { return true }
        switch codeReading(of: bytes[span.start..<span.textEnd], countsParentheses: span.isInInterpolation) {
        case .nested:
            return false
        case .unnested:
            return true
        case .open(let closer?):
            let positions = closers[closer] ?? []
            let next = firstIndex(in: positions) { $0 >= span.textEnd }
            return next < positions.count && positions[next] < lineEnd
        case .open(nil):
            return bytes[span.textEnd..<lineEnd].contains { $0 != UInt8(ascii: " ") && $0 != UInt8(ascii: "\t") }
        }
    }

    /// How `text`, a literal's bytes from slash to slash, reads as code: a
    /// `"`, with `#`s before it or not, opens a string, a `` ` `` a raw
    /// identifier, `//` and `/*` a comment, and `#/` an extended regex. An
    /// interpolation in a string, whose code could hold anything, reads as
    /// braces that don't nest when a brace follows it, and as open to
    /// anything when none does; anything left open after a brace that is
    /// reads as braces that don't nest. With `countsParentheses`, for a
    /// literal in an interpolation, whose end a compiler finds by its
    /// parentheses, parentheses that don't nest read as braces that don't.
    /// Each byte is read once.
    private static func codeReading(of text: ArraySlice<UInt8>, countsParentheses: Bool) -> CodeReading {
        // The braces open, and the parentheses.
        var depths = [0, 0]
        var index = text.startIndex
        // Imperative: a lexer's states, a byte at a time.
        while index < text.endIndex {
            let byte = text[index]
            let pair = byte == UInt8(ascii: "{") || byte == UInt8(ascii: "}") ? 0
                : countsParentheses && (byte == UInt8(ascii: "(") || byte == UInt8(ascii: ")")) ? 1 : nil
            if let pair {
                depths[pair] += byte == UInt8(ascii: "{") || byte == UInt8(ascii: "(") ? 1 : -1
                guard depths[pair] >= 0 else { return .unnested }
                index += 1
                continue
            }
            switch afterCode(in: text, at: index) {
            case .next(let next):
                index = next
            case .end(let reading):
                // Braces left open before what opens can't be told closed.
                if case .open = reading, depths != [0, 0] { return .unnested }
                return reading
            }
        }
        return depths == [0, 0] ? .nested : .unnested
    }

    /// Where code read from `index` in `text` goes on: past the string or
    /// raw identifier that starts there, past a run of `#`s, or past the
    /// byte; or how the reading ends, at what starts there and doesn't
    /// close in `text`.
    private static func afterCode(in text: ArraySlice<UInt8>, at index: Int) -> Step {
        let rest = text[index...]
        switch text[index] {
        case UInt8(ascii: "`"):
            return rest.dropFirst().firstIndex(of: UInt8(ascii: "`")).map { .next($0 + 1) }
                ?? .end(.open(closer: [UInt8(ascii: "`")]))
        case UInt8(ascii: "/"):
            let next = rest.dropFirst().first
            return next == UInt8(ascii: "/") || next == UInt8(ascii: "*") ? .end(.open(closer: nil)) : .next(index + 1)
        case UInt8(ascii: "\""), UInt8(ascii: "#"):
            let pounds = rest.prefix { $0 == UInt8(ascii: "#") }.count
            let after = rest.dropFirst(pounds)
            switch after.first {
            case UInt8(ascii: "/"):
                return .end(.open(closer: Array("/#".utf8)))
            case UInt8(ascii: "\""):
                return stringEnd(in: text, from: index + pounds + 1, pounds: pounds)
            default:
                return .next(index + pounds)
            }
        default:
            return .next(index + 1)
        }
    }

    /// Whether `text` starts with the name of a directive, after a `#`,
    /// which a compiler skipping a block reads wherever it stands.
    static func isDirective(_ text: ArraySlice<UInt8>) -> Bool {
        ["if", "elseif", "else", "endif"].contains { name in
            text.starts(with: name.utf8) && text.dropFirst(name.utf8.count).first.map { byte in
                !(byte == UInt8(ascii: "_") || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte | 0x20)
                    || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte))
            } ?? true
        }
    }

    /// Where a string in `text` whose opening quote had `pounds` `#`s
    /// before it ends, read from `start`: past its closing quote and `#`s;
    /// or open, when it doesn't close in `text`; or, when an interpolation
    /// starts first, unnested if a brace follows it and open to anything
    /// if none does.
    private static func stringEnd(in text: ArraySlice<UInt8>, from start: Int, pounds: Int) -> Step {
        let escape = [UInt8(ascii: "\\")] + Array(repeating: UInt8(ascii: "#"), count: pounds)
        let close = [UInt8(ascii: "\"")] + Array(repeating: UInt8(ascii: "#"), count: pounds)
        var index = start
        // Imperative: a lexer's states, a byte at a time.
        while index < text.endIndex {
            if text[index...].starts(with: escape) {
                let escaped = index + escape.count
                // An interpolation's code could hold anything, which the
                // reading can't follow: braces after it can't be told
                // nested, and without them it's open to anything.
                guard escaped < text.endIndex, text[escaped] != UInt8(ascii: "(") else {
                    let holdsBrace = text[escaped...].contains { $0 == UInt8(ascii: "{") || $0 == UInt8(ascii: "}") }
                    return .end(holdsBrace ? .unnested : .open(closer: nil))
                }
                index = escaped + 1
            } else if text[index...].starts(with: close) {
                return .next(index + close.count)
            } else {
                index += 1
            }
        }
        return .end(.open(closer: [UInt8(ascii: "\"")]))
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
