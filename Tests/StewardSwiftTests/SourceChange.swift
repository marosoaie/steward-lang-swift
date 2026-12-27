import Foundation
import StewardTesting

/// A pull request that turns one set of files into another.
enum SourceChange {
    /// The context of a pull request that turns `base`'s files into
    /// `head`'s, with the diff git writes for it.
    static func context(from base: [String: String], to head: [String: String]) throws -> Context {
        let repository = try TestRepository()
        defer { repository.remove() }
        let baseCommit = try repository.commit(base, message: "Base")
        let headCommit = try repository.commit(head, message: "Head")
        return try Context.fixture(diff: try repository.diff(from: baseCommit, to: headCommit), files: head)
    }

    /// The context of a pull request that turns `base` into `head` at
    /// `Sample.path`.
    static func context(from base: String, to head: String) throws -> Context {
        try context(from: [Sample.path: base], to: [Sample.path: head])
    }
}
