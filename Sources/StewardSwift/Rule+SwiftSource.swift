import Steward
import SwiftSyntax

extension Rule {
    /// A rule that checks the Swift source of each file the pull request
    /// creates or changes whose head path matches `pattern`, and keeps the
    /// findings about what changed.
    ///
    /// ```swift
    /// Rule.swiftSource("Async loaders") { file in
    ///     file.functions
    ///         .filter { $0.signature.returnType == "LoadResult" && !$0.signature.isAsync }
    ///         .map { function in
    ///             .failure("\(Markdown.codeSpan(function.name)) returns `LoadResult`, so it's `async`.",
    ///                      at: function.location)
    ///         }
    /// }
    /// ```
    ///
    /// It reads each file as `Rule.changedFiles` does, at the head, with
    /// the same `excluding`, `limit` and `reportingSkipsAs`: a link, a
    /// submodule or a file over `limit` is skipped, a finding of
    /// `skipKind`, a failure unless the rule says otherwise, so that a pull
    /// request can't pass by hiding a file from the rule. Then, for each
    /// file, it writes the log line
    /// "<rule>: checking <path>", so that the log of a run that dies names
    /// the rule and the file it died in, and:
    ///
    /// - Source with syntax errors is skipped too, and `check` isn't
    ///   called: a finding of `skipKind` from `Finding.skipped`, "with
    ///   syntax errors", and the log line
    ///   "<rule>: skipped <path>, with syntax errors". A file the compiler
    ///   builds can have them: one with code for a later compiler inside
    ///   an inactive `#if compiler(>=…)`. When every error is in such a
    ///   block, standing as a statement or a member, the rest of the file
    ///   is checked, and the block is a finding of `skipKind` at its line.
    /// - Source that `SwiftFile` refuses, such as one nested past what the
    ///   parser reads safely, or whose reading runs out of time, is a
    ///   failure whatever `skipKind` is: a file skipped for it would let a
    ///   pull request hide from every rule with one construct.
    /// - Otherwise `check` runs, and `scope` decides which of its findings
    ///   are kept: by default, those in declarations the pull request
    ///   changed. `SwiftSourceScope` says which rules want which scope.
    ///
    /// `check` runs synchronously on a thread of its own with a 64 MiB
    /// stack, after the file is read, so a recursive walk in it, such as a
    /// `SyntaxVisitor` over `file.syntax`, has the stack the tree needs.
    /// The reading has a time limit, and the check has none, as a rule's
    /// check has none in Steward. On that thread, task-local values don't
    /// reach the check: `Task.isCancelled` is false there, and a test's
    /// `#expect` there isn't tied to its test. What `check` throws is the
    /// rule's failure, and no file after it is checked, so a check returns
    /// a finding for a problem in a file and throws only for what should
    /// stop the rule.
    ///
    /// - Parameters:
    ///   - name: Names the rule in the report and the log.
    ///   - pattern: The files to check, by their path at the head.
    ///   - excluded: Files among them not to check.
    ///   - scope: Which of `check`'s findings to keep.
    ///   - limit: The most bytes of a file to read; a larger one is skipped.
    ///   - skipKind: The kind of the finding for a file, or a block of
    ///     one, the rule skips.
    ///   - check: The findings in one file.
    public static func swiftSource(
        _ name: String,
        in pattern: PathPattern = "**/*.swift",
        excluding excluded: PathPattern? = nil,
        reporting scope: SwiftSourceScope = .changedDeclarations,
        limit: Int = FileContents.defaultLimit,
        reportingSkipsAs skipKind: Finding.Kind = .failure,
        _ check: @escaping @Sendable (SwiftFile) throws -> [Finding]
    ) -> Rule {
        swiftSource(
            name, in: pattern, excluding: excluded, reporting: scope, limit: limit, reportingSkipsAs: skipKind
        ) { file, _ in
            try check(file)
        }
    }

    /// A rule that checks Swift source as
    /// `swiftSource(_:in:excluding:reporting:limit:reportingSkipsAs:_:)`
    /// does, with a check that also writes to the run's log.
    ///
    /// A file the check passes over itself is the check's to report, with
    /// `Finding.skipped(_:_:by:as:)` and a log line, as the rule reports
    /// the files it skips.
    public static func swiftSource(
        _ name: String,
        in pattern: PathPattern = "**/*.swift",
        excluding excluded: PathPattern? = nil,
        reporting scope: SwiftSourceScope = .changedDeclarations,
        limit: Int = FileContents.defaultLimit,
        reportingSkipsAs skipKind: Finding.Kind = .failure,
        _ check: @escaping @Sendable (SwiftFile, Log) throws -> [Finding]
    ) -> Rule {
        let reading = SwiftSourceReading(rule: name, scope: scope, skipKind: skipKind, gate: .shared, check: check)
        return changedFiles(
            name, in: pattern, excluding: excluded, limit: limit, reportingSkipsAs: skipKind
        ) { file, log in
            try await reading.findings(for: file, log: log)
        }
    }
}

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
        check: @escaping @Sendable (SwiftFile, Log) throws -> [Finding]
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
        parse: (_ source: String, _ path: String) -> Result<SwiftFile, SwiftFile.Refusal> = SwiftFile.parseOnThisThread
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
            guard VersionClauses.directivesAreOwn(clauses, in: file.syntax, source: source),
                  !VersionClauses.holdsBrokenLiteral(tokens) else { return .damaged }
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
                    versionClauseLines: clauses.map { lines.line(of: $0.clause.poundKeyword) }
                )
            }
        }
    }

    /// What `check` finds in a file it read, and the scope keeps, with no
    /// time limit.
    private static func check(
        _ read: Read,
        with check: @Sendable (SwiftFile, Log) throws -> [Finding],
        log: Log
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
            location: Location(path: path, line: line)
        )
    }

    /// The failure for a file `SwiftFile` refused, at the file.
    private func refused(_ path: String, _ refusal: SwiftFile.Refusal) -> Finding {
        .failure(
            "Rule “\(Markdown.escaped(rule))” couldn't read \(Markdown.codeSpan(path)). \(refusal)",
            at: Location(path: path)
        )
    }
}

/// Which of a check's findings about one file a scope keeps.
struct ScopedFindings: Sendable {
    let path: String
    let scope: SwiftSourceScope
    let changedLineNumbers: LineRangeSet
    let lineNumbersAfterDeletions: LineRangeSet
    let index: DeclarationIndex
    let lineCount: Int

    /// Whether the pull request changed any line in `lineRange`: added or
    /// rewrote one, or deleted lines just before one.
    func changed(_ lineRange: ClosedRange<Int>) -> Bool {
        changedLineNumbers.overlaps(lineRange) || lineNumbersAfterDeletions.overlaps(lineRange)
    }

    /// The findings among `findings` the scope keeps, in their order,
    /// each line judged once: a check may report on thousands of
    /// declarations that share one line.
    func kept(_ findings: [Finding]) -> [Finding] {
        let lineNumbers = Set(findings.compactMap(judgedLine(of:)))
        let decisions = Dictionary(uniqueKeysWithValues: lineNumbers.map { ($0, keeps(line: $0)) })
        return findings.filter { finding in judgedLine(of: finding).map { decisions[$0] ?? true } ?? true }
    }

    func keeps(_ finding: Finding) -> Bool {
        judgedLine(of: finding).map(keeps(line:)) ?? true
    }

    /// The line the scope judges `finding` by, or nil when it keeps the
    /// finding whatever changed.
    private func judgedLine(of finding: Finding) -> Int? {
        // A scope narrows by line: a finding with none, or about another
        // file, is about what no line of this file holds. Paths compare by
        // their bytes, as git tells them apart: `==` takes a name's
        // precomposed and decomposed spellings for one.
        guard scope != .changedFiles, let location = finding.location,
              location.path.utf8.elementsEqual(path.utf8)
        else { return nil }
        return location.line
    }

    /// Whether the scope keeps a finding at `line`.
    private func keeps(line: Int) -> Bool {
        // A line the file doesn't have, a rule's bug, is a loose line, and
        // never an index.
        let units = 1...lineCount ~= line ? index.units(judging: line) : []
        guard !units.isEmpty else {
            // A loose line is at the top of the file, whose container is
            // the file.
            return scope == .changedTypes || changed(line...line)
        }
        // Each unit with a token on the line judges it: a change to any
        // keeps the finding, the safe side.
        guard scope == .changedTypes else {
            return units.contains { changed(index.units[$0].lineRange) }
        }
        return units.contains { unit in
            index.container(of: unit, line: line).map { changed(index.units[$0].lineRange) } ?? true
        }
    }
}

extension ScopedFindings {
    init(file: SwiftFile, changed: ChangedFile, scope: SwiftSourceScope) {
        self.init(
            path: changed.path,
            scope: scope,
            changedLineNumbers: changed.changedLineNumbers,
            lineNumbersAfterDeletions: changed.lineNumbersAfterDeletions,
            index: DeclarationIndex(file: file),
            lineCount: file.sourceLines.count
        )
    }
}
