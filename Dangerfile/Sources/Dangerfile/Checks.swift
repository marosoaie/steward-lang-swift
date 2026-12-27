import Foundation
import StewardSwift

/// The rules Steward checks this repository's pull requests with, in the
/// order they run and their findings show: the build's and SwiftLint's
/// diagnostics on the lines a pull request changes, then AGENTS.md's
/// conventions as Swift rules (Checks+Recipes.swift, which docs/recipes.md shows).
///
/// ci.yml's macos-tests job runs them through steward-action, which posts
/// the summary as a comment on the pull request; anywhere else,
/// `swift run --package-path Dangerfile` is a dry run that prints it.
@main
struct Checks: Dangerfile {
    static var rules: [Rule] {
        diagnostics
        valueTypes
        documentedPublicAPI
        publicInitializers
        sentenceTestNames
        concatenatedLiterals
    }

    /// The build's and SwiftLint's diagnostics on the lines the pull request
    /// changes, from the logs macos-tests writes before it runs Steward.
    /// Warnings fail too: the build has none, and scripts/style requires a clean lint run.
    static let diagnostics = diagnostics(in: ProcessInfo.processInfo.environment["STEWARD_LOG_DIR"])

    static func diagnostics(in directory: String?) -> Rule {
        // With no override, local runs still resolve both logs from the checkout.
        if let directory, !directory.hasPrefix("/") {
            return Rule("Diagnostic log directory") { _ in
                [.failure("Set STEWARD_LOG_DIR to an absolute directory or unset it for local logs.")]
            }
        }
        let prefix = directory.map { "\($0)/" } ?? ""
        return Rule.diagnosticsOnChangedLines(
            in: [.xcodebuild("\(prefix)build.log"), .swiftLint("\(prefix)swiftlint.log")],
            failingOn: .warning,
        )
    }
}
