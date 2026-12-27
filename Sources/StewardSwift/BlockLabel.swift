/// What the scan has read since a block's `}`, for a trailing closure's
/// label: one name, its pieces glued, which a `:` then follows.
enum BlockLabel {
    case none
    /// A `}`, with only space and comments since.
    case afterBlock
    /// A `}`, then one name, which ends at `end`.
    case name(end: Int)
}
