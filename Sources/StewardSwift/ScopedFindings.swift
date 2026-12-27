import Steward
import SwiftSyntax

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
        guard
            scope != .changedFiles,
            let location = finding.location,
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
            lineCount: file.sourceLines.count,
        )
    }
}
