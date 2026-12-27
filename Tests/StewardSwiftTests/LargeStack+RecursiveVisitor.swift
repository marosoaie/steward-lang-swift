import Dispatch
import Foundation
@testable import StewardSwift
import Synchronization

extension LargeStack {
    /// `work`'s value, computed on a thread with the 512 KiB stack that
    /// `async` code gets on macOS.
    static func runOnSmallStack<Value: Sendable>(_ work: @escaping @Sendable () -> Value) -> Value? {
        let value = Mutex<Value?>(nil)
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            let result = work()
            value.withLock { $0 = result }
            done.signal()
        }
        thread.stackSize = 512 << 10
        thread.start()
        done.wait()
        return value.withLock { $0 }
    }
}
