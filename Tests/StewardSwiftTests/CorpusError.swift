import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct CorpusError: Error, CustomStringConvertible {
    var description: String

    init(_ description: String) {
        self.description = description
    }
}
