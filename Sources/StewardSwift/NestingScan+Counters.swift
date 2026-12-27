extension NestingScan {
    /// The keywords the parser reads by recursing, each wrapping what
    /// follows, as measured with swift-syntax 604: not `inout`, `any` or
    /// `some`, which it reads in a loop.
    static let prefixKeywords: Set<[UInt8]> = Set(
        ["try", "await", "each", "consume", "copy", "borrow", "unsafe", "repeat", "if", "switch"]
            .map { Array($0.utf8) },
    )

    /// The keywords whose condition or operand can run on to its `{`
    /// across almost anything.
    static let markingKeywords: Set<[UInt8]> = Set(["if", "switch", "repeat"].map { Array($0.utf8) })

    /// The words a pattern nests in a row.
    static let patternWords: Set<[UInt8]> = Set(
        ["let", "var", "inout", "borrowing", "_borrowing"].map { Array($0.utf8) },
    )

    /// Words that start a declaration, which a type can't hold: one ends
    /// a run of `->`.
    static let declarationWords: Set<[UInt8]> = Set(
        ["func", "init", "subscript", "var", "let", "case", "typealias", "associatedtype"].map { Array($0.utf8) },
    )

    /// Words before which an operand can start, so a `{` after one opens a
    /// closure, not a block: the keywords that wrap what follows but those
    /// with a block of their own, and a few statements'.
    static let operandTakingWords: Set<[UInt8]> = Set(
        ["try", "await", "each", "consume", "copy", "borrow", "unsafe", "_move", "_borrow", "in", "return", "throw"]
            .map { Array($0.utf8) },
    )

    /// Words after which a line goes on: a cast's or a check's, and a
    /// type's modifiers.
    static let continuingWords: Set<[UInt8]> = Set(
        ["as", "is", "any", "some", "sending", "borrowing", "consuming", "inout", "isolated", "__shared", "__owned"]
            .map { Array($0.utf8) },
    )

    /// The words that go on an expression from the start of a line, as
    /// the parser reads its operators: a cast, a check, and an arrow's
    /// effects.
    static let continuingLineStarts = ["is", "as", "async", "throws"]

    /// The bytes an operator is made of.
    static let operatorBytes: Set<UInt8> = Set("/=-+!*%<>&|^~?.".utf8)

    /// The bytes after which a word is a name, never a keyword.
    static let nameMarks: Set<UInt8> = Set("`.$#@".utf8)
}
