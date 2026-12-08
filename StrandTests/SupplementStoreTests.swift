import XCTest
import WhoopStore
@testable import Strand

/// Pins the supplement tracker's storage mapping, streak rules, list persistence and the reminder plan.
final class SupplementStoreTests: XCTestCase {

    private func took(_ day: String, _ id: String, _ yes: Bool = true) -> JournalEntry {
        JournalEntry(day: day, question: SupplementStore.question(for: id), answeredYes: yes, notes: nil)
    }

    func testRowsBecomeTicksPerDay() {
        let rows = [
            took("2026-12-07", "crea"),
            took("2026-12-07", "vitd"),
            took("2026-12-08", "crea"),
            took("2026-12-08", "vitd", false),
            JournalEntry(day: "2026-12-08", question: "entry", answeredYes: true, notes: "x"),
        ]
        XCTAssertEqual(SupplementStore.taken(from: rows), [
            "2026-12-07": ["crea", "vitd"],
            "2026-12-08": ["crea"],
        ])
    }

    func testTickRowKeepsTheNameForHistory() {
        let row = SupplementStore.row(day: "2026-12-08", supplement: Supplement(id: "crea", name: "Kreatin", dose: "5 g"))
        XCTAssertEqual(row, JournalEntry(day: "2026-12-08", question: "took:crea", answeredYes: true, notes: "Kreatin"))
    }

    func testDoneNeedsEveryIdAndANonEmptyList() {
        let taken: [String: Set<String>] = ["2026-12-08": ["crea"]]
        XCTAssertTrue(SupplementStore.isDone(day: "2026-12-08", ids: ["crea"], taken: taken))
        XCTAssertFalse(SupplementStore.isDone(day: "2026-12-08", ids: ["crea", "vitd"], taken: taken))
        XCTAssertFalse(SupplementStore.isDone(day: "2026-12-08", ids: [], taken: taken))
        XCTAssertEqual(SupplementStore.doneDays(ids: ["crea"], taken: taken), ["2026-12-08"])
    }

    func testStreakCountsBackFromTodayAndSurvivesAnOpenMorning() {
        let taken: [String: Set<String>] = [
            "2026-12-04": ["crea"],
            // 2026-12-05 missed
            "2026-12-06": ["crea"],
            "2026-12-07": ["crea"],
        ]
        // Today (08) not ticked yet: the run up to yesterday still counts.
        XCTAssertEqual(SupplementStore.streak(ids: ["crea"], taken: taken, today: "2026-12-08"), 2)
        var withToday = taken
        withToday["2026-12-08"] = ["crea"]
        XCTAssertEqual(SupplementStore.streak(ids: ["crea"], taken: withToday, today: "2026-12-08"), 3)
        // Yesterday missed too: the streak is gone.
        XCTAssertEqual(SupplementStore.streak(ids: ["crea"], taken: taken, today: "2026-12-09"), 0)
    }

    func testStreakCrossesMonthAndDaylightSavingBoundaries() {
        let taken: [String: Set<String>] = ["2026-02-28": ["a"], "2026-03-01": ["a"], "2026-03-28": ["a"],
                                            "2026-03-29": ["a"], "2026-03-30": ["a"]]
        XCTAssertEqual(SupplementStore.streak(ids: ["a"], taken: taken, today: "2026-03-01"), 2)
        XCTAssertEqual(SupplementStore.streak(ids: ["a"], taken: taken, today: "2026-03-30"), 3)
    }

    func testRecentDaysAreOldestFirst() {
        XCTAssertEqual(SupplementStore.recentDays(endingAt: "2026-12-02", count: 3),
                       ["2026-11-30", "2026-12-01", "2026-12-02"])
    }

    func testListRoundTripsThroughDefaults() {
        let name = "SupplementStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        XCTAssertEqual(SupplementStore.loadList(defaults: defaults), [])
        let list = [Supplement(id: "a", name: "Kreatin", dose: "5 g"), Supplement(id: "b", name: "Vitamin D")]
        SupplementStore.saveList(list, defaults: defaults)
        XCTAssertEqual(SupplementStore.loadList(defaults: defaults), list)
    }

    func testReminderPlanSkipsDoneDaysAndPastMornings() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Vienna")!
        // 2026-12-08 09:30 local: today's 08:00 is already past.
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9, minute: 30))!
        let plan = SupplementReminder.plan(now: now, minuteOfDay: 8 * 60, doneDays: ["2026-12-10"],
                                           horizon: 4, calendar: cal)
        XCTAssertEqual(plan.map(\.day), ["2026-12-09", "2026-12-11"])
        XCTAssertEqual(plan.first?.fire.hour, 8)
        XCTAssertEqual(plan.first?.fire.minute, 0)
    }

    func testReminderIdentifiersCarryTheirDay() {
        XCTAssertEqual(SupplementReminder.day(fromIdentifier: "supplement-reminder-2026-12-09"), "2026-12-09")
        XCTAssertEqual(SupplementReminder.day(fromIdentifier: "supplement-snooze-2026-12-09"), "2026-12-09")
        XCTAssertNil(SupplementReminder.day(fromIdentifier: "diary-reminder-2026-12-09"))
    }
}
