extension RegexLines {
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
}
