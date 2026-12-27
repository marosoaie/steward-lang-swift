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
