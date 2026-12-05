import XCTest
import WhoopStore
@testable import Strand

/// Pins the diary's storage mapping, its hand-off to the behaviour insights, and the reminder plan.
final class DiaryStoreTests: XCTestCase {

    func testBlankTextIsNotAnEntry() {
        XCTAssertNil(DiaryStore.normalized("  \n\t "))
        XCTAssertEqual(DiaryStore.normalized("  ein guter Tag \n"), "ein guter Tag")
    }

    func testRowsBecomeEntriesNewestFirst() {
        let rows = [
            JournalEntry(day: "2026-12-03", question: DiaryStore.entryKey, answeredYes: true, notes: "older"),
            JournalEntry(day: "2026-12-05", question: DiaryStore.entryKey, answeredYes: true, notes: " newest "),
            JournalEntry(day: "2026-12-05", question: DiaryStore.gratitudeKey, answeredYes: true, notes: "Sonne"),
            JournalEntry(day: "2026-12-05", question: "tag:calm", answeredYes: true, notes: nil),
            JournalEntry(day: "2026-12-05", question: "tag:sad", answeredYes: false, notes: nil),
            JournalEntry(day: "2026-12-04", question: DiaryStore.entryKey, answeredYes: true, notes: "   "),
            JournalEntry(day: "2026-12-04", question: "tag:sad", answeredYes: false, notes: nil),
            JournalEntry(day: "2026-12-04", question: "tag:bogus", answeredYes: true, notes: nil),
        ]
        XCTAssertEqual(DiaryStore.entries(from: rows), [
            DiaryEntry(day: "2026-12-05", text: "newest", gratitude: "Sonne", tags: [.calm]),
            DiaryEntry(day: "2026-12-03", text: "older"),
        ])
    }

    func testSavingWritesEveryTagSoUnchosenOnesCountAsNo() {
        let plan = DiaryStore.rows(for: DiaryEntry(day: "2026-12-05", text: " hi ", tags: [.anxious]))
        XCTAssertEqual(plan.delete, [DiaryStore.gratitudeKey])
        XCTAssertEqual(plan.upsert.first, JournalEntry(day: "2026-12-05", question: DiaryStore.entryKey,
                                                       answeredYes: true, notes: "hi"))
        let tagRows = plan.upsert.filter { $0.question.hasPrefix(DiaryStore.tagPrefix) }
        XCTAssertEqual(tagRows.count, DiaryTag.allCases.count)
        XCTAssertEqual(tagRows.filter(\.answeredYes).map(\.question), ["tag:anxious"])
    }

    func testAnEmptyDayDeletesEverything() {
        let plan = DiaryStore.rows(for: DiaryEntry(day: "2026-12-05", text: "  "))
        XCTAssertTrue(plan.upsert.isEmpty)
        XCTAssertEqual(plan.delete.count, 2 + DiaryTag.allCases.count)
    }

    func testTagsReachInsightsOnTheNextWakeDayOnly() {
        let rows = [
            JournalEntry(day: "2026-12-31", question: "tag:stressed", answeredYes: true, notes: nil),
            JournalEntry(day: "2026-12-31", question: "tag:calm", answeredYes: false, notes: nil),
            JournalEntry(day: "2026-12-31", question: DiaryStore.entryKey, answeredYes: true, notes: "text"),
        ]
        XCTAssertEqual(DiaryStore.insightRows(from: rows), [
            JournalEntry(day: "2027-01-01", question: "Felt stressed (diary)", answeredYes: true, notes: nil),
            JournalEntry(day: "2027-01-01", question: "Felt calm (diary)", answeredYes: false, notes: nil),
        ])
        XCTAssertEqual(DiaryStore.nextDay("2028-02-28"), "2028-02-29")
        XCTAssertNil(DiaryStore.nextDay("nope"))
    }

    func testDiaryKeepsItsOwnSource() {
        XCTAssertNotEqual(DiaryStore.deviceId, Repository.journalDeviceId)
        XCTAssertNotEqual(DiaryStore.deviceId, MoodStore.moodDeviceId)
    }

    @MainActor
    func testReminderSkipsPastMomentsAndWrittenDays() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Vienna")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 22))!
        let plan = DiaryReminder.plan(now: now, minuteOfDay: 21 * 60, writtenDays: ["2026-12-07"],
                                      horizon: 4, calendar: cal)
        // 5 Dec 21:00 is past, 7 Dec is written: 6 and 8 Dec remain.
        XCTAssertEqual(plan.map(\.day), ["2026-12-06", "2026-12-08"])
        XCTAssertEqual(plan.first?.fire.hour, 21)
        XCTAssertEqual(plan.first?.fire.minute, 0)
    }
}
