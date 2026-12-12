import Foundation

package struct DashboardRefreshSequencer: Sendable {
    package enum Completion: Equatable, Sendable {
        case ignore
        case apply
        case applyAndStartNext(Int)
    }

    private var nextID = 0
    private var activeID: Int?
    private var refreshQueued = false

    package init() {}

    package mutating func request() -> Int? {
        guard activeID == nil else {
            refreshQueued = true
            return nil
        }

        return startNext()
    }

    package mutating func complete(_ refreshID: Int) -> Completion {
        guard activeID == refreshID else {
            return .ignore
        }

        activeID = nil
        guard refreshQueued else {
            return .apply
        }

        refreshQueued = false
        return .applyAndStartNext(startNext())
    }

    private mutating func startNext() -> Int {
        nextID += 1
        activeID = nextID
        return nextID
    }
}
