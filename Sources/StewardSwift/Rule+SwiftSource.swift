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
        _ check: @escaping @Sendable (SwiftFile) throws -> [Finding],
    ) -> Rule {
        swiftSource(
            name,
            in: pattern,
            excluding: excluded,
            reporting: scope,
            limit: limit,
            reportingSkipsAs: skipKind,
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
        _ check: @escaping @Sendable (SwiftFile, Log) throws -> [Finding],
    ) -> Rule {
        let reading = SwiftSourceReading(rule: name, scope: scope, skipKind: skipKind, gate: .shared, check: check)
        return changedFiles(
            name,
            in: pattern,
            excluding: excluded,
            limit: limit,
            reportingSkipsAs: skipKind,
        ) { file, log in
            try await reading.findings(for: file, log: log)
        }
    }
}
