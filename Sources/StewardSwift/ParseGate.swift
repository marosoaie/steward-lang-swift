import Dispatch
import Foundation
import Synchronization

/// The parses that ran out of time and still run. After one, no other
/// starts until it ends: a runaway parse holds a core and may keep
/// allocating, and a run should end soon after one.
///
/// A class, since every parse in the process shares one; tests make their
/// own.
final class ParseGate: Sendable {
    static let shared = ParseGate()

    private let runaways = Mutex(0)

    var isOpen: Bool {
        runaways.withLock { $0 <= 0 }
    }

    func runawayStarted() {
        runaways.withLock { $0 += 1 }
    }

    func runawayEnded() {
        runaways.withLock { $0 -= 1 }
    }
}
