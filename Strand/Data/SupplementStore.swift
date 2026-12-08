import Foundation
import WhoopStore

/// One supplement the wearer takes regularly (fork extra), e.g. creatine or a multivitamin.
struct Supplement: Codable, Identifiable, Equatable, Hashable {
    /// Stable id, never shown and never reused. The intake rows are keyed by it, so renaming a supplement
    /// keeps its history and streak.
    let id: String
    var name: String
    /// Free text such as "5 g" or "1 capsule". Optional.
    var dose: String = ""

    init(id: String = SupplementStore.newId(), name: String, dose: String = "") {
        self.id = id
        self.name = name
        self.dose = dose
    }
}

/// Supplement tracking (fork extra): the wearer's own list, a daily tick per supplement, history and streaks.
///
/// The list lives in UserDefaults (it is configuration, like the journal catalog's custom questions). The
/// daily ticks live in the existing `journal` table under a DEDICATED device id, the same isolation the
/// behaviour journal (`Repository.journalDeviceId`) and mood (`MoodStore.moodDeviceId`) use: one row per
/// day and supplement, question `took:<id>`, `answeredYes` true, the supplement's name at the time in
/// `notes` so the history still reads if it is removed from the list later. An unticked day has no row.
/// No migration and no new package API: `.noopbak` backups and "delete all data" cover the rows.
enum SupplementStore {
    static let deviceId = "noop-supplements"
    static let takenPrefix = "took:"
    static let listKey = "noop.fork.supplements.list"

    /// Starter names offered when the list is empty. English data keys; the screen shows them localised and
    /// stores the localised name the wearer picked.
    static let suggestions: [String] = ["Creatine", "Multivitamin", "Vitamin D", "Omega-3", "Magnesium",
                                        "Protein powder"]

    static func newId() -> String {
        String(UUID().uuidString.prefix(8)).lowercased()
    }

    static func question(for id: String) -> String { takenPrefix + id }

    // MARK: - List

    static func loadList(defaults: UserDefaults = .standard) -> [Supplement] {
        guard let data = defaults.data(forKey: listKey),
              let list = try? JSONDecoder().decode([Supplement].self, from: data) else { return [] }
        return list
    }

    static func saveList(_ list: [Supplement], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        defaults.set(data, forKey: listKey)
    }

    /// A name worth storing: trimmed, nil when nothing is left.
    static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Intake

    /// Journal rows to "which supplement ids were taken on which day". Rows answered no and unknown
    /// questions are skipped.
    static func taken(from rows: [JournalEntry]) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for row in rows where row.answeredYes && row.question.hasPrefix(takenPrefix) {
            out[row.day, default: []].insert(String(row.question.dropFirst(takenPrefix.count)))
        }
        return out
    }

    /// The row that records `supplement` as taken on `day`.
    static func row(day: String, supplement: Supplement) -> JournalEntry {
        JournalEntry(day: day, question: question(for: supplement.id), answeredYes: true, notes: supplement.name)
    }

    /// True when every id in `ids` was taken on `day`. An empty list is never "done": there is nothing to
    /// remind about, and the reminder treats that case separately.
    static func isDone(day: String, ids: [String], taken: [String: Set<String>]) -> Bool {
        guard !ids.isEmpty else { return false }
        let got = taken[day] ?? []
        return ids.allSatisfy(got.contains)
    }

    /// Every day in `taken` on which the whole list was ticked.
    static func doneDays(ids: [String], taken: [String: Set<String>]) -> Set<String> {
        Set(taken.keys.filter { isDone(day: $0, ids: ids, taken: taken) })
    }

    /// Consecutive days, ending today, on which every id in `ids` was taken. Today not being done yet does
    /// not break the streak (the morning is not over); it then counts from yesterday.
    static func streak(ids: [String], taken: [String: Set<String>], today: String) -> Int {
        guard !ids.isEmpty else { return 0 }
        var day: String? = isDone(day: today, ids: ids, taken: taken) ? today : previousDay(today)
        var n = 0
        while let d = day, isDone(day: d, ids: ids, taken: taken) {
            n += 1
            day = previousDay(d)
        }
        return n
    }

    /// The `count` day keys ending with `today`, oldest first.
    static func recentDays(endingAt today: String, count: Int) -> [String] {
        var out: [String] = []
        var day: String? = today
        for _ in 0..<max(count, 0) {
            guard let d = day else { break }
            out.append(d)
            day = previousDay(d)
        }
        return out.reversed()
    }

    /// The day key before `key` (yyyy-MM-dd), nil if it does not parse. Calendar arithmetic in UTC, so a
    /// daylight-saving change can never make it skip or repeat a day.
    static func previousDay(_ key: String) -> String? {
        guard let date = keyFormatter.date(from: key),
              let prev = keyCalendar.date(byAdding: .day, value: -1, to: date) else { return nil }
        return keyFormatter.string(from: prev)
    }

    private static let keyCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = keyCalendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

extension Repository {

    /// Raw supplement rows of the last `days` days.
    func supplementRows(days: Int = 400) async -> [JournalEntry] {
        guard let store = await storeHandle() else { return [] }
        let now = Date()
        let from = Self.localDayKey(now.addingTimeInterval(-Double(days) * 86_400))
        let to = Self.localDayKey(now.addingTimeInterval(86_400))
        return (try? await store.journalEntries(deviceId: SupplementStore.deviceId, from: from, to: to)) ?? []
    }

    /// Tick or untick one supplement for one day.
    func setSupplement(_ supplement: Supplement, taken: Bool, day: String) async {
        guard let store = await storeHandle() else { return }
        if taken {
            _ = try? await store.upsertJournal([SupplementStore.row(day: day, supplement: supplement)],
                                               deviceId: SupplementStore.deviceId)
        } else {
            _ = try? await store.deleteJournal(deviceId: SupplementStore.deviceId, day: day,
                                               question: SupplementStore.question(for: supplement.id))
        }
    }

    /// Tick every supplement on the list for `day` (the notification's "Taken" button).
    func takeAllSupplements(day: String) async {
        let list = SupplementStore.loadList()
        guard !list.isEmpty, let store = await storeHandle() else { return }
        _ = try? await store.upsertJournal(list.map { SupplementStore.row(day: day, supplement: $0) },
                                           deviceId: SupplementStore.deviceId)
    }

    /// Rebuild the morning reminder from the stored ticks (after a tick from the notification).
    func rescheduleSupplementReminder() async {
        let taken = SupplementStore.taken(from: await supplementRows(days: 2))
        SupplementReminder.reschedule(doneDays: SupplementStore.doneDays(ids: SupplementStore.loadList().map(\.id),
                                                                         taken: taken))
    }
}
