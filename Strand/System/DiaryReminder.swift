import Foundation
import UserNotifications

/// Evening diary reminder (fork extra): a calm local notification at a chosen time, only on days without
/// an entry yet.
///
/// A repeating trigger cannot skip a day, so the reminder is a rolling set of one-shot requests, one per
/// evening for the next `horizon` days, minus the days already written. The set is rebuilt whenever the
/// diary is opened or saved; the horizon is how long it keeps working if the app is not opened at all.
/// Default OFF, opt-in like every other reminder. On-device only.
@MainActor
enum DiaryReminder {
    static let enabledKey = "noop.fork.diaryReminder.enabled"
    static let minuteKey = "noop.fork.diaryReminder.minute"
    static let defaultMinute = 21 * 60
    static let horizon = 14
    nonisolated static let idPrefix = "diary-reminder-"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var minuteOfDay: Int {
        let v = UserDefaults.standard.object(forKey: minuteKey) as? Int ?? defaultMinute
        return min(max(v, 0), 24 * 60 - 1)
    }

    /// The evenings to remind on: for each of the next `horizon` local days, its fire moment at `minuteOfDay`,
    /// leaving out moments already past and days in `writtenDays` (local day keys). Pure, for tests.
    nonisolated static func plan(now: Date, minuteOfDay: Int, writtenDays: Set<String>, horizon: Int,
                                 calendar: Calendar) -> [(day: String, fire: DateComponents)] {
        let start = calendar.startOfDay(for: now)
        var out: [(day: String, fire: DateComponents)] = []
        for offset in 0..<horizon {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let fire = calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60,
                                           second: 0, of: day),
                  fire > now else { continue }
            let key = dayKey(day, calendar: calendar)
            guard !writtenDays.contains(key) else { continue }
            out.append((key, calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)))
        }
        return out
    }

    nonisolated static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Switch the reminder on or off. Turning it on asks for notification permission first; `completion`
    /// gets false when permission is denied, and the switch then stays off.
    static func setEnabled(_ on: Bool, writtenDays: Set<String>, completion: @escaping @MainActor (Bool) -> Void) {
        guard on else {
            UserDefaults.standard.set(false, forKey: enabledKey)
            reschedule(writtenDays: writtenDays)
            completion(true)
            return
        }
        Task { @MainActor in
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])) ?? false
            UserDefaults.standard.set(granted, forKey: enabledKey)
            if granted { reschedule(writtenDays: writtenDays) }
            completion(granted)
        }
    }

    static func setMinuteOfDay(_ minute: Int, writtenDays: Set<String>) {
        UserDefaults.standard.set(min(max(minute, 0), 24 * 60 - 1), forKey: minuteKey)
        if isEnabled { reschedule(writtenDays: writtenDays) }
    }

    /// Rebuild the pending reminders from scratch. Off means only the clearing half runs.
    static func reschedule(writtenDays: Set<String>) {
        let enabled = isEnabled
        let planned = plan(now: Date(), minuteOfDay: minuteOfDay, writtenDays: writtenDays,
                           horizon: horizon, calendar: .current)
        let title = String(localized: "Your diary")
        let body = String(localized: "How was your day? A few lines are enough.")
        Task {
            let center = UNUserNotificationCenter.current()
            let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(idPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            guard enabled else { return }
            for item in planned {
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: item.fire, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: idPrefix + item.day,
                                                            content: content, trigger: trigger))
            }
        }
    }
}
