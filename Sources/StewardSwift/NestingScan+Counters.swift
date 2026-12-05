/// The counts of the shapes the parser reads by recursing with no closing
/// token of its own, at one level of brackets (see `NestingScan`).
struct RecursionCounts {
    /// `? :` operators whose middle operand is still open.
    var ternaries = 0
    /// Keywords that wrap what follows, `if` and `switch` among them, still
    /// open.
    var keywords = 0
    /// `let` and `var` in a row, which a pattern nests.
    var patternWords = 0
    /// `->` in a type that is still open.
    var functionTypes = 0
    /// Whether the bracket this level opened with is a `{` that can be a
    /// statement's block and leaves no `if`, `switch` or `repeat` pending,
    /// so it can end the statement. One that leaves one pending, as an
    /// `if` inside a condition's does, ends only the innermost.
    var opensBlock = false
    /// The `if`, `switch` and `repeat` at this level whose block hasn't
    /// opened. A condition or operand can run on to its `{` across almost
    /// anything, so while one is pending, the keywords go on.
    var pendingMarks = 0
    /// Whether the `{` this level opened with took a pending mark and
    /// could still be a trailing closure: a token stands after it on its
    /// line, and the parser tells by what follows its `}`.
    var mayBeTrailingClosure = false
    /// Whether the bracket this level opened with is a `(` or a `[`, whose
    /// elements a comma ends.
    var listsElements = false
}

extension NestingScan {
    /// The keywords the parser reads by recursing, each wrapping what
    /// follows, as measured with swift-syntax 604: not `inout`, `any` or
    /// `some`, which it reads in a loop.
    static let prefixKeywords: Set<[UInt8]> = Set(
        ["try", "await", "each", "consume", "copy", "borrow", "unsafe", "repeat", "if", "switch"]
            .map { Array($0.utf8) }
    )

    /// The keywords whose condition or operand can run on to its `{`
    /// across almost anything.
    static let markingKeywords: Set<[UInt8]> = Set(["if", "switch", "repeat"].map { Array($0.utf8) })

    /// The words a pattern nests in a row.
    static let patternWords: Set<[UInt8]> = Set(
        ["let", "var", "inout", "borrowing", "_borrowing"].map { Array($0.utf8) }
    )

    /// Words that start a declaration, which a type can't hold: one ends
    /// a run of `->`.
    static let declarationWords: Set<[UInt8]> = Set(
        ["func", "init", "subscript", "var", "let", "case", "typealias", "associatedtype"].map { Array($0.utf8) }
    )

    /// Words before which an operand can start, so a `{` after one opens a
    /// closure, not a block: the keywords that wrap what follows but those
    /// with a block of their own, and a few statements'.
    static let operandTakingWords: Set<[UInt8]> = Set(
        ["try", "await", "each", "consume", "copy", "borrow", "unsafe", "_move", "_borrow", "in", "return", "throw"]
            .map { Array($0.utf8) }
    )

    /// Words after which a line goes on: a cast's or a check's, and a
    /// type's modifiers.
    static let continuingWords: Set<[UInt8]> = Set(
        ["as", "is", "any", "some", "sending", "borrowing", "consuming", "inout", "isolated", "__shared", "__owned"]
            .map { Array($0.utf8) }
    )

    /// The words that go on an expression from the start of a line, as
    /// the parser reads its operators: a cast, a check, and an arrow's
    /// effects.
    static let continuingLineStarts = ["is", "as", "async", "throws"]

    /// The bytes an operator is made of.
    static let operatorBytes: Set<UInt8> = Set("/=-+!*%<>&|^~?.".utf8)
}

/// The counters for the shapes the parser reads by recursing with no
/// closing token of its own: `? :` operators, keywords that wrap what
/// follows, `let` and `var` in patterns, and `->` function types.
///
/// Each count goes on into a bracket opened inside it, since the parser's
/// frames for it are still on the stack, and is back to what it was at the
/// bracket's opening when the bracket closes. A reset takes a count back
/// to the innermost bracket's.
extension NestingScanner {
    /// Whether `current`, the byte at the cursor, was taken here, and the
    /// shape it took past its limit, if one. A line break, a word, `?`, `:`,
    /// `->` and, in the pass that follows them, a comment are.
    mutating func scanCountedShapes(_ current: UInt8) -> (isTaken: Bool, excess: NestingScan.Shape?) {
        if current == UInt8(ascii: "\n") || current == UInt8(ascii: "\r") {
            followsLineEnd = followsLineEnd || endsStatementAtLineEnd
            followsBlockLine = followsBlockLine || followsBlock
            advance()
            return (true, nil)
        }
        if current.isSpace || current >= 0x80 {
            return (current >= 0x80 ? scanNonASCII() : false, nil)
        }
        let startsComment = current == UInt8(ascii: "/")
            && (byte(at: 1) == UInt8(ascii: "/") || byte(at: 1) == UInt8(ascii: "*"))
        // In the pass that reads comments as code, a line that starts with
        // `//`, or with a `/* */` that closes on it, is skipped that far,
        // and keeps what came before it pending: the parser reads neither
        // as code, in a literal or out of one, so it hides no shape, and
        // prose there marks no statement.
        if !followsLiterals, isAtStartOfLine, startsComment, let end = commentEndOnLine() {
            advance(by: end - index)
            return (true, nil)
        }
        endStatements(before: current, startsComment: startsComment)
        // In the pass that follows them, comments are skipped, and keep the
        // runs going.
        if followsLiterals, startsComment {
            if byte(at: 1) == UInt8(ascii: "/") { skipLineComment() } else { skipBlockComment() }
            return (true, nil)
        }
        let name = scanName(current)
        if name.isTaken { return name }
        counts.patternWords = base.patternWords
        tokenBefore = lastToken
        lastToken = .other(current)
        switch current {
        case UInt8(ascii: "?"):
            return (true, scanQuestionMark())
        case UInt8(ascii: ":"), UInt8(ascii: ","):
            scanColonOrComma(current)
            return (true, nil)
        case UInt8(ascii: "-") where byte(at: 1) == UInt8(ascii: ">"):
            advance(by: 2)
            counts.functionTypes += 1
            return (true, counts.functionTypes > NestingScan.functionTypeDepth ? .functionTypes : nil)
        default:
            return (false, nil)
        }
    }

    /// A `?`: a conditional operator's when it isn't bound to what comes
    /// before it, as the lexer reads one, whatever follows; otherwise
    /// optional chaining, an optional type, or `try?`. The `??` operator
    /// isn't one.
    private mutating func scanQuestionMark() -> NestingScan.Shape? {
        let isOperator = !isLeftBound && byte(at: 1) != UInt8(ascii: "?")
        advance()
        guard isOperator else { return nil }
        counts.ternaries += 1
        return counts.ternaries > NestingScan.ternaryDepth ? .conditionalOperators : nil
    }

    /// Whether the token at the cursor is bound to what comes before it, as
    /// the lexer reads an operator: not after space, `(`, `[`, `{`, `,`,
    /// `;`, `:`, a comment's end, or a non-ASCII character, or at the start.
    private var isLeftBound: Bool {
        guard index > 0 else { return false }
        let previous = bytes[index - 1]
        let unbinding = "([{,;:".utf8.contains(previous) || previous.isSpace || previous >= 0x80
            || (previous == UInt8(ascii: "/") && index > 1 && bytes[index - 2] == UInt8(ascii: "*"))
        return !unbinding
    }

    /// A `:`, which takes back a `? :` but for a label's after a block, as
    /// a trailing closure's; or a `,`, which ends an element of a list and
    /// what nests in it, but not in a condition or generic arguments.
    private mutating func scanColonOrComma(_ current: UInt8) {
        if current == UInt8(ascii: ":") {
            if case .word = tokenBefore, wordFollowsBlock {} else {
                counts.ternaries = Swift.max(base.ternaries, counts.ternaries - 1)
            }
        } else if base.listsElements, counts.pendingMarks == 0, angleBrackets == 0 {
            counts.ternaries = base.ternaries
            counts.keywords = base.keywords
            counts.functionTypes = base.functionTypes
        }
        advance()
    }

    /// A character that isn't ASCII, as the lexer reads it: an operator's,
    /// which goes on an expression; a name's, which ends an operand but
    /// never starts a keyword, so a keyword next to one still counts; a
    /// combining mark, which goes on the token it's glued to; or trivia,
    /// such as a no-break space, which is none. Each is taken.
    private mutating func scanNonASCII() -> Bool {
        let character = NonASCIICharacter.read(in: bytes, at: index)
        let isGlued = index > 0 && !bytes[index - 1].isSpace
        switch character.kind {
        case .operatorCharacter:
            endStatements(before: UInt8(ascii: "+"), startsComment: false)
            counts.patternWords = base.patternWords
            tokenBefore = lastToken
            lastToken = .other(UInt8(ascii: "+"))
        case .name, .mark:
            guard character.kind == .name || !isGlued else { break }
            endStatements(before: UInt8(ascii: "_"), startsComment: false)
            counts.patternWords = base.patternWords
            wordFollowsBlock = {
                if case .other(let byte)? = lastToken { byte == UInt8(ascii: "}") } else { false }
            }()
            lastToken = .word(holdsOpen: false, endsOperand: true)
        case .trivia:
            break
        }
        advance(by: character.length)
        return true
    }

    /// Whether a word or a raw identifier at the cursor, starting with
    /// `current`, was taken, and the shape it took past its limit, if one.
    private mutating func scanName(_ current: UInt8) -> (isTaken: Bool, excess: NestingScan.Shape?) {
        if current.startsWord {
            return (true, scanWord())
        }
        guard current == UInt8(ascii: "`"), let end = rawIdentifierEnd() else { return (false, nil) }
        scanRawIdentifier(to: end)
        return (true, nil)
    }

    /// Where the raw identifier at the cursor ends, as the lexer reads one:
    /// past the next `` ` `` on its line, or nil when none closes it there.
    /// In the pass that reads literals as code, one with a `\` isn't
    /// taken, since a string's interpolation could be in it.
    private func rawIdentifierEnd() -> Int? {
        let start = index + 1
        guard let close = bytes[start...].firstIndex(where: {
            $0 == UInt8(ascii: "`") || $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r")
        }), bytes[close] == UInt8(ascii: "`")
        else { return nil }
        if !followsLiterals, bytes[start..<close].contains(UInt8(ascii: "\\")) { return nil }
        return close + 1
    }

    /// A raw identifier, up to `end`: one name, whatever it holds.
    private mutating func scanRawIdentifier(to end: Int) {
        wordFollowsBlock = {
            if case .other(let byte)? = lastToken { byte == UInt8(ascii: "}") } else { false }
        }()
        counts.patternWords = base.patternWords
        lastToken = .word(holdsOpen: false, endsOperand: true)
        advance(by: end - index)
    }

    /// A word. A keyword that wraps what follows adds to the keywords,
    /// `try` with a `!` or `?` after it, and `if`, `switch` and `repeat`
    /// add a pending mark; `let` and `var` add to a pattern's run, which any
    /// other token ends; a word that starts a declaration ends a type. A
    /// word after `` ` ``, `.`, `$`, `#` or `@` is a name, never a keyword.
    private mutating func scanWord() -> NestingScan.Shape? {
        let names = [UInt8(ascii: "`"), UInt8(ascii: "."), UInt8(ascii: "$"), UInt8(ascii: "#"), UInt8(ascii: "@")]
        // A `.` that ends a longer operator, as in `a...if`, names nothing.
        let isOperatorDot = index > 1 && bytes[index - 1] == UInt8(ascii: ".")
            && NestingScan.operatorBytes.contains(bytes[index - 2])
        let isName = index > 0 && !isOperatorDot
            && (bytes[index - 1].continuesWord || names.contains(bytes[index - 1]))
        // For ending a type, a word is a name after one of those across
        // space and comments too, as in `A. init`.
        let isMemberName = isName || {
            if case .other(let byte)? = lastToken { names.contains(byte) } else { false }
        }()
        wordFollowsBlock = {
            if case .other(let byte)? = lastToken { byte == UInt8(ascii: "}") } else { false }
        }()
        let word = Array(bytes[index...].prefix { $0.continuesWord })
        advance(by: word.count)
        if !isMemberName, NestingScan.declarationWords.contains(word) {
            counts.functionTypes = base.functionTypes
        }
        counts.patternWords = !isName && NestingScan.patternWords.contains(word)
            ? counts.patternWords + 1
            : base.patternWords
        guard !isName, NestingScan.prefixKeywords.contains(word) else {
            let isContinuing = !isName && NestingScan.continuingWords.contains(word)
            lastToken = !isName && word == Array("else".utf8)
                ? .elseWord
                : .word(
                    holdsOpen: isContinuing,
                    endsOperand: isName || !(isContinuing || NestingScan.operandTakingWords.contains(word))
                )
            return counts.patternWords > NestingScan.prefixKeywordDepth ? .prefixKeywords : nil
        }
        if word == Array("try".utf8), byte(at: 0) == UInt8(ascii: "!") || byte(at: 0) == UInt8(ascii: "?") {
            advance()
        }
        if NestingScan.markingKeywords.contains(word) {
            counts.pendingMarks += 1
        }
        lastToken = .word(holdsOpen: true, endsOperand: NestingScan.markingKeywords.contains(word))
        counts.keywords += 1
        return counts.keywords > NestingScan.prefixKeywordDepth ? .prefixKeywords : nil
    }
}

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

    /// Whether the lexer reads this byte as whitespace: a space, a tab, a
    /// line break, a vertical tab, a form feed or NUL.
    var isSpace: Bool {
        [0x20, 0x09, 0x0A, 0x0D, 0x0B, 0x0C, 0x00].contains(self)
    }
}
