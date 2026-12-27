import Dispatch
import Foundation
import Synchronization
@testable import StewardSwift

/// A recursive walk as a rule might write one: swift-syntax's own
/// `SyntaxAnyVisitor`, which recurses once per level. A class, because
/// swift-syntax's visitors are.
final class NodeCounter: SyntaxAnyVisitor {
    private(set) var nodes = 0

    override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
        nodes += 1
        return .visitChildren
    }

    static func count(_ tree: some SyntaxProtocol) -> Int {
        let counter = NodeCounter(viewMode: .sourceAccurate)
        counter.walk(tree)
        return counter.nodes
    }
}
