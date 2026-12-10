import Foundation
import WhoopStore

/// One day of the diary (fork extra): free text, an optional gratitude line, and the feelings tagged.
struct DiaryEntry: Identifiable, Equatable {
    /// Local day key, yyyy-MM-dd.
    let day: String
    var text: String = ""
    var gratitude: String = ""
    var tags: Set<DiaryTag> = []
    var id: String { day }

    /// Nothing written and nothing tagged: such a day is not stored.
    var isEmpty: Bool { text.isEmpty && gratitude.isEmpty && tags.isEmpty }
}

/// A feeling the wearer can tag a day with. The raw value is the stored key and never changes; `insightLabel`
/// is the behaviour name the tag appears under in the correlation insights, so it is a stable English key
/// too (the same convention as the journal's starter questions).
enum DiaryTag: String, CaseIterable, Identifiable {
    case calm, grateful, happy, energetic, motivated, tired, stressed, anxious, sad, irritable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calm:      String(localized: "Calm")
        case .grateful:  String(localized: "Grateful")
        case .happy:     String(localized: "Happy")
        case .energetic: String(localized: "Energetic")
        case .motivated: String(localized: "Motivated")
        case .tired:     String(localized: "Tired")
        case .stressed:  String(localized: "Stressed")
        case .anxious:   String(localized: "Anxious")
        case .sad:       String(localized: "Sad")
        case .irritable: String(localized: "Irritable")
        }
    }

    /// Behaviour name in insights, e.g. "Felt anxious (diary)". Not localised: it is a data key.
    var insightLabel: String { "Felt \(rawValue) (diary)" }

    /// Journal question the tag is stored under.
    var storageKey: String { DiaryStore.tagPrefix + rawValue }
}

/// Free-text diary, one entry per local day (fork extra).
///
/// Storage reuses the existing `journal` table under a DEDICATED device id, the same isolation the native
/// behaviour journal (`Repository.journalDeviceId`) and mood (`MoodStore.moodDeviceId`) use. Per day:
/// question `entryKey` carries the text in `notes`, `gratitudeKey` the gratitude line, and one row per tag
/// (`tag:<key>`) carries yes/no in `answeredYes`. Every tag is written on a saved day, chosen or not, so a
/// day with an entry but without "anxious" counts as a real "no" for the insights' with/without split
/// rather than as unknown. No migration and no new package API: `.noopbak` backups and "delete all data"
/// cover the rows with no extra code.
enum DiaryStore {
    static let deviceId = "noop-diary"
    static let entryKey = "entry"
    static let gratitudeKey = "gratitude"
    static let tagPrefix = "tag:"

    /// Text worth storing: trimmed, nil when nothing is left.
    static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Journal rows to entries, newest day first. Blank text, unknown keys and days left empty are skipped.
    static func entries(from rows: [JournalEntry]) -> [DiaryEntry] {
        var byDay: [String: DiaryEntry] = [:]
        for row in rows {
            var entry = byDay[row.day] ?? DiaryEntry(day: row.day)
            switch row.question {
            case entryKey:
                entry.text = row.notes.flatMap(normalized) ?? ""
            case gratitudeKey:
                entry.gratitude = row.notes.flatMap(normalized) ?? ""
            default:
                guard row.question.hasPrefix(tagPrefix), row.answeredYes,
                      let tag = DiaryTag(rawValue: String(row.question.dropFirst(tagPrefix.count))) else { continue }
                entry.tags.insert(tag)
            }
            byDay[row.day] = entry
        }
        return byDay.values.filter { !$0.isEmpty }.sorted { $0.day > $1.day }
    }

    /// The rows that store `entry` (text, gratitude, and every tag yes/no), and the questions to delete.
    /// An empty entry writes nothing and deletes everything, so clearing a day leaves no "no" answers behind.
    static func rows(for entry: DiaryEntry) -> (upsert: [JournalEntry], delete: [String]) {
        let text = normalized(entry.text)
        let gratitude = normalized(entry.gratitude)
        let allTagKeys = DiaryTag.allCases.map(\.storageKey)
        guard text != nil || gratitude != nil || !entry.tags.isEmpty else {
            return ([], [entryKey, gratitudeKey] + allTagKeys)
        }
        var upsert: [JournalEntry] = []
        var delete: [String] = []
        if let text { upsert.append(JournalEntry(day: entry.day, question: entryKey, answeredYes: true, notes: text)) }
        else { delete.append(entryKey) }
        if let gratitude {
            upsert.append(JournalEntry(day: entry.day, question: gratitudeKey, answeredYes: true, notes: gratitude))
        } else {
            delete.append(gratitudeKey)
        }
        for tag in DiaryTag.allCases {
            upsert.append(JournalEntry(day: entry.day, question: tag.storageKey,
                                       answeredYes: entry.tags.contains(tag), notes: nil))
        }
        return (upsert, delete)
    }

    /// Tag rows as behaviour rows for the correlation insights (question renamed to `insightLabel`).
    /// Text and gratitude rows are dropped: they are not behaviours.
    ///
    /// The diary is written about the day it is written on, while journal rows follow the importer's
    /// wake-day convention (a row describes the day leading into that morning). So a tag written on day D
    /// becomes a behaviour row on D + 1, lining it up with the recovery and sleep it may have affected.
    static func insightRows(from rows: [JournalEntry]) -> [JournalEntry] {
        rows.compactMap { row in
            guard row.question.hasPrefix(tagPrefix),
                  let tag = DiaryTag(rawValue: String(row.question.dropFirst(tagPrefix.count))),
                  let wakeDay = nextDay(row.day) else { return nil }
            return JournalEntry(day: wakeDay, question: tag.insightLabel, answeredYes: row.answeredYes, notes: nil)
        }
    }

    /// The day key after `key` (yyyy-MM-dd), nil if it does not parse. Calendar arithmetic in UTC, so a
    /// daylight-saving change can never make it skip or repeat a day.
    static func nextDay(_ key: String) -> String? {
        guard let date = keyFormatter.date(from: key),
              let next = keyCalendar.date(byAdding: .day, value: 1, to: date) else { return nil }
        return keyFormatter.string(from: next)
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

    /// Diary entries of the last `days` days, newest first.
    func diaryEntries(days: Int = 4000) async -> [DiaryEntry] {
        DiaryStore.entries(from: await diaryRows(days: days))
    }

    /// Raw diary rows of the last `days` days.
    func diaryRows(days: Int = 4000) async -> [JournalEntry] {
        guard let store = await storeHandle() else { return [] }
        let now = Date()
        let from = Self.localDayKey(now.addingTimeInterval(-Double(days) * 86_400))
        let to = Self.localDayKey(now.addingTimeInterval(86_400))
        return (try? await store.journalEntries(deviceId: DiaryStore.deviceId, from: from, to: to)) ?? []
    }

    /// Save (or overwrite) one day. An empty entry removes the day.
    func saveDiary(_ entry: DiaryEntry) async {
        guard let store = await storeHandle() else { return }
        let plan = DiaryStore.rows(for: entry)
        if !plan.upsert.isEmpty {
            _ = try? await store.upsertJournal(plan.upsert, deviceId: DiaryStore.deviceId)
        }
        for question in plan.delete {
            _ = try? await store.deleteJournal(deviceId: DiaryStore.deviceId, day: entry.day, question: question)
        }
    }
}
