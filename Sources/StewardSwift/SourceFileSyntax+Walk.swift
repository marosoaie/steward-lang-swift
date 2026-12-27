import SwiftSyntax

extension SourceFileSyntax {
    /// The file's top level, in source order: its item lists and their
    /// items, through any `#if`, and what each item holds, without going
    /// into a declaration, a statement or an expression.
    var topLevel: PreorderWalk {
        preorder { node in
            node.is(SourceFileSyntax.self) || node.is(CodeBlockItemListSyntax.self)
                || node.is(CodeBlockItemSyntax.self) || node.is(IfConfigDeclSyntax.self)
                || node.is(IfConfigClauseListSyntax.self) || node.is(IfConfigClauseSyntax.self)
        }
    }
}
