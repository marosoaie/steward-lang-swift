/// How the lexer reads a character that isn't ASCII, for the scan: as an
/// operator's, which goes on an expression; as a name's; or as trivia,
/// which separates tokens and is none.
///
/// The ranges are those swift-syntax's lexer reads: an operator starts
/// with one of `operatorStarts`, a name with one of `nameCharacters`, a
/// combining mark goes on the lexeme it's glued to, a curly quote opens a
/// lexeme of its own, and anything else, a no-break space and bytes that
/// aren't UTF-8 among them, is trivia.
enum NonASCIICharacter {
    /// What the lexer reads a character as.
    enum Kind {
        /// An operator's, or a lexeme that ends no statement, as a closing
        /// curly quote is.
        case operatorCharacter
        case name
        /// A combining mark, part of the lexeme before it, or a name's
        /// where there's none.
        case mark
        case trivia
    }

    /// The character at `index` in `bytes`, which isn't ASCII, and how many
    /// bytes it takes: one for a byte that doesn't start valid UTF-8.
    static func read(in bytes: [UInt8], at index: Int) -> (kind: Kind, length: Int) {
        var parser = Unicode.UTF8.ForwardParser()
        var iterator = bytes[index...].makeIterator()
        switch parser.parseScalar(from: &iterator) {
        case .valid(let encoded):
            return (kind(of: Unicode.UTF8.decode(encoded).value), encoded.count)
        case .error(let length):
            return (.trivia, Swift.max(1, length))
        case .emptyInput:
            return (.trivia, 1)
        }
    }

    /// How the lexer reads `value`, a scalar's that isn't ASCII.
    static func kind(of value: UInt32) -> Kind {
        // A byte order mark is trivia wherever a token could start; after
        // a name's character it goes on the name, which the scan reads
        // where a name goes on.
        if value == 0xFEFF { return .trivia }
        if contains(combiningMarks, value) { return .mark }
        if contains(operatorStarts, value) || value == 0x201D { return .operatorCharacter }
        if contains(nameCharacters, value) || value == 0x201C { return .name }
        return .trivia
    }

    /// Whether one of `ranges`, sorted and apart, holds `value`: a binary
    /// search.
    private static func contains(_ ranges: [ClosedRange<UInt32>], _ value: UInt32) -> Bool {
        var low = 0
        var high = ranges.count
        // Imperative: a binary search.
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].upperBound < value {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low < ranges.count && ranges[low].contains(value)
    }

    /// The characters an operator can start with, past ASCII: math,
    /// symbols, arrows, dingbats and box drawing, as the Swift grammar
    /// lists them.
    static let operatorStarts: [ClosedRange<UInt32>] = [
        0x00A1...0x00A7, 0x00A9...0x00A9, 0x00AB...0x00AC, 0x00AE...0x00AE, 0x00B0...0x00B1, 0x00B6...0x00B6,
        0x00BB...0x00BB, 0x00BF...0x00BF, 0x00D7...0x00D7, 0x00F7...0x00F7, 0x2016...0x2017, 0x2020...0x2027,
        0x2030...0x203E, 0x2041...0x2053, 0x2055...0x205E, 0x2190...0x23FF, 0x2500...0x2775, 0x2794...0x2BFF,
        0x2E00...0x2E7F, 0x3001...0x3003, 0x3008...0x3020, 0x3030...0x3030,
    ]

    /// The combining marks and variation selectors, which go on an
    /// operator or a name.
    static let combiningMarks: [ClosedRange<UInt32>] = [
        0x0300...0x036F, 0x1DC0...0x1DFF, 0x20D0...0x20FF, 0xFE00...0xFE0F, 0xFE20...0xFE2F, 0xE0100...0xE01EF,
    ]

    /// The characters a name can hold, past ASCII, as the lexer reads one:
    /// one that can't start a name, such as a combining mark, still makes
    /// a name's lexeme where nothing before it does.
    static let nameCharacters: [ClosedRange<UInt32>] = [
        0x00A8...0x00A8, 0x00AA...0x00AA, 0x00AD...0x00AD, 0x00AF...0x00AF, 0x00B2...0x00B5, 0x00B7...0x00BA,
        0x00BC...0x00BE, 0x00C0...0x00D6, 0x00D8...0x00F6, 0x00F8...0x167F, 0x1681...0x180D, 0x180F...0x1FFF,
        0x200B...0x200D, 0x202A...0x202E, 0x203F...0x2040, 0x2054...0x2054, 0x2060...0x218F, 0x2460...0x24FF,
        0x2776...0x2793, 0x2C00...0x2DFF, 0x2E80...0x2FFF, 0x3004...0x3007, 0x3021...0x302F, 0x3031...0x303F,
        0x3040...0xD7FF, 0xF900...0xFD3D, 0xFD40...0xFDCF, 0xFDF0...0xFE44, 0xFE47...0xFFF8,
        0x10000...0x1FFFD, 0x20000...0x2FFFD, 0x30000...0x3FFFD, 0x40000...0x4FFFD, 0x50000...0x5FFFD,
        0x60000...0x6FFFD, 0x70000...0x7FFFD, 0x80000...0x8FFFD, 0x90000...0x9FFFD, 0xA0000...0xAFFFD,
        0xB0000...0xBFFFD, 0xC0000...0xCFFFD, 0xD0000...0xDFFFD, 0xE0000...0xEFFFD,
    ]
}

/// The scan's reading of characters that aren't ASCII.
extension NestingScanner {
    /// The character that isn't ASCII and ends at `end`, decoded from its
    /// first byte, at most three back: where it starts, and how the lexer
    /// reads it. Nil when the bytes there end none.
    func nonASCIICharacter(endingAt end: Int) -> (start: Int, kind: NonASCIICharacter.Kind)? {
        guard end > 0, bytes[end - 1] >= 0x80 else { return nil }
        var start = end - 1
        // Imperative: back over continuation bytes, at most three.
        while start > 0, end - start < 4, (0x80...0xBF).contains(bytes[start]) {
            start -= 1
        }
        let character = NonASCIICharacter.read(in: bytes, at: start)
        return start + character.length == end ? (start, character.kind) : nil
    }

    /// Whether a word at the cursor is glued to a name before it that the
    /// character just before the cursor, which isn't ASCII, ends: a name's
    /// character, but an opening curly quote, which opens a lexeme of its
    /// own; or combining marks on one, or on anything but an operator's
    /// character, where they start a name. Marks on an operator's go on it.
    var followsNameCharacter: Bool {
        var end = index
        var hasMarks = false
        var hasMarkAfterByteOrderMark = false
        // Imperative: back over the combining marks, and the byte order
        // marks, which go on a name as marks do, a character at a time.
        while let character = nonASCIICharacter(endingAt: end),
              character.kind == .mark || isByteOrderMark(at: character.start) {
            hasMarkAfterByteOrderMark = hasMarkAfterByteOrderMark || hasMarks && character.kind != .mark
            hasMarks = hasMarks || character.kind == .mark
            end = character.start
        }
        // A byte order mark ends any lexeme but a name, and a mark after it
        // starts one.
        if hasMarkAfterByteOrderMark { return true }
        guard end > 0 else { return hasMarks }
        guard bytes[end - 1] >= 0x80 else {
            let base = bytes[end - 1]
            let endsComment = base == UInt8(ascii: "/") && end > 1 && bytes[end - 2] == UInt8(ascii: "*")
            return end < index && (base.startsWord || base.isDigit) && end != fractionEnd
                || hasMarks && (!NestingScan.operatorBytes.contains(base) || endsComment)
        }
        // Bytes that aren't UTF-8 are trivia.
        guard let base = nonASCIICharacter(endingAt: end) else { return hasMarks }
        switch base.kind {
        case .name:
            return !bytes[base.start...].starts(with: [0xE2, 0x80, 0x9C])
                && !(isIdeographicOperatorPart(at: base.start) && continuesOperator(endingAt: end))
        case .trivia:
            return hasMarks
        case .operatorCharacter, .mark:
            return false
        }
    }

    /// Whether a combining mark at the cursor goes on the lexeme before
    /// it: a name's character, an operator's, or a mark that went on one or
    /// started a name. On anything else, the lexer starts a name with it.
    private var joinsLexemeBefore: Bool {
        let previous = bytes[index - 1]
        // A `/` after a `*` ends a comment, after which a mark starts a name.
        let endsComment = previous == UInt8(ascii: "/") && index > 1 && bytes[index - 2] == UInt8(ascii: "*")
        guard previous >= 0x80 else {
            return previous.continuesWord || NestingScan.operatorBytes.contains(previous) && !endsComment
        }
        guard let character = nonASCIICharacter(endingAt: index) else { return false }
        return character.kind == .mark || character.kind == .operatorCharacter
            || character.kind == .name && !bytes[character.start...].starts(with: [0xE2, 0x80, 0x9C])
    }

    /// A character that isn't ASCII, as the lexer reads it: an operator's,
    /// which goes on an expression; a name's, which ends an operand but
    /// never starts a keyword, so a keyword next to one still counts; a
    /// combining mark, which goes on the lexeme it's glued to, or starts a
    /// name; or trivia, such as a no-break space, which is none. Each is
    /// taken.
    mutating func scanNonASCII() -> Bool {
        let character = NonASCIICharacter.read(in: bytes, at: index)
        let isGlued = index > 0 && !bytes[index - 1].isSpace
        let isOperatorPart = character.kind == .operatorCharacter
            || isGlued && isIdeographicOperatorPart(at: index) && joinsOperatorBefore
        switch isOperatorPart ? .operatorCharacter : character.kind {
        case .operatorCharacter:
            endStatements(before: UInt8(ascii: "+"), startsComment: false)
            counts.patternWords = base.patternWords
            tokenBefore = lastToken
            lastToken = .other(UInt8(ascii: "+"))
        case .name, .mark:
            if character.kind == .mark, isGlued, joinsLexemeBefore {
                if case .name(let end) = blockLabel, end == index {
                    blockLabel = .name(end: index + character.length)
                }
                break
            }
            if bytes[index...].starts(with: [0xE2, 0x80, 0x9C]) {
                let end = curlyQuoteEnd()
                endStatements(before: UInt8(ascii: "_"), startsComment: false)
                scanRawIdentifier(to: end)
                return true
            }
            endStatements(before: UInt8(ascii: "_"), startsComment: false)
            counts.patternWords = base.patternWords
            takeNamePiece(to: index + character.length)
            lastToken = .word(holdsOpen: false, endsOperand: true)
        case .trivia:
            // A byte order mark after a name's character goes on the name.
            if case .name(let end) = blockLabel, end == index, isByteOrderMark(at: index) {
                blockLabel = .name(end: index + character.length)
            }
        }
        advance(by: character.length)
        return true
    }

    /// Whether one of U+3021 to U+302F starts at `position`: the lexer
    /// reads one as a name's at a token's start, and as an operator's
    /// after one.
    func isIdeographicOperatorPart(at position: Int) -> Bool {
        position + 2 < bytes.count && bytes[position] == 0xE3 && bytes[position + 1] == 0x80
            && (0xA1...0xAF).contains(bytes[position + 2])
    }

    /// Whether the characters that end at `end` are an operator's, as the
    /// lexer reads them: an operator's character, with marks and U+3021 to
    /// U+302F after it.
    func continuesOperator(endingAt end: Int) -> Bool {
        var start = end
        // Imperative: back over what an operator goes on with, a character
        // at a time.
        while let character = nonASCIICharacter(endingAt: start),
              character.kind == .mark || isIdeographicOperatorPart(at: character.start) {
            start = character.start
        }
        guard start > 0 else { return false }
        guard bytes[start - 1] >= 0x80 else { return NestingScan.operatorBytes.contains(bytes[start - 1]) }
        return nonASCIICharacter(endingAt: start)?.kind == .operatorCharacter
    }

    /// Whether a character at the cursor, glued to what's before it, goes
    /// on an operator: right after an operator's character but a comment's
    /// end, or after a mark or one of U+3021 to U+302F that went on one.
    private var joinsOperatorBefore: Bool {
        let previous = bytes[index - 1]
        let endsComment = previous == UInt8(ascii: "/") && index > 1 && bytes[index - 2] == UInt8(ascii: "*")
        guard previous >= 0x80 else { return NestingScan.operatorBytes.contains(previous) && !endsComment }
        guard let character = nonASCIICharacter(endingAt: index) else { return false }
        let followsOperator = if case .other(let byte)? = lastToken {
            NestingScan.operatorBytes.contains(byte)
        } else {
            false
        }
        return character.kind == .operatorCharacter
            || (character.kind == .mark || isIdeographicOperatorPart(at: character.start)) && followsOperator
    }

    /// Whether a byte order mark, U+FEFF, starts at `position`.
    func isByteOrderMark(at position: Int) -> Bool {
        bytes[position...].starts(with: [0xEF, 0xBB, 0xBF])
    }

    /// Where the curly-quoted string at the cursor, which the lexer reads
    /// as one name, ends: past a closing `”` or `"` on its line; or past
    /// its opening quote alone, where the lexer gives up first, at a line
    /// end, an interpolation, an escape it doesn't know, a control
    /// character or bytes that aren't UTF-8. Where a search for one gave up
    /// is kept: a later opening quote before it, from which the search
    /// would read the same characters, ends at once.
    private mutating func curlyQuoteEnd() -> Int {
        let opening = index + 3
        guard opening >= unclosedCurlyQuotesEnd else { return opening }
        var position = opening
        // Imperative: a character at a time, to what ends the string.
        while let step = curlyQuoteStep(at: position) {
            if step.closes { return step.end }
            position = step.end
        }
        unclosedCurlyQuotesEnd = position
        return opening
    }

    /// The character of a curly-quoted string at `position`, as the lexer
    /// reads one in a string: where it ends, and whether it closes the
    /// string; nil where the lexer gives up.
    private func curlyQuoteStep(at position: Int) -> (end: Int, closes: Bool)? {
        guard position < bytes.count else { return nil }
        switch bytes[position] {
        case UInt8(ascii: "\\"):
            return escapeEnd(at: position).map { ($0, false) }
        case UInt8(ascii: "\""):
            return (position + 1, true)
        case 0x20...0x7E:
            return (position + 1, false)
        case 0x80...:
            var parser = Unicode.UTF8.ForwardParser()
            var iterator = bytes[position...].makeIterator()
            guard case .valid(let encoded) = parser.parseScalar(from: &iterator) else { return nil }
            return (position + encoded.count, Unicode.UTF8.decode(encoded).value == 0x201D)
        default:
            return nil
        }
    }

    /// Where the escape at `position` ends, as the lexer reads one in a
    /// string: `\0`, `\n`, `\r`, `\t`, `\"`, `\'`, `\\`, or `\u{…}` with one
    /// to eight hex digits naming a scalar; nil for any other, an
    /// interpolation among them.
    private func escapeEnd(at position: Int) -> Int? {
        guard position + 1 < bytes.count else { return nil }
        if "0nrt\"'\\".utf8.contains(bytes[position + 1]) { return position + 2 }
        guard bytes[position + 1] == UInt8(ascii: "u"), position + 2 < bytes.count,
              bytes[position + 2] == UInt8(ascii: "{") else { return nil }
        let digits = bytes[(position + 3)...].prefix(9).prefix { byte in
            byte.isDigit || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte | 0x20)
        }
        let close = position + 3 + digits.count
        guard (1...8).contains(digits.count), close < bytes.count, bytes[close] == UInt8(ascii: "}"),
              let value = UInt32(String(decoding: digits, as: UTF8.self), radix: 16), Unicode.Scalar(value) != nil
        else { return nil }
        return close + 1
    }
}
