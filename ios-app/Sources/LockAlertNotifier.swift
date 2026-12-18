import Foundation
import UserNotifications

/// Posts PinLock's local notifications: lock lost / stopped / restored, PinLock closed while locked,
/// and reminders before a free Apple ID signature expires.
@MainActor
final class LockAlertNotifier: NSObject, UNUserNotificationCenterDelegate {
    private enum Identifier {
        /// One shared identifier so each lock update replaces the previous one instead of stacking.
        static let lockStatus = "pinlock.lock-status"
        static let appClosed = "pinlock.app-closed"
        static let signingDayBefore = "pinlock.signing.day-before"
        static let signingFinalHours = "pinlock.signing.final-hours"
    }

    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func postLockStatus(title: String, body: String) async {
        let assertion = BackgroundAssertion(name: "PinLock lock alert")
        defer { assertion.end() }
        try? await center.add(request(Identifier.lockStatus, title: title, body: body, trigger: nil))
    }

    func clearLockStatus() {
        center.removeDeliveredNotifications(withIdentifiers: [Identifier.lockStatus])
    }

    /// Posts the "PinLock was closed" alert while the process is terminating. `willTerminate` gives no
    /// async context, so this waits briefly (at most 1 second) for the system to accept the request.
    nonisolated func postAppClosedBeforeExit(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: Identifier.appClosed, content: content, trigger: nil)
        let accepted = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().add(request) { _ in accepted.signal() }
        _ = accepted.wait(timeout: .now() + 1)
    }

    /// Schedules reminders 24 hours and 2 hours before the app's signature expires, replacing older ones.
    func scheduleSigningReminders(expiresAt expiry: Date, now: Date = .now) async {
        center.removePendingNotificationRequests(withIdentifiers: [Identifier.signingDayBefore, Identifier.signingFinalHours])
        let reminders: [(id: String, lead: TimeInterval, title: String)] = [
            (Identifier.signingDayBefore, 24 * 60 * 60, "PinLock Expires Tomorrow"),
            (Identifier.signingFinalHours, 2 * 60 * 60, "PinLock Expires in 2 Hours"),
        ]
        for reminder in reminders {
            let fireDate = expiry.addingTimeInterval(-reminder.lead)
            guard fireDate > now.addingTimeInterval(60) else { continue }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fireDate.timeIntervalSince(now), repeats: false)
            try? await center.add(request(
                reminder.id,
                title: reminder.title,
                body: "Re-sign PinLock with your sideloader to keep using it. Once it expires, it won't open and your iPhone returns to real GPS.",
                trigger: trigger
            ))
        }
    }

    private func request(_ identifier: String, title: String, body: String, trigger: UNNotificationTrigger?) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    // Show reminders as banners even when PinLock is open.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
