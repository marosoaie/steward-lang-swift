import SwiftSyntax

extension Syntax {
    /// SwiftSyntax also uses a function declaration for the signature
    /// inside `@abi`, which names the symbol of the annotated declaration.
    var declaredFunction: FunctionDeclSyntax? {
        guard
            let function = self.as(FunctionDeclSyntax.self),
            parent?.is(ABIAttributeArgumentsSyntax.self) != true
        else { return nil }
        return function
    }
}
