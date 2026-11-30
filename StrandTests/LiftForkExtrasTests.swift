import XCTest
@testable import Strand
import WhoopStore

/// Fork extras on the Lift Log: the optional warm-up set and the weekday program suggestion.
final class LiftForkExtrasTests: XCTestCase {

    private let t0 = 1_700_000_000

    private func plan() -> [LiftPlanItem] {
        [
            LiftPlanItem(exercise: "Bench press", primaryMuscle: .chest, secondaryMuscles: [.triceps],
                         targetSets: 2, restSec: 120, targetRepsLow: 8, targetWeightKg: 60,
                         offersWarmup: true),
            LiftPlanItem(exercise: "Incline dumbbell press", primaryMuscle: .chest,
                         targetSets: 1, restSec: 90, targetRepsLow: 10, targetWeightKg: 22,
                         offersWarmup: true),
            LiftPlanItem(exercise: "Lat pulldown", primaryMuscle: .lats,
                         targetSets: 1, restSec: 90, targetRepsLow: 10, targetWeightKg: 50,
                         offersWarmup: true),
        ]
    }

    // MARK: - Warm-up

    func testWarmupIsSuggestedAtAboutFiftyFivePercentRounded() {
        let e = LiftSessionEngine(plan: plan(), startTs: t0)
        // 60 kg × 0.55 = 33 → nearest 2.5 = 32.5; reps follow the working set.
        XCTAssertEqual(e.carry(for: LiftSessionEngine.warmupSlot(0), lastSession: [:]),
                       LiftSetCarry(weightKg: 32.5, reps: 8))
        // 22 kg × 0.55 = 12.1 → whole kilos below 20 kg.
        XCTAssertEqual(e.carry(for: LiftSessionEngine.warmupSlot(1), lastSession: [:]).weightKg, 12)
    }

    func testBigButtonGoesThroughTheWarmupFirstAndRecordsItAsWarmup() {
        var e = LiftSessionEngine(plan: plan(), startTs: t0)
        e.advance(now: t0 + 10)
        XCTAssertEqual(e.stage, .working(LiftSlot(exerciseIndex: 0, setIndex: 0)))
        e.advance(now: t0 + 40)
        // A warm-up rests at most a minute.
        XCTAssertEqual(e.stage, .resting(LiftSlot(exerciseIndex: 0, setIndex: 0), endsAt: t0 + 100))
        XCTAssertEqual(e.sets.last?.isWarmup, true)
        XCTAssertEqual(e.completedWorkingSets, 0)
        e.advance(now: t0 + 100)
        XCTAssertEqual(e.stage, .working(LiftSlot(exerciseIndex: 0, setIndex: 1)))
    }

    func testWarmupIsLeftOutWhenTheMuscleIsAlreadyWarm() {
        var e = LiftSessionEngine(plan: plan(), startTs: t0)
        e.skipWarmup(exercise: 0)
        e.advance(now: t0)          // set 1 of bench
        XCTAssertEqual(e.stage, .working(LiftSlot(exerciseIndex: 0, setIndex: 1)))
        e.advance(now: t0 + 30); e.advance(now: t0 + 150)   // rest, set 2
        e.advance(now: t0 + 180); e.advance(now: t0 + 300)  // rest, next exercise
        // Chest is warm from bench: the incline press goes straight to its working set.
        XCTAssertTrue(e.muscleAlreadyWarm(exercise: 1))
        XCTAssertEqual(e.stage, .working(LiftSlot(exerciseIndex: 1, setIndex: 1)))
        e.advance(now: t0 + 330); e.advance(now: t0 + 420)
        // Lats are cold: the pulldown starts with its warm-up.
        XCTAssertEqual(e.stage, .working(LiftSlot(exerciseIndex: 2, setIndex: 0)))
    }

    func testSkippedWarmupIsNeverAnUnfinishedSetAndCanBeUndone() {
        var e = LiftSessionEngine(plan: plan(), startTs: t0)
        XCTAssertTrue(e.showsWarmup(exercise: 0))
        e.skipWarmup(exercise: 0)
        XCTAssertFalse(e.showsWarmup(exercise: 0))
        XCTAssertFalse(e.unperformedSlots.contains { $0.setIndex == 0 })
        e.undo()
        XCTAssertTrue(e.showsWarmup(exercise: 0))
    }

    func testNoWarmupWhenNotOffered() {
        var items = plan()
        for i in items.indices { items[i].offersWarmup = false }
        var e = LiftSessionEngine(plan: items, startTs: t0)
        e.advance(now: t0)
        XCTAssertEqual(e.stage, .working(LiftSlot(exerciseIndex: 0, setIndex: 1)))
    }

    func testWarmupOfferSurvivesThePersistenceRoundTrip() {
        let e = LiftSessionEngine(plan: plan(), startTs: t0)
        let snap = LiftSessionPersistence.snapshot(engine: e, programId: nil, programName: nil,
                                                   pendingValues: [:], pendingWarmups: [])
        XCTAssertEqual(LiftSessionPersistence.engine(from: snap).plan.map(\.offersWarmup), [true, true, true])
    }

    // MARK: - Today's program

    func testWeekdayIsReadFromTheProgramName() {
        let programs = [(id: "a", name: "Mo Unterkoerper A"), (id: "b", name: "Di Oberkoerper A"),
                        (id: "c", name: "Do Unterkoerper B"), (id: "d", name: "Sa Oberkoerper B"),
                        (id: "e", name: "So Lauf + Rumpf")]
        XCTAssertEqual(LiftTodayProgram.suggestion(weekday: 3, programs: programs, pins: [:]), "b")
        XCTAssertEqual(LiftTodayProgram.suggestion(weekday: 1, programs: programs, pins: [:]), "e")
        XCTAssertNil(LiftTodayProgram.suggestion(weekday: 4, programs: programs, pins: [:]))
        XCTAssertTrue(LiftTodayProgram.nameMatches("Tuesday upper", weekday: 3))
        XCTAssertTrue(LiftTodayProgram.nameMatches("Oberkörper (Dienstag)", weekday: 3))
        XCTAssertFalse(LiftTodayProgram.nameMatches("Push Do it", weekday: 5))
    }

    func testAPinBeatsTheNameAndSurvivesEncoding() {
        let programs = [(id: "a", name: "Mo Unterkoerper A"), (id: "x", name: "Ganzkörper")]
        let pins = LiftTodayProgram.decodePins(LiftTodayProgram.encodePins([2: "x"]))
        XCTAssertEqual(LiftTodayProgram.suggestion(weekday: 2, programs: programs, pins: pins), "x")
        // A pin to a program that no longer exists falls back to the name.
        XCTAssertEqual(LiftTodayProgram.suggestion(weekday: 2, programs: programs, pins: [2: "gone"]), "a")
    }
}
