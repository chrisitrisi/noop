import Foundation
import UserNotifications

/// Foreground presentation delegate for the app's local notifications (wind-down nudge, smart-alarm
/// backup, battery/illness alerts).
///
/// Without a `UNUserNotificationCenterDelegate`, iOS/macOS suppress a notification's banner while the
/// app is in the FOREGROUND (the default). A user testing a reminder with the app open would see
/// nothing and conclude notifications are broken. Returning banner + sound + list here makes them
/// visible whether the app is open or not — matching what the user expects from a reminder.
///
/// Cross-platform (iOS + macOS). Register once at launch:
/// `UNUserNotificationCenter.current().delegate = NotificationPresenter.shared`.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {

    static let shared = NotificationPresenter()

    private override init() { super.init() }

    /// K5: wired by the app root (`StrandApp` on macOS, `StrandiOSApp` on iOS) at launch to route a
    /// tapped scheduled morning-brief notification to the Coach screen via `NavRouter.openCoach()`. nil
    /// is a safe no-op (the tap is simply not routed) rather than a crash if this ever fires before the
    /// root has wired it.
    var onCoachBriefTapped: (() -> Void)?

    /// Fork extra: wired by the app root to tick every supplement for a day when the supplement reminder's
    /// "Taken" button is pressed (the argument is the local day key the reminder was for). nil is a no-op.
    var onSupplementsTaken: ((String) async -> Void)?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    /// Handle a tap on a delivered notification. Only the scheduled morning-brief category (K5) routes
    /// anywhere; every other notification (wind-down, smart-alarm, battery/illness) just opens the app
    /// to wherever it was, matching the pre-K5 behaviour.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let request = response.notification.request
        if request.content.categoryIdentifier == CoachBriefScheduler.notificationCategoryId {
            onCoachBriefTapped?()
        }
        // Fork extra: the supplement reminder's two buttons. "Taken" writes the ticks before the handler
        // returns, so the system keeps the app alive for the write; "Later" schedules one more nudge.
        if request.content.categoryIdentifier == SupplementReminder.categoryId,
           let day = SupplementReminder.day(fromIdentifier: request.identifier) {
            switch response.actionIdentifier {
            case SupplementReminder.takeAllActionId:
                let handler = onSupplementsTaken
                Task { @MainActor in
                    await handler?(day)
                    completionHandler()
                }
                return
            case SupplementReminder.snoozeActionId:
                SupplementReminder.snooze(day: day, title: request.content.title, body: request.content.body)
            default:
                break
            }
        }
        completionHandler()
    }
}
