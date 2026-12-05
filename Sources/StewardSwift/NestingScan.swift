/// A scan of a source's bytes, before the parser sees them, for the shapes
/// that swift-syntax's parser can't read within bounded stack, memory or
/// time, whatever the stack it runs on (measured with swift-syntax 604):
///
/// - Nested `[` that open array literals or array types take time that
///   doubles with each level, in every build configuration: 26 levels take
///   seconds, 40 would take days. The cost adds up over a file, so it's
///   budgeted per file, at about two to the power of each `[`'s depth.
/// - Generic arguments (`A<A<…`, and comparisons the parser tries as
///   generic arguments), `#if` blocks and string interpolations recurse
///   without the parser's nesting limit: a few thousand levels overflow
///   even a 64 MiB stack, and 100,000 interpolations exhaust memory. A
///   `<` is counted at its level of brackets, as the shapes below are.
/// - So do shapes with no closing token of their own: `? :` operators
///   nested in the middle operand (`a ? b ? … : … : …`), keywords that
///   wrap what follows (`try await …`, `if if …`, `else if` chains),
///   `let` and `var` in a pattern, and function types nested to the right
///   (`(A) -> (A) -> …`). Each is counted until what ends it, and goes on
///   into a bracket opened inside it, since the parser's frames for it are
///   still on the stack (`NestingScanner`'s `RecursionCounts`). The
///   bracket's close takes them, and `<`, back to its opening's, up to
///   2,048 in a file in each pass (`takeBackBudget`).
///
/// The scan reads the source twice. The first pass follows comments and
/// string literals, so brackets in them don't count. It isn't a lexer,
/// though, and a regex literal holding a quote can put it out of step
/// with the parser for the rest of a line. So a second pass counts the
/// shapes that crash or exhaust memory (all but `[`) without telling code
/// from literals, interpolations by the parentheses that close them. It
/// skips only a line that starts with `//`, or with a `/* */` that closes
/// on it, which the parser reads as code nowhere. A shape past its limit
/// in either pass is an excess.
///
/// The scan stops accidents, not an author who means it. A line that puts
/// the first pass out of step (`let r = #/ /* /#`, a regex literal to the
/// parser and an unterminated comment to the scan) blinds it, and comments
/// can then close what the parser keeps open in the second, so two lines
/// can still crash or exhaust a run. `SwiftFile`'s time limit is the
/// backstop for time; for stack and memory, nothing contains an overflow,
/// so what the scan misses ends the run (SECURITY.md).
///
/// It can also refuse honest source, rarely: 513 comparisons at one level
/// of brackets with no `{`, `}`, `;` or assignment between them there,
/// or in brackets inside it once a file's closes have taken back 2,048
/// comparisons and other shapes, and so 513 keywords, as 257 lines of
/// `#expect(try await f())` hold; or a run of regex literals holding an
/// unescaped `[`, each of which the first pass counts as left open; and,
/// in the counters, an `else if` chain of more than 511 branches, a tuple
/// of more than 512 function types, or, in the second pass, prose in a
/// literal or a block comment that follows an unfinished `if` and holds
/// more than 512 of the words they count.
struct NestingScan {
    /// A shape the scan found nested too deeply, and the line where it
    /// went past its limit (`Shape` says what each one is).
    struct Excess: Sendable, Hashable {
        var shape: Shape
        var line: Int
    }

    typealias Shape = SwiftFile.NestingShape

    /// Each `[` costs two to the power of its depth, so a run of 21 nested
    /// ones uses the budget up: about 0.4 s of parsing in a release build,
    /// and 12 s in a debug one. A 1 MB file of ordinary code costs a few
    /// hundred thousand.
    static let squareBracketBudget = 1 << 22
    /// Far from the depth that overflows the parser's stack (thousands)
    /// and from what real code writes (a few). Not from slow, though: in
    /// an expression, generic arguments parse in quadratic time or worse,
    /// up to tens of seconds at 512 levels in a debug build. The time limit
    /// refuses such a file, and `ParseGate` the run's parses after it.
    static let angleBracketDepth = 512
    static let conditionalDepth = 512
    static let interpolationDepth = 512
    static let ternaryDepth = 512
    static let prefixKeywordDepth = 512
    static let functionTypeDepth = 512

    /// The first shape that goes past its limit in `source`, if one does.
    static func firstExcess(in source: String) -> Excess? {
        let bytes = Array(source.utf8)
        var followingLiterals = NestingScanner(bytes: bytes, followsLiterals: true)
        var bare = NestingScanner(bytes: bytes, followsLiterals: false)
        return followingLiterals.run() ?? bare.run()
    }
}

/// The scan's state: where it is, what it's inside, and how deep each
/// counted shape is.
struct NestingScanner {
    private enum Context {
        /// Code at the top level, or inside an interpolation, which ends at
        /// the `)` that balances its `\(`.
        case code(openParentheses: Int, isInterpolation: Bool)
        /// A string literal, with the number of `#` around it.
        case string(hashes: Int, isMultiline: Bool)
    }

    let bytes: [UInt8]
    /// Whether comments and string literals are told from code. When they
    /// aren't, `[` isn't counted: a string such as `"["` would add up.
    let followsLiterals: Bool
    var index = 0
    private var line = 1
    /// Whether only spaces and tabs come before the cursor on its line.
    private(set) var isAtStartOfLine = true
    private var contexts: [Context] = [.code(openParentheses: 0, isInterpolation: false)]
    private var interpolations = 0
    private var squareBrackets = 0
    private var squareBracketCost = 0
    private var conditionals = 0
    /// The counts of the shapes with no closing token, and those at the
    /// opening of each bracket still open, innermost last.
    var counts = RecursionCounts()
    var bases: [RecursionCounts] = []
    /// Where in `bases` the `{` and interpolation levels are, innermost last.
    var blockLevels: [Int] = []
    /// The shapes closes have taken back so far (`takeBackBudget`).
    var takenBack = 0
    /// The last token, but space and comments, and the one before it.
    var lastToken: LastToken?
    var tokenBefore: LastToken?
    /// Whether a line end that can end a statement came last, with only
    /// space and comments since.
    var followsLineEnd = false
    /// Whether a statement's block closed last, and whether a line end has
    /// come since, with only space and comments.
    var followsBlock = false
    var followsBlockLine = false
    /// What came after the last `}`, for a trailing closure's label.
    var blockLabel = BlockLabel.none
    /// Whether a `{` that took a pending mark, maybe a closure's, closed last.
    var closedMayBeTrailingClosure = false
    /// Whether a line end can end a statement, as judged before a `//`
    /// comment that the pass reading comments as code is in.
    var lineCommentEndsStatement: Bool?
    /// Where a search for a curly-quoted string's end last found none.
    var unclosedCurlyQuotesEnd = 0
    /// Where the last number read ended in a fraction with no exponent.
    var fractionEnd = -1

    init(bytes: [UInt8], followsLiterals: Bool) {
        self.bytes = bytes
        self.followsLiterals = followsLiterals
    }

    // An imperative loop: a cursor over bytes whose next step depends on
    // what it's inside, which combinators would obscure.
    mutating func run() -> NestingScan.Excess? {
        while index < bytes.count {
            let excess: NestingScan.Shape?
            switch contexts.last {
            case .string(let hashes, let isMultiline):
                excess = scanString(hashes: hashes, isMultiline: isMultiline)
            case .code(let openParentheses, let isInterpolation):
                excess = scanCode(openParentheses: openParentheses, isInterpolation: isInterpolation)
            case nil:
                excess = nil
                contexts = [.code(openParentheses: 0, isInterpolation: false)]
            }
            if let excess {
                return NestingScan.Excess(shape: excess, line: line)
            }
        }
        return nil
    }

    func byte(at offset: Int) -> UInt8? {
        bytes.indices.contains(index + offset) ? bytes[index + offset] : nil
    }

    mutating func advance(by count: Int = 1) {
        let end = Swift.min(index + count, bytes.count)
        bytes[index..<end].forEach { byte in
            if byte == UInt8(ascii: "\n") {
                line += 1
                isAtStartOfLine = true
            } else if byte != UInt8(ascii: " ") && byte != UInt8(ascii: "\t") {
                isAtStartOfLine = false
            }
        }
        index = end
    }

    // MARK: Code

    private mutating func scanCode(openParentheses: Int, isInterpolation: Bool) -> NestingScan.Shape? {
        guard let current = byte(at: 0) else { return nil }
        let counted = scanCountedShapes(current)
        if counted.isTaken { return counted.excess }
        switch current {
        case UInt8(ascii: "\""), UInt8(ascii: "#"):
            return scanStringStartOrDirective()
        case UInt8(ascii: "\\"):
            return scanBackslash()
        case UInt8(ascii: "("), UInt8(ascii: ")"):
            scanParenthesis(openParentheses: openParentheses, isInterpolation: isInterpolation)
        case UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "<"), UInt8(ascii: ">"):
            return scanBracket(current)
        case UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: ";"):
            scanBraceOrSemicolon(current)
        case UInt8(ascii: "="):
            scanEquals()
        default:
            advance()
        }
        return nil
    }

    /// A `(` or a `)`, which ends an interpolation when it balances its
    /// `\(`.
    private mutating func scanParenthesis(openParentheses: Int, isInterpolation: Bool) {
        if byte(at: 0) == UInt8(ascii: "(") {
            openLevel(.parenthesis)
            replaceTop(with: .code(openParentheses: openParentheses + 1, isInterpolation: isInterpolation))
        } else if isInterpolation && openParentheses == 0 {
            closeLevel(.interpolation)
            contexts.removeLast()
            interpolations -= 1
        } else {
            closeLevel(.parenthesis)
            let open = Swift.max(0, openParentheses - 1)
            replaceTop(with: .code(openParentheses: open, isInterpolation: isInterpolation))
        }
        advance()
    }

    /// A `[`, `]`, `<` or `>`.
    private mutating func scanBracket(_ bracket: UInt8) -> NestingScan.Shape? {
        switch bracket {
        case UInt8(ascii: "["):
            openLevel(.squareBracket)
            advance()
            return openSquareBracket()
        case UInt8(ascii: "]"):
            closeLevel(.squareBracket)
            squareBrackets = Swift.max(0, squareBrackets - 1)
            advance()
        case UInt8(ascii: "<"):
            return scanLessThan()
        default:
            // `->` and `>=` don't close generic arguments.
            if index == 0 || bytes[index - 1] != UInt8(ascii: "-"), byte(at: 1) != UInt8(ascii: "=") {
                counts.angleBrackets = Swift.max(base.angleBrackets, counts.angleBrackets - 1)
            }
            advance()
        }
        return nil
    }

    private mutating func openSquareBracket() -> NestingScan.Shape? {
        guard followsLiterals else { return nil }
        squareBrackets += 1
        // The budget is spent by depth 22, so the shift never overflows.
        squareBracketCost += 1 << Swift.min(squareBrackets, 62)
        return squareBracketCost > NestingScan.squareBracketBudget ? .squareBrackets : nil
    }

    /// A `\` in code: a string's interpolation when the second pass reads
    /// strings as code, and otherwise text the parser rejects.
    private mutating func scanBackslash() -> NestingScan.Shape? {
        let hashes = bytes[(index + 1)...].prefix { $0 == UInt8(ascii: "#") }.count
        guard byte(at: hashes + 1) == UInt8(ascii: "(") else {
            advance()
            return nil
        }
        advance(by: hashes + 2)
        return openInterpolation()
    }

    private mutating func openInterpolation() -> NestingScan.Shape? {
        openLevel(.interpolation)
        contexts.append(.code(openParentheses: 0, isInterpolation: true))
        interpolations += 1
        return interpolations > NestingScan.interpolationDepth ? .interpolation : nil
    }

    private mutating func scanLessThan() -> NestingScan.Shape? {
        let isDoubled = byte(at: 1) == UInt8(ascii: "<") || byte(at: 1) == UInt8(ascii: "=")
        let isOperator = isDoubled || (index > 0 && bytes[index - 1] == UInt8(ascii: "."))
        advance(by: isDoubled ? 2 : 1)
        guard !isOperator else { return nil }
        counts.angleBrackets += 1
        return counts.angleBrackets > NestingScan.angleBracketDepth ? .angleBrackets : nil
    }

    private mutating func scanEquals() {
        // An assignment ends whatever generic arguments came before it;
        // `==`, `!=`, `<=`, `>=` and the like don't.
        let previous = index > 0 ? bytes[index - 1] : 0
        let isPartOfOperator = byte(at: 1) == UInt8(ascii: "=")
            || [UInt8(ascii: "="), UInt8(ascii: "!"), UInt8(ascii: "<"), UInt8(ascii: ">")].contains(previous)
        if !isPartOfOperator {
            counts.angleBrackets = base.angleBrackets
            endType()
        }
        advance(by: byte(at: 1) == UInt8(ascii: "=") ? 2 : 1)
    }

    mutating func skipLineComment() {
        let end = bytes[index...].firstIndex { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") } ?? bytes.count
        advance(by: end - index)
    }

    // An imperative loop: block comments nest, so the end depends on a
    // count kept while scanning.
    mutating func skipBlockComment() {
        var depth = 0
        repeat {
            if byte(at: 0) == UInt8(ascii: "/") && byte(at: 1) == UInt8(ascii: "*") {
                depth += 1
                advance(by: 2)
            } else if byte(at: 0) == UInt8(ascii: "*") && byte(at: 1) == UInt8(ascii: "/") {
                depth -= 1
                advance(by: 2)
            } else {
                advance()
            }
        } while depth > 0 && index < bytes.count
    }

    /// A string literal's opening quotes, raw or not, or a `#if` or
    /// `#endif`; any other `#` is skipped.
    ///
    /// The first pass counts `#if` wherever it stands in code: the parser
    /// reads one after a comment, a semicolon, a form feed or a lone `\r`
    /// as well as at the start of a line. The second pass, which reads
    /// strings as code, counts only one that starts a line, or a string
    /// such as `"#if DEBUG"` would add up.
    private mutating func scanStringStartOrDirective() -> NestingScan.Shape? {
        let hashes = bytes[index...].prefix { $0 == UInt8(ascii: "#") }.count
        if followsLiterals, byte(at: hashes) == UInt8(ascii: "\"") {
            let isMultiline = byte(at: hashes + 1) == UInt8(ascii: "\"") && byte(at: hashes + 2) == UInt8(ascii: "\"")
            advance(by: hashes + (isMultiline ? 3 : 1))
            contexts.append(.string(hashes: hashes, isMultiline: isMultiline))
            return nil
        }
        if hashes == 1, followsLiterals || isAtStartOfLine {
            if matchesWord("if", at: 1) {
                conditionals += 1
                advance(by: 3)
                return conditionals > NestingScan.conditionalDepth ? .conditionalCompilation : nil
            }
            if matchesWord("endif", at: 1) {
                conditionals = Swift.max(0, conditionals - 1)
                advance(by: 6)
                return nil
            }
        }
        advance(by: Swift.max(1, hashes))
        return nil
    }

    /// Whether `word` is at `offset` from the cursor, followed by something
    /// that can't continue an identifier.
    func matchesWord(_ word: String, at offset: Int) -> Bool {
        let start = index + offset
        let end = start + word.utf8.count
        guard start >= 0, end <= bytes.count, bytes[start..<end].elementsEqual(word.utf8) else { return false }
        return end == bytes.count || !bytes[end].continuesWord
    }

    private mutating func replaceTop(with context: Context) {
        contexts[contexts.count - 1] = context
    }

    // MARK: Strings

    private mutating func scanString(hashes: Int, isMultiline: Bool) -> NestingScan.Shape? {
        guard let current = byte(at: 0) else { return nil }
        switch current {
        case UInt8(ascii: "\\") where (0..<hashes).allSatisfy({ byte(at: 1 + $0) == UInt8(ascii: "#") }):
            if byte(at: hashes + 1) == UInt8(ascii: "(") {
                advance(by: hashes + 2)
                return openInterpolation()
            }
            // A `\` leaves a line end after it, which ends a single-line string, as the lexer does.
            advance(by: hashes + ([UInt8(ascii: "\n"), UInt8(ascii: "\r")].contains(byte(at: hashes + 1) ?? 0) ? 1 : 2))
        case UInt8(ascii: "\"") where closesString(hashes: hashes, isMultiline: isMultiline):
            advance(by: (isMultiline ? 3 : 1) + hashes)
            contexts.removeLast()
            lastToken = .other(UInt8(ascii: "\""))
        case UInt8(ascii: "\n") where !isMultiline, UInt8(ascii: "\r") where !isMultiline:
            // A single-line string ends at a line feed or a carriage return, escaped or not, as the lexer ends it.
            contexts.removeLast()
        default:
            advance()
        }
        return nil
    }

    private func closesString(hashes: Int, isMultiline: Bool) -> Bool {
        let quotes = isMultiline ? 3 : 1
        return (0..<quotes).allSatisfy { byte(at: $0) == UInt8(ascii: "\"") }
            && (0..<hashes).allSatisfy { byte(at: quotes + $0) == UInt8(ascii: "#") }
    }
}
