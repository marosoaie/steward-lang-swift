/// The last token before the cursor, but space and comments: whether a
/// line break after it can end a statement, and whether a `{` after it can
/// open a statement's block.
enum LastToken {
    /// A word: whether a line it ends goes on, as one that ends in a
    /// counted keyword, a cast or a type's modifier does, and whether it
    /// can end an operand, as a name does and a keyword that takes one
    /// doesn't.
    case word(holdsOpen: Bool, endsOperand: Bool)
    /// `else`, whose `{` opens the block of the `if` before it.
    case elseWord
    case other(UInt8)
}

extension NestingScan {
    /// The counted shapes, of every kind, that brackets' closes take back
    /// in a file, in all: the scan's brackets aren't always the parser's,
    /// so a close can take back shapes still on its stack. Real files take
    /// back a few hundred at most; 512 levels and 2,048 more of the
    /// costliest shape alone, `<` in a type, take between a half and two
    /// thirds of the stack in a debug build.
    static let takeBackBudget = 2_048
}

/// The levels of brackets the counts go on through, and the statements
/// that end them (see the counters in `NestingScan+Counters.swift`).
extension NestingScanner {
    /// The counts at the innermost open bracket's opening.
    var base: RecursionCounts {
        bases.last ?? RecursionCounts()
    }

    /// A `{`, a `}` or a `;`, which generic arguments can't hold, so no
    /// `<` before one at its level is still open.
    mutating func scanBraceOrSemicolon(_ current: UInt8) {
        counts.angleBrackets = base.angleBrackets
        switch current {
        case UInt8(ascii: "{"): openLevel(.brace)
        case UInt8(ascii: "}"): closeLevel(.brace)
        default: endStatement()
        }
        advance()
    }

    /// A `(`, `[`, `{` or interpolation opens: the counts go on inside it.
    ///
    /// A `{` that can be a block, after what can end an operand, a trailing
    /// closure's `}` among them, takes the innermost pending mark, as the
    /// parser gives an `if` its block; one after `else` takes none, since
    /// its `if` took one. After an operator, `(` or `,`, or a keyword that
    /// takes an operand, a `{` opens a closure, and takes none.
    mutating func openLevel(_ bracket: RecursionCounts.Bracket) {
        let isBlock = bracket == .brace
        var saved = counts
        saved.bracket = bracket
        let endsOperand = switch tokenBefore {
        case .word(_, let endsOperand): endsOperand
        case .other(let byte):
            ")]}\"#".utf8.contains(byte) || byte.isDigit
                || (NestingScan.operatorBytes.contains(byte) && followsPostfixOperator)
        case .elseWord, nil: false
        }
        let takesMark = isBlock && endsOperand && counts.pendingMarks > 0
        if takesMark { saved.pendingMarks -= 1 }
        saved.mayBeTrailingClosure = takesMark && hasTokenOnLine(after: index)
        let isElse = if case .elseWord? = tokenBefore { true } else { false }
        saved.opensBlock = isBlock && (endsOperand || isElse) && saved.pendingMarks == 0
        if isBlock || bracket == .interpolation { blockLevels.append(bases.count) }
        bases.append(saved)
        counts.pendingMarks = 0
    }

    /// Whether an operator bound to what comes before it, and not to what
    /// follows, ends before the cursor, with space between: a postfix
    /// operator, as in `T? {` or `a! {`. Its characters are an operator's,
    /// or combining marks; a comment's end among them leaves what follows
    /// unbound, so it's none.
    private var followsPostfixOperator: Bool {
        var end = index
        while end > 0, bytes[end - 1] == UInt8(ascii: " ") || bytes[end - 1] == UInt8(ascii: "\t") {
            end -= 1
        }
        var start = end
        // Imperative: back over the operator's characters, one at a time.
        while start > 0 {
            if NestingScan.operatorBytes.contains(bytes[start - 1]) {
                start -= 1
            } else if let character = nonASCIICharacter(endingAt: start),
                      [.operatorCharacter, .mark].contains(character.kind) {
                start = character.start
            } else {
                break
            }
        }
        guard end < index, start < end, start > 0 else { return false }
        let holdsCommentEnd = zip(bytes[start..<end], bytes[(start + 1)..<end]).contains { pair in
            pair == (UInt8(ascii: "*"), UInt8(ascii: "/"))
        }
        let before = bytes[start - 1]
        guard !holdsCommentEnd, !before.isSpace, before < 0x80, !"([{,;:".utf8.contains(before) else { return false }
        // As the lexer splits the run: marks after a name are the name's,
        // and each `!` or `?` bound to what's before it is a token of its
        // own. What's left is a postfix operator, but for `=` and `->`.
        var first = start
        // Imperative: past the marks on the name, a character at a time.
        while before.continuesWord, first < end, bytes[first] >= 0x80,
              NonASCIICharacter.read(in: bytes, at: first).kind == .mark {
            first += NonASCIICharacter.read(in: bytes, at: first).length
        }
        let rest = bytes[first..<end].drop { $0 == UInt8(ascii: "!") || $0 == UInt8(ascii: "?") }
        return !rest.elementsEqual("=".utf8) && !rest.elementsEqual("->".utf8)
    }

    /// Whether a token follows `position` on its line: not a line end or a
    /// line comment after spaces and tabs.
    private func hasTokenOnLine(after position: Int) -> Bool {
        let next = bytes[(position + 1)...].firstIndex { $0 != UInt8(ascii: " ") && $0 != UInt8(ascii: "\t") }
        guard let next else { return false }
        let isComment = bytes[next] == UInt8(ascii: "/") && next + 1 < bytes.count
            && bytes[next + 1] == UInt8(ascii: "/")
        return bytes[next] != UInt8(ascii: "\n") && bytes[next] != UInt8(ascii: "\r") && !isComment
    }

    /// A bracket closes: the counts are back to its opening's, while the
    /// file's `NestingScan.takeBackBudget` lasts; past it, the shapes stay
    /// as counted. A `)` or a `]` closes the innermost level only when its
    /// own kind opened it, as the parser skips a stray one inside an
    /// attribute's parentheses; a `}`, the innermost `{` in its
    /// interpolation, and the `(` and `[` left open inside it; an
    /// interpolation's `)`, the interpolation and all inside it. After a
    /// statement's block, the statement ends at a line that starts with a
    /// word but `else` or `where`.
    mutating func closeLevel(_ bracket: RecursionCounts.Bracket) {
        let closed: Int? = switch bracket {
        case .parenthesis, .squareBracket:
            bases.last?.bracket == bracket ? bases.count - 1 : nil
        case .brace:
            blockLevels.last.flatMap { bases[$0].bracket == .brace ? $0 : nil }
        case .interpolation:
            bases.lastIndex { $0.bracket == .interpolation }
        }
        guard let closed else { return }
        let saved = bases[closed]
        bases.removeSubrange(closed...)
        blockLevels.removeSubrange((blockLevels.lastIndex { $0 < closed }.map { $0 + 1 } ?? 0)...)
        let taken = counts.shapes(past: saved)
        if takenBack + taken <= NestingScan.takeBackBudget {
            takenBack += taken
            counts = saved
        } else {
            counts = saved.keepingShapes(of: counts)
        }
        followsBlock = saved.opensBlock
        closedMayBeTrailingClosure = saved.mayBeTrailingClosure
        counts.opensBlock = false
        counts.mayBeTrailingClosure = false
    }

    /// A `;`, which ends a statement at this level.
    mutating func endStatement() {
        let base = base
        counts.ternaries = base.ternaries
        counts.functionTypes = base.functionTypes
        if counts.pendingMarks == 0 {
            counts.keywords = base.keywords
        }
    }

    /// An assignment, which ends a type.
    mutating func endType() {
        counts.functionTypes = base.functionTypes
    }

    /// Ends the statements that `current`, the first byte of a token, shows
    /// to have ended, at the level's base.
    mutating func endStatements(before current: UInt8, startsComment: Bool) {
        // A comment is trivia to the parser: the token after it decides.
        if closedMayBeTrailingClosure, !startsComment {
            closedMayBeTrailingClosure = false
            // The parser's rule: a `{` in a condition is a trailing
            // closure when its `}` is followed by `{`, `where` or `,`, or,
            // on its line, by what goes on an operand. Then it gives back
            // the mark it took.
            let goesOnAnyLine = current == UInt8(ascii: "{") || current == UInt8(ascii: ",")
                || matchesWord("where", at: 0)
            let goesOnLine = !isAtStartOfLine
                && ("[(:".utf8.contains(current) || NestingScan.operatorBytes.contains(current)
                    || matchesWord("is", at: 0) || matchesWord("as", at: 0))
            if goesOnAnyLine || goesOnLine {
                counts.pendingMarks += 1
                followsBlock = false
                followsBlockLine = false
            }
        }
        // A line that starts with a word after one that can end a statement
        // starts one; in the pass that reads them as code, so does a
        // comment's line.
        // A line that starts with `is`, `as`, `async` or `throws` goes on
        // with the one before. In the pass that reads literals as code, a
        // line that starts with a digit ends a run of `->` too, as a
        // string's lines of `a -> b` would.
        let startsWord = current.startsWord
        let continues = startsWord && (followsLineEnd || followsBlockLine)
            && NestingScan.continuingLineStarts.contains { matchesWord($0, at: 0) }
        if followsLineEnd, (startsWord && !continues) || (!followsLiterals && startsComment) {
            counts.ternaries = base.ternaries
            if counts.pendingMarks == 0 { counts.keywords = base.keywords }
        }
        if followsLineEnd, !followsLiterals, (startsWord && !continues) || current.isDigit {
            counts.functionTypes = base.functionTypes
        }
        followsLineEnd = false
        // A block closed, then a line that starts with a word but `else`,
        // `where` or one that goes on an expression, or with a macro or an
        // attribute: the statement the block belonged to has ended.
        let startsStatement = startsWord || current == UInt8(ascii: "#") || current == UInt8(ascii: "@")
        if followsBlockLine, startsStatement, !continues, !matchesWord("else", at: 0), !matchesWord("where", at: 0) {
            counts.keywords = base.keywords
        }
        if !startsComment || !followsLiterals {
            followsBlock = false
            followsBlockLine = false
        }
    }

    /// Where the comment at the cursor ends, if on its line: the line's end
    /// for `//`, and past the first `*/` for `/*`.
    func commentEndOnLine() -> Int? {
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
    var endsStatementAtLineEnd: Bool {
        switch lastToken {
        case .other(let byte):
            byte == UInt8(ascii: ")") || byte == UInt8(ascii: "]") || byte == UInt8(ascii: "\"") || byte.isDigit
        case .word(let holdsOpen, _): !holdsOpen
        case .elseWord, nil: false
        }
    }
}

extension RecursionCounts {
    /// How many more shapes these counts hold than `base`'s.
    func shapes(past base: RecursionCounts) -> Int {
        Swift.max(0, ternaries - base.ternaries) + Swift.max(0, keywords - base.keywords)
            + Swift.max(0, patternWords - base.patternWords) + Swift.max(0, functionTypes - base.functionTypes)
            + Swift.max(0, angleBrackets - base.angleBrackets)
    }

    /// These counts, with the shapes as `deeper` counts them.
    func keepingShapes(of deeper: RecursionCounts) -> RecursionCounts {
        var kept = self
        kept.ternaries = deeper.ternaries
        kept.keywords = deeper.keywords
        kept.patternWords = deeper.patternWords
        kept.functionTypes = deeper.functionTypes
        kept.angleBrackets = deeper.angleBrackets
        return kept
    }
}
