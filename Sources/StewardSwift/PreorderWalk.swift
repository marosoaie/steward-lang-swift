import SwiftSyntax

/// A depth-first walk over a syntax tree that keeps its own stack, so a
/// tree of any depth is walked in constant call depth.
struct PreorderWalk: Sequence, IteratorProtocol {
    private var pending: [Syntax]
    private let descend: (Syntax) -> Bool

    init(root: Syntax, descend: @escaping (Syntax) -> Bool) {
        pending = [root]
        self.descend = descend
    }

    mutating func next() -> Syntax? {
        guard let node = pending.popLast() else { return nil }
        if descend(node) {
            // Reversed, so that the first child is popped first.
            pending.append(contentsOf: node.children(viewMode: .sourceAccurate).reversed())
        }
        return node
    }
}
