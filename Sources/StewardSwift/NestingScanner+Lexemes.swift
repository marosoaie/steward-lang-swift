/// The scan's reading of numbers, and of what makes a word a name, as the
/// lexer splits them.
extension NestingScanner {
    /// Whether the byte before the cursor makes the word at it a name: a
    /// `.`, `$` or `@`, or a `#` that opens a pound keyword or a macro's
    /// name. After a digit, a raw identifier's closing `` ` `` or a raw
    /// string's closing `#`, the lexer starts a token of its own, which can
    /// be a keyword. In the pass that reads literals as code, where a
    /// string's quotes can stand before any of those, each makes a name.
    var followsNamePrefix: Bool {
        let previous = bytes[index - 1]
        guard followsLiterals else { return previous.continuesWord || NestingScan.nameMarks.contains(previous) }
        switch previous {
        case UInt8(ascii: "."), UInt8(ascii: "$"), UInt8(ascii: "@"):
            return true
        case UInt8(ascii: "#"):
            let pounds = bytes[..<index].reversed().prefix { $0 == UInt8(ascii: "#") }.count
            return index == pounds || bytes[index - pounds - 1] != UInt8(ascii: "\"")
        default:
            return false
        }
    }

    /// A number literal at the cursor, which starts with the digit
    /// `current`: one token, to where the lexer ends it, and a name's
    /// piece, as `$0`'s digits are. Taken in the pass that follows
    /// literals.
    mutating func scanNumber(_ current: UInt8) {
        counts.patternWords = base.patternWords
        tokenBefore = lastToken
        lastToken = .other(current)
        let number = numberEnd()
        if number.endsFraction { fractionEnd = number.end }
        takeNamePiece(to: number.end)
        advance(by: number.end - index)
    }

    /// Where the number literal at the cursor ends, as the lexer reads one:
    /// its digits and `_`s, after `0x`, `0o` or `0b` its radix's; a
    /// fraction, a `.` and a digit, but not after a member's `.`; and an
    /// exponent. Glued to an integer or an exponent, the rest of a name is
    /// the literal's; a decimal fraction with no exponent ends it, and a
    /// word glued there is a token of its own.
    func numberEnd() -> (end: Int, endsFraction: Bool) {
        let radix = byte(at: 0) == UInt8(ascii: "0") ? byte(at: 1) : nil
        let isHex = radix == UInt8(ascii: "x")
        let isPrefixed = isHex || radix == UInt8(ascii: "o") || radix == UInt8(ascii: "b")
        let hexLetters = UInt8(ascii: "a")...UInt8(ascii: "f")
        let isDigit = { (byte: UInt8) in
            byte.isDigit || byte == UInt8(ascii: "_") || isHex && hexLetters.contains(byte | 0x20)
        }
        let integerEnd = bytes[(index + (isPrefixed ? 2 : 0))...].firstIndex { !isDigit($0) } ?? bytes.count
        let followsMemberDot = index > 0 && bytes[index - 1] == UInt8(ascii: ".") && isLonePeriod(at: index - 1)
        let startsFraction = !followsMemberDot && (!isPrefixed || isHex) && integerEnd + 1 < bytes.count
            && bytes[integerEnd] == UInt8(ascii: ".") && bytes[integerEnd + 1] != UInt8(ascii: "_")
            && isDigit(bytes[integerEnd + 1])
        guard startsFraction else { return (continuationEnd(from: integerEnd), false) }
        let fraction = bytes[(integerEnd + 1)...].firstIndex { !isDigit($0) } ?? bytes.count
        let exponents = isHex ? "pP" : "eE"
        // A hex fraction with no exponent is a member's `.` after all.
        guard fraction < bytes.count, exponents.utf8.contains(bytes[fraction]) else {
            return isHex ? (integerEnd, false) : (fraction, true)
        }
        return (continuationEnd(from: fraction + 1), false)
    }

    /// Whether the `.` at `position` is a token of its own, a member's, as
    /// the lexer reads it: not the last of a longer operator that starts
    /// with a `.`, such as `...` or `.×.`, whose characters, and marks on
    /// them, run back to another `.`.
    func isLonePeriod(at position: Int) -> Bool {
        var start = position
        // Imperative: back over the operator's characters, a character at a
        // time, to another `.` or to where the run starts.
        while start > 0, bytes[start - 1] != UInt8(ascii: ".") {
            if NestingScan.operatorBytes.contains(bytes[start - 1]) {
                start -= 1
            } else if
                let character = nonASCIICharacter(endingAt: start),
                [.operatorCharacter, .mark].contains(character.kind)
                || isIdeographicOperatorPart(at: character.start) {
                start = character.start
            } else {
                return true
            }
        }
        return start == 0
    }

    /// Where the run of a name's characters from `start` ends: letters,
    /// digits and `_`, names' characters that aren't ASCII, combining
    /// marks and byte order marks, which the lexer reads on a name.
    func continuationEnd(from start: Int) -> Int {
        var position = start
        // Imperative: a character at a time, while it goes on a name.
        while position < bytes.count {
            if bytes[position] < 0x80 {
                guard bytes[position].continuesWord else { break }
                position += 1
            } else {
                let character = NonASCIICharacter.read(in: bytes, at: position)
                let isName = character.kind == .name && !bytes[position...].starts(with: [0xE2, 0x80, 0x9C])
                guard isName || character.kind == .mark || isByteOrderMark(at: position) else { break }
                position += character.length
            }
        }
        return position
    }
}
