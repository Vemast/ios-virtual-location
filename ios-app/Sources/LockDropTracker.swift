import Foundation

/// Decides when to tell the user that an active location lock dropped, so they aren't left on real GPS
/// without knowing. Fed the engine state on every status poll.
struct LockDropTracker: Equatable, Sendable {
    enum Event: Equatable, Sendable {
        /// The tunnel connection was lost; the engine is retrying or waiting.
        case dropped
        /// The engine stopped without the user tapping Reset; the iPhone is back on real GPS.
        case stopped
        /// A lock that was reported as lost is active again.
        case restored
    }

    /// Brief reconnects (network changes, waking from sleep) usually recover within this time,
    /// so only report a drop that lasts longer.
    var gracePeriod: TimeInterval = 6

    private(set) var hasActiveLock = false
    private(set) var droppedAt: Date?
    private(set) var dropAnnounced = false

    /// Call when the user taps Reset, so the resulting return to idle isn't reported as a drop.
    mutating func userRequestedReset() {
        hasActiveLock = false
        droppedAt = nil
        dropAnnounced = false
    }

    /// Returns an event only when the app is in the background: in the foreground PinLock's own
    /// status UI already shows what happened.
    mutating func observe(state: String, at now: Date, appIsActive: Bool) -> Event? {
        switch state {
        case "locked":
            let wasAnnounced = dropAnnounced
            hasActiveLock = true
            droppedAt = nil
            dropAnnounced = false
            return wasAnnounced ? .restored : nil

        case "idle", "pairing":
            guard hasActiveLock else { return nil }
            hasActiveLock = false
            droppedAt = nil
            dropAnnounced = false
            return appIsActive ? nil : .stopped

        case "resetting":
            return nil

        default:
            // connecting, starting_vpn, mounting_ddi, reconnecting, error
            guard hasActiveLock else { return nil }
            let since = droppedAt ?? now
            droppedAt = since
            guard !dropAnnounced, !appIsActive else { return nil }
            // "error" means the quick retries already failed, so report it without waiting.
            guard state == "error" || now.timeIntervalSince(since) >= gracePeriod else { return nil }
            dropAnnounced = true
            return .dropped
        }
    }
}
