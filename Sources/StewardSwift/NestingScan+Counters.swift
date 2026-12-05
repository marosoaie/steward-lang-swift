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
    /// Whether an `if`, `switch` or `repeat` stands at this level, whose
    /// condition or operand can run on to its `{` across almost anything:
    /// the keywords then go on until its statement ends, at a block closed
    /// and a line that starts with another word, or the level's closer.
    var isMarked = false
    /// Whether the bracket this level opened with is a `{` after a word, a
    /// `)` or a `]`, with at most one `if`, `switch` or `repeat` pending: a
    /// statement's block, which can end the statement. One after more, as
    /// in an `if` inside a condition, ends only the innermost.
    var opensBlock = false
    /// The `if`, `switch` and `repeat` since this level's last `{`.
    var pendingMarks = 0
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

    /// Words after which a line goes on: a cast's or a check's, and a
    /// type's modifiers.
    static let continuingWords: Set<[UInt8]> = Set(
        ["as", "is", "any", "some", "sending", "borrowing", "consuming", "inout", "isolated", "__shared", "__owned"]
            .map { Array($0.utf8) }
    )

    /// The bytes an operator is made of.
    static let operatorBytes: Set<UInt8> = Set("/=-+!*%<>&|^~?.".utf8)
}

/// The last token before the cursor, but space and comments: whether a
/// line break after it can end a statement.
enum LastToken {
    /// A word, and whether a line it ends goes on, as one that ends in a
    /// counted keyword, a cast or a type's modifier does.
    case word(holdsOpen: Bool)
    case other(UInt8)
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
    /// The counts at the innermost open bracket's opening.
    var base: RecursionCounts {
        bases.last ?? RecursionCounts()
    }

    /// A `(`, `[`, `{` or interpolation opens: the counts go on inside it.
    /// `isBlock` says whether it's a `{`.
    mutating func openLevel(isBlock: Bool = false, listsElements: Bool = false) {
        var saved = counts
        saved.listsElements = listsElements
        if isBlock { saved.pendingMarks = 0 }
        saved.opensBlock = isBlock && counts.pendingMarks < 2 && {
            switch tokenBefore {
            case .word: true
            case .other(let byte): byte == UInt8(ascii: ")") || byte == UInt8(ascii: "]")
            case nil: false
            }
        }()
        bases.append(saved)
        counts.isMarked = false
        counts.pendingMarks = 0
    }

    /// A bracket closes: the counts are back to its opening's. After a
    /// statement's block, the statement ends at a line that starts with a
    /// word but `else` or `where`.
    mutating func closeLevel() {
        if let saved = bases.popLast() {
            counts = saved
            followsBlock = saved.opensBlock
            counts.opensBlock = false
        }
    }

    /// A `;`, which ends a statement at this level.
    mutating func endStatement() {
        let base = base
        counts.ternaries = base.ternaries
        counts.functionTypes = base.functionTypes
        if !counts.isMarked {
            counts.keywords = base.keywords
        }
    }

    /// An assignment, which ends a type.
    mutating func endType() {
        counts.functionTypes = base.functionTypes
    }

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
        // Bytes of non-ASCII characters are taken for space: the lexer
        // reads some, such as a no-break space, as trivia, and an
        // identifier with others only splits into words that aren't keywords.
        if current.isSpace || current >= 0x80 {
            return (false, nil)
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
        if current.startsWord {
            return (true, scanWord())
        }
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

    /// Ends the statements that `current`, the first byte of a token, shows
    /// to have ended, at the level's base.
    private mutating func endStatements(before current: UInt8, startsComment: Bool) {
        // A line that starts with a word after one that can end a statement
        // starts one; in the pass that reads them as code, so does a
        // comment's line.
        // A line that starts with `is` or `as` goes on with the one before.
        let continues = ["is", "as"].contains { matchesWord($0, at: 0) }
        if followsLineEnd, (current.startsWord && !continues) || (!followsLiterals && startsComment) {
            counts.ternaries = base.ternaries
            if !counts.isMarked { counts.keywords = base.keywords }
        }
        followsLineEnd = false
        // A block closed, then a line that starts with a word but `else` or
        // `where`, or with a macro or an attribute: the statement the block
        // belonged to has ended.
        let startsStatement = current.startsWord || current == UInt8(ascii: "#") || current == UInt8(ascii: "@")
        if followsBlockLine, startsStatement, !["else", "where"].contains(where: { matchesWord($0, at: 0) }) {
            counts.isMarked = false
            counts.keywords = base.keywords
        }
        if !startsComment || !followsLiterals {
            followsBlock = false
            followsBlockLine = false
        }
    }

    /// Where the comment at the cursor ends, if on its line: the line's end
    /// for `//`, and past the first `*/` for `/*`.
    private func commentEndOnLine() -> Int? {
        let lineEnd = bytes[index...].firstIndex { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }
            ?? bytes.count
        if byte(at: 1) == UInt8(ascii: "/") { return lineEnd }
        let rest = bytes[(index + 2)..<lineEnd]
        return rest.indices.first { rest[$0...].starts(with: "*/".utf8) }.map { $0 + 2 }
    }

    /// Whether a line end here can end a statement: the line ends in `)`,
    /// `]`, a string's closing quote, a digit, or a word that wraps
    /// nothing. Not `}`, after which a labelled trailing closure can start
    /// a line.
    private var endsStatementAtLineEnd: Bool {
        switch lastToken {
        case .other(let byte):
            byte == UInt8(ascii: ")") || byte == UInt8(ascii: "]") || byte == UInt8(ascii: "\"")
                || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
        case .word(let holdsOpen): !holdsOpen
        case nil: false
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
        } else if base.listsElements, !counts.isMarked, angleBrackets == 0 {
            counts.ternaries = base.ternaries
            counts.keywords = base.keywords
            counts.functionTypes = base.functionTypes
        }
        advance()
    }

    /// The last byte before the cursor that isn't space, if one.
    private var precedingNonSpace: UInt8? {
        bytes[..<index].last { !$0.isSpace && $0 < 0x80 }
    }

    /// A word. A keyword that wraps what follows adds to the keywords,
    /// `try` with a `!` or `?` after it, and `if`, `switch` and `repeat`
    /// mark the level; `let` and `var` add to a pattern's run, which any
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
        // space too, as in `A. init`.
        let isMemberName = isName || precedingNonSpace.map(names.contains) == true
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
            lastToken = .word(holdsOpen: NestingScan.continuingWords.contains(word))
            return counts.patternWords > NestingScan.prefixKeywordDepth ? .prefixKeywords : nil
        }
        if word == Array("try".utf8), byte(at: 0) == UInt8(ascii: "!") || byte(at: 0) == UInt8(ascii: "?") {
            advance()
        }
        if NestingScan.markingKeywords.contains(word) {
            counts.isMarked = true
            counts.pendingMarks += 1
        }
        lastToken = .word(holdsOpen: true)
        counts.keywords += 1
        return counts.keywords > NestingScan.prefixKeywordDepth ? .prefixKeywords : nil
    }
}

extension UInt8 {
    /// Whether a word can start with this byte: an ASCII letter or `_`. A
    /// non-ASCII character is taken for space, so no keyword hides behind
    /// one.
    fileprivate var startsWord: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
            || self == UInt8(ascii: "_")
    }

    /// Whether a word goes on through this byte.
    fileprivate var continuesWord: Bool {
        startsWord || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self)
    }

    /// Whether the lexer reads this byte as whitespace: a space, a tab, a
    /// line break, a vertical tab, a form feed or NUL.
    fileprivate var isSpace: Bool {
        [0x20, 0x09, 0x0A, 0x0D, 0x0B, 0x0C, 0x00].contains(self)
    }
}
