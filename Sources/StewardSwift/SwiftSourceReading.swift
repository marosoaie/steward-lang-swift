import Steward
import SwiftSyntax

/// What `Rule.swiftSource` does with one changed file.
struct SwiftSourceReading: Sendable {
    var rule: String
    var scope: SwiftSourceScope
    var skipKind: Finding.Kind
    var gate: ParseGate
    /// The time the reading of a file gets; nil for `SwiftFile`'s, which
    /// grows with the file.
    var timeLimit: Duration?
    var check: @Sendable (SwiftFile, Log) throws -> [Finding]
    /// Reads a file within the time limit: `read(_:_:scope:)`, or in a test
    /// one that takes as long as the test needs.
    var read: @Sendable (_ source: String, _ changed: ChangedFile, _ scope: SwiftSourceScope) -> Read = {
        SwiftSourceReading.read($0, $1, scope: $2)
    }

    init(
        rule: String,
        scope: SwiftSourceScope,
        skipKind: Finding.Kind,
        gate: ParseGate,
        timeLimit: Duration? = nil,
        check: @escaping @Sendable (SwiftFile, Log) throws -> [Finding],
    ) {
        self.rule = rule
        self.scope = scope
        self.skipKind = skipKind
        self.gate = gate
        self.timeLimit = timeLimit
        self.check = check
    }

    /// A file as the reading leaves it, within the time limit. A file read
    /// comes with the lines of the `#if` clauses whose syntax errors it was
    /// read past (`VersionClauses`).
    enum Read: Sendable {
        case refused(SwiftFile.Refusal)
        case damaged
        case read(SwiftFile, ScopedFindings, versionClauseLines: [Int])
    }

    /// A file as the check leaves it.
    private enum Checked: Sendable {
        case refused(SwiftFile.Refusal)
        case damaged
        case threw(any Error)
        case checked([Finding], versionClauseLines: [Int])
    }

    func findings(for changed: ChangedFile, log: Log) async throws -> [Finding] {
        // First, so that the log of a run that dies here names the rule
        // and the file: rules run one after another.
        log.write("\(rule): checking \(changed.path)")
        let source = String(decoding: changed.contents, as: UTF8.self)
        if let excess = NestingScan.firstExcess(in: source) {
            return [refused(changed.path, .nestingTooDeep(excess.shape, line: excess.line, limit: excess.shape.limit))]
        }
        guard gate.isOpen else {
            return [refused(changed.path, .earlierParseStillRunning)]
        }
        let limit = timeLimit ?? SwiftFile.timeLimit(forUTF8Count: source.utf8.count)
        let checked = await LargeStack.value(timeLimit: limit, gate: gate) { [read, scope] in
            read(source, changed, scope)
        } then: { [check] read in
            Self.check(read, with: check, log: log)
        }
        switch checked ?? .refused(.timedOut(limit: limit)) {
        case .refused(let refusal):
            return [refused(changed.path, refusal)]
        case .damaged:
            log.write("\(rule): skipped \(changed.path), with syntax errors")
            return [.skipped(changed.path, "with syntax errors", by: rule, as: skipKind)]
        case .threw(let error):
            throw error
        case .checked(let findings, let lines):
            if !lines.isEmpty {
                log.write("""
                    \(rule): read \(changed.path) past syntax errors in `#if` blocks for another compiler, \
                    at line\(lines.count == 1 ? "" : "s") \(lines.map(String.init).joined(separator: ", "))
                    """)
            }
            return lines.map { versionClause(changed.path, line: $0) } + findings
        }
    }

    /// The file `source` holds, read with `parse` and indexed for `scope`,
    /// within the time limit.
    static func read(
        _ source: String,
        _ changed: ChangedFile,
        scope: SwiftSourceScope,
        parse: (_ source: String, _ path: String) -> Result<SwiftFile, SwiftFile.Refusal> = SwiftFile.parseOnThisThread,
    ) -> Read {
        switch parse(source, changed.path) {
        case .failure(let refusal):
            return .refused(refusal)
        case .success(let file) where !file.syntax.hasError:
            return .read(file, ScopedFindings(file: file, changed: changed, scope: scope), versionClauseLines: [])
        case .success(let file):
            // Errors only in code a later compiler reads don't keep the
            // rest of the file from the check: that code is blanked, and
            // the file read again, with every line where it was.
            let lines = file.sourceLines
            guard let clauses = VersionClauses.holdingEveryError(in: file.syntax, lines: lines) else { return .damaged }
            // What a compiler reads as a `/…/` literal there could end the
            // block elsewhere than the parser does.
            let tokens = Array(file.syntax.tokens(viewMode: .sourceAccurate))
            if let line = RegexLines.firstOpenerAfterSlash(in: clauses, tokens: tokens, source: source, lines: lines) {
                return .refused(.regexFollowedAcrossLines(line: line))
            }
            // A block whose directives the parser read past, in text it ran
            // on, ends elsewhere for a compiler skipping it, and so may one
            // with a literal the parser couldn't read, or a lexeme the
            // lexer couldn't: such a compiler finds where a string or a
            // regex ends by a scan of its own.
            guard
                VersionClauses.directivesAreOwn(clauses, in: file.syntax, source: source),
                !VersionClauses.holdsBrokenLiteral(tokens)
            else { return .damaged }
            switch parse(VersionClauses.blanking(clauses, in: source), changed.path) {
            case .failure(let refusal):
                // A refusal fails the rule, whichever reading it comes from.
                return .refused(refusal)
            case .success(let rest) where rest.syntax.hasError:
                return .damaged
            case .success(let rest):
                return .read(
                    rest,
                    ScopedFindings(file: rest, changed: changed, scope: scope),
                    versionClauseLines: clauses.map { lines.line(of: $0.clause.poundKeyword) },
                )
            }
        }
    }

    /// What `check` finds in a file it read, and the scope keeps, with no
    /// time limit.
    private static func check(
        _ read: Read,
        with check: @Sendable (SwiftFile, Log) throws -> [Finding],
        log: Log,
    ) -> Checked {
        switch read {
        case .refused(let refusal):
            return .refused(refusal)
        case .damaged:
            return .damaged
        case .read(let file, let scoped, let lines):
            do {
                return .checked(scoped.kept(try check(file, log)), versionClauseLines: lines)
            } catch {
                return .threw(error)
            }
        }
    }

    /// The skip of an `#if` block with syntax errors whose condition names a
    /// compiler version, at its line, of the rule's skip kind: the rest of
    /// the file is checked, and code in the block isn't. The parser and a
    /// compiler can read such a block differently, so a compiler may build
    /// code the rule leaves out.
    private func versionClause(_ path: String, line: Int) -> Finding {
        Finding(
            kind: skipKind,
            text: """
                Rule “\(Markdown.escaped(rule))” skipped the `#if` block at line \(line) of \
                \(Markdown.codeSpan(path)), with syntax errors: code in it isn't checked. Its condition names a \
                compiler version, so it may hold code for another compiler.
                """,
            location: Location(path: path, line: line),
        )
    }

    /// The failure for a file `SwiftFile` refused, at the file.
    private func refused(_ path: String, _ refusal: SwiftFile.Refusal) -> Finding {
        .failure(
            "Rule “\(Markdown.escaped(rule))” couldn't read \(Markdown.codeSpan(path)). \(refusal)",
            at: Location(path: path),
        )
    }
}
