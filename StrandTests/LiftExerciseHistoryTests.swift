import XCTest
import WhoopStore
@testable import Strand

/// Pins the per-exercise history: which sessions belong to an exercise, the newest-first order, the
/// "last week" pick, and the list of exercises.
final class LiftExerciseHistoryTests: XCTestCase {
    private let day = 86_400

    private func session(_ id: String, daysAgo: Int) -> LiftSessionRow {
        let start = 1_800_000_000 - daysAgo * day
        return LiftSessionRow(id: id, deviceId: "d", startTs: start, endTs: start + 3_600,
                              sport: "Strength Training", programId: nil, programName: nil,
                              sessionRpe: nil, note: nil)
    }

    private func set(_ session: String, _ exercise: String, index: Int, kg: Double, reps: Int?,
                     warmup: Bool = false) -> LiftSetRow {
        LiftSetRow(id: "\(session)-\(exercise)-\(index)-\(warmup)", deviceId: "d", sessionId: session,
                   ord: index, exercise: exercise, primaryMuscle: nil, setIndex: index, weightKg: kg,
                   reps: reps, rpe: nil, isWarmup: warmup, startTs: nil, endTs: nil, restSec: nil, note: nil)
    }

    private var sessions: [LiftSessionRow] {
        [session("old", daysAgo: 14), session("week", daysAgo: 7), session("now", daysAgo: 0)]
    }

    private var sets: [String: [LiftSetRow]] {
        [
            "old": [set("old", "Bench", index: 1, kg: 75, reps: 8)],
            "week": [set("week", "Bench", index: 1, kg: 77.5, reps: 8),
                     set("week", "Squat", index: 1, kg: 100, reps: 5)],
            "now": [set("now", "Bench", index: 1, kg: 80, reps: 8),
                    set("now", "Bench", index: 1, kg: 40, reps: 10, warmup: true),
                    set("now", "Bench", index: 2, kg: 80, reps: 0)],
        ]
    }

    func testEntriesAreTheExercisesSessionsNewestFirst() {
        let entries = LiftExerciseHistory.entries(exercise: "Bench", sessions: sessions, setsBySession: sets)
        XCTAssertEqual(entries.map(\.id), ["now", "week", "old"])
    }

    func testWarmupsComeFirstAndUndoneSetsAreLeftOut() {
        let latest = LiftExerciseHistory.entries(exercise: "Bench", sessions: sessions, setsBySession: sets)[0]
        // The zero-rep set is how a session keeps a discarded set; it was not lifted.
        XCTAssertEqual(latest.sets.map(\.isWarmup), [true, false])
        XCTAssertEqual(latest.summary?.bestWeightKg, 80)
    }

    func testLastWeekIsTheNewestSessionAtLeastSixDaysOlder() {
        let entries = LiftExerciseHistory.entries(exercise: "Bench", sessions: sessions, setsBySession: sets)
        XCTAssertEqual(LiftExerciseHistory.lastWeek(before: entries[0], in: entries)?.id, "week")
    }

    func testNoLastWeekWhenNothingIsThatOld() {
        let entries = LiftExerciseHistory.entries(exercise: "Squat", sessions: sessions, setsBySession: sets)
        XCTAssertNil(LiftExerciseHistory.lastWeek(before: entries[0], in: entries))
    }

    func testOverviewListsEveryExerciseMostRecentFirst() {
        let overview = LiftExerciseHistory.overview(sessions: sessions, setsBySession: sets)
        XCTAssertEqual(overview.map(\.name), ["Bench", "Squat"])
        XCTAssertEqual(overview.first?.sessionCount, 3)
    }
}
