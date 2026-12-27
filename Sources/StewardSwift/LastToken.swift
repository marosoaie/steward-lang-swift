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
