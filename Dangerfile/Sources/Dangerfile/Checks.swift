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
        configuredRules(environment: ProcessInfo.processInfo.environment)
    }

    @RuleBuilder
    static func configuredRules(environment: [String: String]) -> [Rule] {
        diagnosticsRule(environment: environment)
        valueTypes
        documentedPublicAPI
        publicInitializers
        sentenceTestNames
        concatenatedLiterals
    }

    /// The build's and SwiftLint's diagnostics on the lines the pull request
    /// changes, from the logs macos-tests writes before it runs Steward.
    /// Warnings fail too: the build has none, and scripts/style requires a clean lint run.
    static func diagnosticsRule(environment: [String: String]) -> Rule {
        let directory = environment["STEWARD_LOG_DIR"]
        let local = environment["GITHUB_ACTIONS"] != "true"
        guard directory?.hasPrefix("/") ?? local else {
            return Rule("Diagnostic log directory") { _ in
                [.failure("Set STEWARD_LOG_DIR to an absolute directory. Only local runs may omit it.")]
            }
        }
        // Local runs without an override resolve both logs from the checkout.
        let prefix = directory.map { "\($0)/" } ?? ""
        return Rule.diagnosticsOnChangedLines(
            in: [.xcodebuild("\(prefix)build.log"), .swiftLint("\(prefix)swiftlint.log")],
            failingOn: .warning,
        )
    }
}
