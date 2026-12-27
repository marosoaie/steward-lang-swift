import SwiftSyntax

extension TokenSyntax {
    /// The token's text, without backticks if it's an escaped identifier.
    var unescapedText: String {
        identifier?.name ?? text
    }

    /// Whether the token joins the parts of a qualified name: the dot of a
    /// member type, such as `Combine.Published`, of a metatype, such as
    /// `Int.Type`, or of an import path, such as `Foundation.Data`, or a
    /// module selector's `::`, such as `Swift::Int`. A member access's dot,
    /// as in `.long`, isn't one.
    var isQualifier: Bool {
        let isDot = parent?.as(MemberTypeSyntax.self)?.period.id == id
            || parent?.as(MetatypeTypeSyntax.self)?.period.id == id
            || parent?.as(ImportPathComponentSyntax.self)?.trailingPeriod?.id == id
        #if canImport(SwiftSyntax603)
        // Module selectors came with swift-syntax 603; 602 has no `::`.
        return isDot || parent?.as(ModuleSelectorSyntax.self)?.colonColon.id == id
        #else
        return isDot
        #endif
    }
}
