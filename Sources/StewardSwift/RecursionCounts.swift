/// The counts of the shapes the parser reads by recursing, at one level of
/// brackets (see `NestingScan`): those with no closing token of their own,
/// and `<`, whose `>` needn't come.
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
    /// `<` that can open generic arguments, still open.
    var angleBrackets = 0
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
    /// The bracket this level opened with: a `)` or a `]` closes the level
    /// only when it's its own kind.
    var bracket: Bracket?

    /// Whether the bracket this level opened with is a `(` or a `[`, whose
    /// elements a comma ends.
    var listsElements: Bool {
        bracket == .parenthesis || bracket == .squareBracket
    }

    /// A bracket that opens a level.
    enum Bracket {
        case parenthesis, squareBracket, brace
        /// A string's interpolation, from its `\(` to the `)` that balances it.
        case interpolation
    }
}
