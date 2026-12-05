import XCTest
import WhoopStore
@testable import Strand

/// Pins the diary's row mapping: one entry per day, newest first, blank text and foreign keys skipped.
final class DiaryStoreTests: XCTestCase {

    func testBlankTextIsNotAnEntry() {
        XCTAssertNil(DiaryStore.normalized("  \n\t "))
        XCTAssertEqual(DiaryStore.normalized("  ein guter Tag \n"), "ein guter Tag")
    }

    func testRowsBecomeEntriesNewestFirst() {
        let rows = [
            JournalEntry(day: "2026-12-03", question: DiaryStore.entryKey, answeredYes: true, notes: "older"),
            JournalEntry(day: "2026-12-05", question: DiaryStore.entryKey, answeredYes: true, notes: " newest "),
            JournalEntry(day: "2026-12-04", question: DiaryStore.entryKey, answeredYes: true, notes: "   "),
            JournalEntry(day: "2026-12-04", question: "Did you feel stressed?", answeredYes: true, notes: "not diary"),
        ]
        XCTAssertEqual(DiaryStore.entries(from: rows), [
            DiaryEntry(day: "2026-12-05", text: "newest"),
            DiaryEntry(day: "2026-12-03", text: "older"),
        ])
    }

    func testDiaryKeepsItsOwnSource() {
        XCTAssertNotEqual(DiaryStore.deviceId, Repository.journalDeviceId)
        XCTAssertNotEqual(DiaryStore.deviceId, MoodStore.moodDeviceId)
    }
}
