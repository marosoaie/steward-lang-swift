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
/// such a call. Its code runs from the line after its directive to the
/// next clause's directive or the `#endif`; the directive's line itself
/// is always parsed. The parser and a compiler can still read such a
/// clause differently, so a clause left out is reported as a skip.
enum VersionClauses {
    /// A clause that counts, and holds errors in its code.
    struct Block {
        /// The clause.
        let clause: IfConfigClauseSyntax
        /// Where its code starts: at its first token, after any trivia.
        let start: AbsolutePosition
        /// Where its code ends: at the next clause's directive, or the `#endif`.
        let end: AbsolutePosition
    }

    /// The functions whose calls in a condition name a compiler's version.
    static let versionCalls: Set<String> = ["compiler", "swift", "_compiler_version"]

    /// The blocks that hold `syntax`'s errors, outermost and in source
    /// order, when every error is in the code of a clause that counts; nil
    /// when one is anywhere else, a directive's line included.
    static func holdingEveryError(in syntax: some SyntaxProtocol, lines: SourceLines) -> [Block]? {
        guard syntax.hasError else { return [] }
        var blocks: [Block] = []
        var pending = [Syntax(syntax)]
        // Imperative: the stack is the walk's state, it never recurses, and
        // it stops at the first error outside such a clause. It walks only
        // the parts that hold an error.
        while let node = pending.popLast() {
            let erring = node.children(viewMode: .all).filter(\.hasError)
            // An unexpected node, or a token, missing or with a lexical
            // error, is the error itself.
            if node.is(UnexpectedNodesSyntax.self) || erring.isEmpty { return nil }
            // Only an `#if` that stands as a statement or a member is read
            // past. Elsewhere, as in a postfix chain or a declaration's
            // attributes, leaving its code out would change what is around
            // it: the chain, or what the declaration's comment and lines are.
            guard
                let declaration = node.as(IfConfigDeclSyntax.self),
                declaration.parent?.is(CodeBlockItemSyntax.self) == true
                || declaration.parent?.is(MemberBlockItemSyntax.self) == true
            else {
                pending.append(contentsOf: erring)
                continue
            }
            let clauses = Array(declaration.clauses)
            var versioned = false
            for (index, clause) in clauses.enumerated() {
                versioned = versioned || callsVersion(clause.condition)
                let next = clauses.indices.contains(index + 1) ? clauses[index + 1] : nil
                let end = next?.poundKeyword.positionAfterSkippingLeadingTrivia
                    ?? declaration.poundEndif.positionAfterSkippingLeadingTrivia
                // What the parser couldn't fit in a clause sits before the
                // next directive, or the `#endif`: still that clause's code.
                let trailing: Syntax? = if let next {
                    next.unexpectedBeforePoundKeyword.map(Syntax.init)
                } else {
                    declaration.unexpectedBetweenClausesAndPoundEndif.map(Syntax.init)
                }
                let leading = clause.unexpectedBeforePoundKeyword?.id
                let parts = clause.children(viewMode: .all).filter { $0.id != leading } + [trailing].compactMap(\.self)
                guard versioned else {
                    pending.append(contentsOf: parts.filter(\.hasError))
                    continue
                }
                let directiveLine = Self.directiveLine(of: clause, lines: lines)
                let code = parts.filter { lines.line(of: $0) > directiveLine }
                if code.contains(where: \.hasError), let start = code.map(\.positionAfterSkippingLeadingTrivia).min() {
                    blocks.append(Block(clause: clause, start: start, end: end))
                }
                pending.append(contentsOf: parts.filter { $0.hasError && lines.line(of: $0) <= directiveLine })
            }
            // What comes before the `#if` is no clause's code.
            pending.append(contentsOf: [
                declaration.unexpectedBeforeClauses.map(Syntax.init),
                clauses.first?.unexpectedBeforePoundKeyword.map(Syntax.init),
                Syntax(declaration.poundEndif),
                declaration.unexpectedAfterPoundEndif.map(Syntax.init),
            ].compactMap(\.self).filter(\.hasError))
        }
        return blocks.sorted { $0.clause.position < $1.clause.position }
    }

    /// Whether each directive in `blocks`' code, wherever it stands on its
    /// line, as a compiler skipping a block reads them, is one the tree
    /// holds as a directive. One the parser read past, in text it couldn't
    /// place or a literal it ran on, ends the block elsewhere for such a
    /// compiler. One in a comment or a string doesn't, but the parser may
    /// be out of step on which those are, so a directive's name there
    /// counts too.
    static func directivesAreOwn(_ blocks: [Block], in syntax: some SyntaxProtocol, source: String) -> Bool {
        let bytes = Array(source.utf8)
        let own = Set(syntax.tokens(viewMode: .sourceAccurate).compactMap { token -> Int? in
            switch token.tokenKind {
            case .poundIf, .poundElseif, .poundElse, .poundEndif:
                let isOwn = token.parent?.is(IfConfigClauseSyntax.self) == true
                    || token.parent?.is(IfConfigDeclSyntax.self) == true
                return isOwn ? token.positionAfterSkippingLeadingTrivia.utf8Offset : nil
            default:
                return nil
            }
        })
        return blocks.allSatisfy { block in
            let end = Swift.min(block.end.utf8Offset, bytes.count)
            return bytes[Swift.min(block.start.utf8Offset, end)..<end].indices.allSatisfy { index in
                bytes[index] != UInt8(ascii: "#") || !RegexLines.isDirective(bytes[(index + 1)...])
                    || own.contains(index)
            }
        }
    }

    /// Whether a token among `tokens`, a tree's, is one the lexer couldn't
    /// read, or a delimiter of a string or a regex literal outside an
    /// error-free literal of its own kind: a compiler skipping a block
    /// finds where such a literal ends by a scan of its own.
    static func holdsBrokenLiteral(_ tokens: [TokenSyntax]) -> Bool {
        tokens.contains { token in
            if token.tokenDiagnostic?.severity == .error { return true }
            switch token.tokenKind {
            case .stringQuote, .multilineStringQuote, .singleQuote, .rawStringPoundDelimiter:
                // A raw string's interpolation, as in `\#(`, holds pounds
                // of its own.
                if let segment = token.parent?.as(ExpressionSegmentSyntax.self) { return segment.hasError }
                let literal = token.parent?.as(StringLiteralExprSyntax.self).map(Syntax.init)
                    ?? token.parent?.as(SimpleStringLiteralExprSyntax.self).map(Syntax.init)
                return literal?.hasError ?? true
            case .regexSlash, .regexPoundDelimiter, .regexLiteralPattern:
                return token.parent?.as(RegexLiteralExprSyntax.self)?.hasError ?? true
            default:
                return false
            }
        }
    }

    /// `source` with the code of `blocks` blanked: each of its bytes but a
    /// line feed becomes a space, so every line keeps its number, every
    /// other byte its offset, and the clauses are empty. The trivia around
    /// a directive, such as a comment that starts on its line, is kept.
    static func blanking(_ blocks: [Block], in source: String) -> String {
        let lineFeed = UInt8(ascii: "\n")
        // Imperative: the bytes are rewritten in place, a block at a time.
        var bytes = Array(source.utf8)
        for block in blocks {
            let start = Swift.min(block.start.utf8Offset, bytes.count)
            let end = Swift.min(block.end.utf8Offset, bytes.count)
            for index in start..<Swift.max(start, end) where bytes[index] != lineFeed {
                bytes[index] = UInt8(ascii: " ")
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Whether `condition` calls one of `versionCalls`.
    static func callsVersion(_ condition: ExprSyntax?) -> Bool {
        condition?.preorder().contains { node in
            node.as(FunctionCallExprSyntax.self)?.calledExpression.as(DeclReferenceExprSyntax.self)
                .map { versionCalls.contains($0.baseName.unescapedText) } == true
        } == true
    }

    /// The last line of `clause`'s directive: its `#if` or `#elseif` and
    /// condition, or its `#else`.
    private static func directiveLine(of clause: IfConfigClauseSyntax, lines: SourceLines) -> Int {
        let directive = clause.condition.map(Syntax.init) ?? Syntax(clause.poundKeyword)
        return lines.line(atUTF8Offset: Swift.max(0, directive.endPositionBeforeTrailingTrivia.utf8Offset - 1))
    }
}
