extension UInt8 {
    /// Whether a word can start with this byte: an ASCII letter or `_`. A
    /// non-ASCII character is taken for space, so no keyword hides behind
    /// one.
    var startsWord: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
            || self == UInt8(ascii: "_")
    }

    /// Whether a word goes on through this byte.
    var continuesWord: Bool {
        startsWord || isDigit
    }

    /// Whether this byte is an ASCII digit.
    var isDigit: Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self)
    }

    /// Whether the lexer reads this byte as trivia: a space, a tab, a line
    /// break, a vertical tab, a form feed, NUL, or another ASCII control
    /// character, which it reads as an error's trivia.
    var isSpace: Bool {
        self <= 0x20 || self == 0x7F
    }
}
