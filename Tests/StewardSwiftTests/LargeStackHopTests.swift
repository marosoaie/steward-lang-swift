import Foundation
@testable import StewardSwift
import StewardTesting
import Synchronization
import Testing

/// The two ways a reading and its time limit can race.
@Suite("A reading's time limit")
struct LargeStackHopTests {
    @Test("a limit that runs out first abandons the reading, which never starts its use and ends its runaway")
    func limitFirst() async throws {
        let gate = ParseGate()
        let release = DispatchSemaphore(value: 0)
        let used = Mutex(false)
        let value = await LargeStack.value(timeLimit: .milliseconds(20), gate: gate) {
            release.wait()
            return 1
        } then: { read in
            used.withLock { $0 = true }
            return read
        }
        #expect(value == nil)
        #expect(!gate.isOpen)
        release.signal()
        try await SwiftSourceRuleTests.waitUntilOpen(gate)
        #expect(!used.withLock { $0 })
    }

    @Test("a reading that ends first is used, however long its use takes past the limit")
    func readingFirst() async {
        let gate = ParseGate()
        let value = await LargeStack.value(timeLimit: .milliseconds(20), gate: gate) {
            1
        } then: { read in
            Thread.sleep(forTimeInterval: 0.2)
            return read + 1
        }
        #expect(value == 2)
        #expect(gate.isOpen)
    }
}
