import Foundation
import StewardTesting
import Synchronization
import Testing
@testable import StewardSwift

/// A Dangerfile with one Swift rule, a finding at every function.
struct SwiftRules: Dangerfile {
    static var rules: [Rule] {
        Rule.swiftSource("Functions") { file in
            file.functions.map { .message($0.name, at: $0.location) }
        }
    }
}
