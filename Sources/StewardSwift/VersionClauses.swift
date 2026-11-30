import SwiftSyntax

/// The `#if` clauses whose code a compiler parses only at the version
/// their condition names, and the syntax errors such a clause may hold.
///
/// A compiler leaves an inactive clause unparsed when the last condition
/// it evaluated calls `compiler`, `swift` or `_compiler_version`: the
/// clause's own, before an active clause, or the active clause's, after
/// it. So a file that builds can hold code for a later compiler, which
/// this package's parser reads as syntax errors. A clause counts here when
/// its own condition, or an earlier clause's in the same `#if`, holds
/// such a call: wherever the compiler parses one of those clauses after
/// all, an error in it fails the build.
enum VersionClauses {
    /// The functions whose calls in a condition name a compiler's version.
    static let versionCalls: Set<String> = ["compiler", "swift", "_compiler_version"]

    /// The clauses that hold `syntax`'s errors, outermost and in source
    /// order, when every error is in the code of a clause that counts; nil
    /// when one is anywhere else, such as in a condition.
    static func holdingEveryError(in syntax: some SyntaxProtocol) -> [IfConfigClauseSyntax]? {
        var clauses: [IfConfigClauseSyntax] = []
        var pending = [Syntax(syntax)]
        // Imperative: the stack is the walk's state, it never recurses, and
        // it stops at the first error outside such a clause. It walks only
        // the parts that hold an error.
        while let node = pending.popLast() {
            if node.is(UnexpectedNodesSyntax.self) || node.as(TokenSyntax.self)?.presence == .missing {
                return nil
            }
            guard let list = node.as(IfConfigClauseListSyntax.self) else {
                pending.append(contentsOf: node.children(viewMode: .all).filter(\.hasError))
                continue
            }
            var versioned = false
            for clause in list {
                versioned = versioned || callsVersion(clause.condition)
                let erring = clause.children(viewMode: .all).filter(\.hasError)
                guard versioned else {
                    pending.append(contentsOf: erring)
                    continue
                }
                // The clause's code is what follows its condition, or its
                // `#else`.
                let codeStart = clause.condition?.endPosition ?? clause.poundKeyword.endPosition
                if erring.contains(where: { $0.position >= codeStart }) {
                    clauses.append(clause)
                }
                pending.append(contentsOf: erring.filter { $0.position < codeStart })
            }
        }
        return clauses.sorted { $0.position < $1.position }
    }

    /// Whether `condition` calls one of `versionCalls`.
    static func callsVersion(_ condition: ExprSyntax?) -> Bool {
        condition?.preorder().contains { node in
            node.as(FunctionCallExprSyntax.self)?.calledExpression.as(DeclReferenceExprSyntax.self)
                .map { versionCalls.contains($0.baseName.text) } == true
        } == true
    }
}
