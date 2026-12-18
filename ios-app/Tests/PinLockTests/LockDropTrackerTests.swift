import Foundation
import Testing
@testable import PinLock

struct LockDropTrackerTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A tracker that has seen a successful lock while PinLock was on screen.
    private func lockedTracker() -> LockDropTracker {
        var tracker = LockDropTracker()
        _ = tracker.observe(state: "locked", at: start, appIsActive: true)
        return tracker
    }

    @Test func shortReconnectInBackgroundIsNotReported() {
        var tracker = lockedTracker()
        #expect(tracker.observe(state: "reconnecting", at: start.addingTimeInterval(1), appIsActive: false) == nil)
        #expect(tracker.observe(state: "reconnecting", at: start.addingTimeInterval(5), appIsActive: false) == nil)
        #expect(tracker.observe(state: "locked", at: start.addingTimeInterval(6), appIsActive: false) == nil)
    }

    @Test func longDropInBackgroundIsReportedOnceThenRestored() {
        var tracker = lockedTracker()
        #expect(tracker.observe(state: "reconnecting", at: start.addingTimeInterval(1), appIsActive: false) == nil)
        #expect(tracker.observe(state: "reconnecting", at: start.addingTimeInterval(8), appIsActive: false) == .dropped)
        #expect(tracker.observe(state: "reconnecting", at: start.addingTimeInterval(13), appIsActive: false) == nil)
        #expect(tracker.observe(state: "locked", at: start.addingTimeInterval(20), appIsActive: false) == .restored)
    }

    @Test func errorIsReportedWithoutWaiting() {
        var tracker = lockedTracker()
        #expect(tracker.observe(state: "error", at: start.addingTimeInterval(1), appIsActive: false) == .dropped)
    }

    @Test func nothingIsReportedWhilePinLockIsOnScreen() {
        var tracker = lockedTracker()
        #expect(tracker.observe(state: "error", at: start.addingTimeInterval(30), appIsActive: true) == nil)
        #expect(tracker.observe(state: "idle", at: start.addingTimeInterval(40), appIsActive: true) == nil)
    }

    @Test func engineStoppingInBackgroundIsReported() {
        var tracker = lockedTracker()
        #expect(tracker.observe(state: "idle", at: start.addingTimeInterval(2), appIsActive: false) == .stopped)
    }

    @Test func resetByTheUserIsNotReported() {
        var tracker = lockedTracker()
        tracker.userRequestedReset()
        #expect(tracker.observe(state: "resetting", at: start.addingTimeInterval(1), appIsActive: false) == nil)
        #expect(tracker.observe(state: "idle", at: start.addingTimeInterval(3), appIsActive: false) == nil)
    }

    @Test func failedFirstLockIsNotADrop() {
        var fresh = LockDropTracker()
        #expect(fresh.observe(state: "connecting", at: start, appIsActive: false) == nil)
        #expect(fresh.observe(state: "error", at: start.addingTimeInterval(20), appIsActive: false) == nil)
        #expect(fresh.observe(state: "idle", at: start.addingTimeInterval(30), appIsActive: false) == nil)
    }
}
