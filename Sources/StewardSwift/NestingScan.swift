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
