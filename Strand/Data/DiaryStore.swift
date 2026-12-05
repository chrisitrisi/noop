import Foundation
import WhoopStore

/// One day's free-text diary entry (fork extra).
struct DiaryEntry: Identifiable, Equatable {
    /// Local day key, yyyy-MM-dd.
    let day: String
    let text: String
    var id: String { day }
}

/// Free-text diary, one entry per local day (fork extra).
///
/// Storage reuses the existing `journal` table under a DEDICATED device id, the same isolation the native
/// behaviour journal (`Repository.journalDeviceId`) and mood (`MoodStore.moodDeviceId`) use: the text sits
/// in `notes` of a single row per day with question `entryKey`. Behaviour insights read only the imported
/// ids and `noop-journal`, so diary rows never show up as a "behaviour", and a WHOOP CSV re-import can
/// never touch them. No migration and no new package API: the row shape is the one v8 already created, so
/// `.noopbak` backups and "delete all data" cover it with no extra code.
enum DiaryStore {
    static let deviceId = "noop-diary"
    static let entryKey = "entry"

    /// Text worth storing: trimmed, nil when nothing is left (a blank save deletes the day's entry).
    static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Journal rows to entries, newest day first. Rows of another key or with blank text are skipped, and a
    /// day appears once (the table's primary key already guarantees it; this keeps the function total).
    static func entries(from rows: [JournalEntry]) -> [DiaryEntry] {
        var byDay: [String: DiaryEntry] = [:]
        for row in rows where row.question == entryKey {
            guard let text = row.notes.flatMap(normalized) else { continue }
            byDay[row.day] = DiaryEntry(day: row.day, text: text)
        }
        return byDay.values.sorted { $0.day > $1.day }
    }
}

extension Repository {

    /// Diary entries of the last `days` days, newest first.
    func diaryEntries(days: Int = 4000) async -> [DiaryEntry] {
        guard let store = await storeHandle() else { return [] }
        let now = Date()
        let from = Self.localDayKey(now.addingTimeInterval(-Double(days) * 86_400))
        let to = Self.localDayKey(now.addingTimeInterval(86_400))
        let rows = (try? await store.journalEntries(deviceId: DiaryStore.deviceId, from: from, to: to)) ?? []
        return DiaryStore.entries(from: rows)
    }

    /// Save (or overwrite) one day's entry. Blank text removes it.
    func saveDiary(day: String, text: String) async {
        guard let store = await storeHandle() else { return }
        if let clean = DiaryStore.normalized(text) {
            _ = try? await store.upsertJournal(
                [JournalEntry(day: day, question: DiaryStore.entryKey, answeredYes: true, notes: clean)],
                deviceId: DiaryStore.deviceId)
        } else {
            _ = try? await store.deleteJournal(deviceId: DiaryStore.deviceId, day: day,
                                               question: DiaryStore.entryKey)
        }
    }
}
