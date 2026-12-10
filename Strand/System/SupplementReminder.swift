import Foundation
import UserNotifications

/// Morning supplement reminder (fork extra): a local notification at a chosen time, only on days on which
/// not everything on the list is ticked yet, with a "Taken" button that ticks the whole list from the
/// notification and a "Later" button that asks again in 30 minutes.
///
/// A repeating trigger cannot skip a day, so the reminder is a rolling set of one-shot requests, one per
/// morning for the next `horizon` days, minus the days already done (the same scheme as the diary's evening
/// reminder). The set is rebuilt whenever the supplement screen loads or a tick changes; the horizon is how
/// long it keeps working if the app is not opened at all. Nothing runs in the background: the system fires
/// the notifications. Default OFF, opt-in. On-device only.
@MainActor
enum SupplementReminder {
    static let enabledKey = "noop.fork.supplementReminder.enabled"
    static let minuteKey = "noop.fork.supplementReminder.minute"
    static let defaultMinute = 8 * 60
    static let horizon = 14
    static let snoozeMinutes = 30
    nonisolated static let idPrefix = "supplement-reminder-"
    nonisolated static let snoozePrefix = "supplement-snooze-"
    nonisolated static let categoryId = "noop.fork.supplements"
    nonisolated static let takeAllActionId = "noop.fork.supplements.takeAll"
    nonisolated static let snoozeActionId = "noop.fork.supplements.snooze"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var minuteOfDay: Int {
        let v = UserDefaults.standard.object(forKey: minuteKey) as? Int ?? defaultMinute
        return min(max(v, 0), 24 * 60 - 1)
    }

    /// The mornings to remind on: for each of the next `horizon` local days, its fire moment at `minuteOfDay`,
    /// leaving out moments already past and days in `doneDays` (local day keys). Pure, for tests.
    nonisolated static func plan(now: Date, minuteOfDay: Int, doneDays: Set<String>, horizon: Int,
                                 calendar: Calendar) -> [(day: String, fire: DateComponents)] {
        let start = calendar.startOfDay(for: now)
        var out: [(day: String, fire: DateComponents)] = []
        for offset in 0..<horizon {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let fire = calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60,
                                           second: 0, of: day),
                  fire > now else { continue }
            let key = dayKey(day, calendar: calendar)
            guard !doneDays.contains(key) else { continue }
            out.append((key, calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)))
        }
        return out
    }

    nonisolated static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The day a reminder or snooze request is for, from its identifier; nil for any other request.
    nonisolated static func day(fromIdentifier id: String) -> String? {
        for prefix in [idPrefix, snoozePrefix] where id.hasPrefix(prefix) {
            return String(id.dropFirst(prefix.count))
        }
        return nil
    }

    /// The notification's text: the names on the list, in list order.
    nonisolated static func body(names: [String]) -> String {
        let list = names.joined(separator: ", ")
        return String(localized: "Did you take \(list)?")
    }

    /// Switch the reminder on or off. Turning it on asks for notification permission first; `completion`
    /// gets false when permission is denied, and the switch then stays off.
    static func setEnabled(_ on: Bool, doneDays: Set<String>, completion: @escaping @MainActor (Bool) -> Void) {
        guard on else {
            UserDefaults.standard.set(false, forKey: enabledKey)
            reschedule(doneDays: doneDays)
            completion(true)
            return
        }
        Task { @MainActor in
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])) ?? false
            UserDefaults.standard.set(granted, forKey: enabledKey)
            if granted { reschedule(doneDays: doneDays) }
            completion(granted)
        }
    }

    static func setMinuteOfDay(_ minute: Int, doneDays: Set<String>) {
        UserDefaults.standard.set(min(max(minute, 0), 24 * 60 - 1), forKey: minuteKey)
        if isEnabled { reschedule(doneDays: doneDays) }
    }

    /// Rebuild the pending reminders from scratch. Off, or an empty list, means only the clearing half runs.
    /// A pending snooze for a day that is now done is cleared too.
    static func reschedule(doneDays: Set<String>) {
        let names = SupplementStore.loadList().map(\.name)
        let enabled = isEnabled && !names.isEmpty
        let planned = plan(now: Date(), minuteOfDay: minuteOfDay, doneDays: doneDays,
                           horizon: horizon, calendar: .current)
        let title = String(localized: "Supplements")
        let message = body(names: names)
        Task {
            let center = UNUserNotificationCenter.current()
            await registerCategory(center)
            let pending = await center.pendingNotificationRequests().map(\.identifier)
            let stale = pending.filter { id in
                if id.hasPrefix(idPrefix) { return true }
                guard id.hasPrefix(snoozePrefix), let d = day(fromIdentifier: id) else { return false }
                return !enabled || doneDays.contains(d)
            }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            // A morning whose notification is already on screen but now done: take it away too.
            let doneDelivered = await center.deliveredNotifications().map(\.request.identifier).filter { id in
                guard let d = day(fromIdentifier: id) else { return false }
                return doneDays.contains(d)
            }
            center.removeDeliveredNotifications(withIdentifiers: doneDelivered)
            guard enabled else { return }
            for item in planned {
                let trigger = UNCalendarNotificationTrigger(dateMatching: item.fire, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: idPrefix + item.day,
                                                            content: content(title: title, body: message),
                                                            trigger: trigger))
            }
        }
    }

    /// "Later": ask again in `snoozeMinutes` for the same day.
    nonisolated static func snooze(day: String, title: String, body: String) {
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(snoozeMinutes * 60),
                                                        repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: snoozePrefix + day,
                                                                     content: content(title: title, body: body),
                                                                     trigger: trigger))
    }

    nonisolated private static func content(title: String, body: String) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = categoryId
        return content
    }

    /// Adds the category with the two buttons, keeping every other category the app registered.
    nonisolated private static func registerCategory(_ center: UNUserNotificationCenter) async {
        let take = UNNotificationAction(identifier: takeAllActionId,
                                        title: String(localized: "Taken"), options: [])
        let later = UNNotificationAction(identifier: snoozeActionId,
                                         title: String(localized: "Remind me in 30 min"), options: [])
        let category = UNNotificationCategory(identifier: categoryId, actions: [take, later],
                                              intentIdentifiers: [], options: [])
        var categories = await center.notificationCategories()
        categories = categories.filter { $0.identifier != categoryId }
        categories.insert(category)
        center.setNotificationCategories(categories)
    }
}
