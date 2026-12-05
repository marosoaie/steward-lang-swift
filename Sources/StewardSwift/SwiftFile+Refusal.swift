extension SwiftFile {
    /// A shape whose nesting swift-syntax's parser can't read within
    /// bounded stack, memory or time.
    ///
    /// Later releases may add cases, so a `switch` over them needs a
    /// `default`.
    public enum NestingShape: Sendable, Hashable, CustomStringConvertible {
        /// Nested `[`, which open array literals or types: parse time
        /// doubles with each level.
        case squareBrackets
        /// Unclosed `<`, of generic arguments or comparisons.
        case angleBrackets
        /// `#if` blocks.
        case conditionalCompilation
        /// Interpolations inside string literals.
        case interpolation
        /// `? :` operators nested in their middle operands.
        case conditionalOperators
        /// Keywords that wrap what follows, such as `try`, `await`, `if`
        /// and `switch`, and `let` and `var` in a pattern, nested.
        case prefixKeywords
        /// Function types nested in their results (`(A) -> (A) -> …`).
        case functionTypes

        /// The shape, as a finding names it.
        public var description: String {
            switch self {
            case .squareBrackets: "nested `[`"
            case .angleBrackets: "unclosed `<`"
            case .conditionalCompilation: "nested `#if` blocks"
            case .interpolation: "nested string interpolations"
            case .conditionalOperators: "nested `? :` operators"
            case .prefixKeywords: "nested keywords such as `try`, `await`, `if` and `switch`"
            case .functionTypes: "nested `->` function types"
            }
        }

        /// The limit: for `squareBrackets`, a budget each `[` spends
        /// two to the power of its depth from; for the others, a depth.
        public var limit: Int {
            switch self {
            case .squareBrackets: NestingScan.squareBracketBudget
            case .angleBrackets: NestingScan.angleBracketDepth
            case .conditionalCompilation: NestingScan.conditionalDepth
            case .interpolation: NestingScan.interpolationDepth
            case .conditionalOperators: NestingScan.ternaryDepth
            case .prefixKeywords: NestingScan.prefixKeywordDepth
            case .functionTypes: NestingScan.functionTypeDepth
            }
        }
    }

    /// Why a source wasn't read: what was measured and the limit it went
    /// past, or the line that a compiler can read otherwise than the
    /// parser. The description says what to change, for a finding.
    ///
    /// Later releases may add cases, so a `switch` over them needs a
    /// `default`.
    public enum Refusal: Error, Sendable, Equatable, CustomStringConvertible {
        /// `shape` goes past `limit` at `line`, found before parsing.
        case nestingTooDeep(NestingShape, line: Int, limit: Int)
        /// The source nests past the parser's limit, after which it
        /// leaves the rest of the file unread.
        case nestedPastParserLimit(limit: Int)
        /// The syntax tree is `depth` levels deep, past `limit`.
        case syntaxTreeTooDeep(depth: Int, limit: Int)
        /// The parse didn't finish within `limit`.
        case timedOut(limit: Duration)
        /// An earlier parse ran out of time and still runs, so no other
        /// starts until it ends.
        case earlierParseStillRunning
        /// A bare-slash regex literal (`/…/`) at `line`, or an extended one
        /// (`#/…/#`) in a string's interpolation, is followed on its line,
        /// from its start, by `/*`, `"""` or a `#/` that ends the line,
        /// which can open a comment or literal that runs onto later lines,
        /// or by a directive; is inside a multi-line string's
        /// interpolation; or, a bare one, read as code, holds braces that
        /// don't nest, or opens a string, comment or literal that the rest
        /// of its line can close.
        case regexFollowedAcrossLines(line: Int)
        /// A raw identifier at `line`, in a string's interpolation, whose
        /// text a compiler that finds the interpolation's end by its own
        /// scan reads as code: it opens a parenthesis, or a `"` or `'` quote,
        /// that it doesn't close, closes a parenthesis it didn't open, starts
        /// a comment or a raw or multi-line string, or holds a backslash,
        /// which the lexer rejects in a raw identifier too.
        case rawIdentifierReadAsCode(line: Int)

        /// What happened, and what an author can change.
        public var description: String {
            switch self {
            case .nestingTooDeep(.squareBrackets, let line, _):
                """
                Line \(line) nests `[` too deeply, or too often, for the Swift parser to read in \
                bounded time. Split the nested arrays into named constants.
                """
            case .nestingTooDeep(let shape, let line, let limit):
                """
                Line \(line) goes past \(limit) \(shape), more than the Swift parser reads safely. \
                Split the construct.
                """
            case .nestedPastParserLimit(let limit):
                """
                The file nests brackets, braces or declarations more than \(limit) levels deep, \
                past what the Swift parser reads, so the rest of it would be lost. Split the nesting.
                """
            case .syntaxTreeTooDeep(let depth, let limit):
                """
                The file's syntax tree is \(depth) levels deep, past the \(limit) that rules read \
                safely. Break up its longest expression.
                """
            case .timedOut(let limit):
                """
                The Swift parser didn't finish within \(limit.components.seconds) s, so the file \
                wasn't read.
                """
            case .earlierParseStillRunning:
                """
                An earlier file's parse ran out of time and still runs, so this file wasn't read.
                """
            case .regexFollowedAcrossLines(let line):
                """
                Line \(line) has a `/…/` literal, or a `#/…/#` one in an interpolation, and, after its start, \
                `/*`, `\"\"\"` or a `#/` that ends the line, which can open a comment or literal that runs onto \
                later lines, or a directive; or one \
                that, read as code, holds braces that don't nest, or opens a string, comment or literal that the \
                rest of its line can close; or one inside a multi-line string's interpolation; so the lines after \
                it can't be read reliably. Put the comment, literal, directive or `/…/` on a line of its own, or \
                the regex literal outside the string.
                """
            case .rawIdentifierReadAsCode(let line):
                """
                Line \(line) has a raw identifier in a string's interpolation whose text a compiler, finding the \
                interpolation's end, reads as code: it opens a parenthesis, or a `\"` or `'` quote, that it doesn't \
                close, closes a parenthesis it didn't open, starts a comment or a raw or multi-line string, or holds a \
                backslash, so the lines after it can't be read reliably. Rename it, or move it out of the string.
                """
            }
        }
    }
}
