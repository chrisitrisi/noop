import XCTest
import WhoopStore
@testable import Strand

/// Pins the set-per-row CSV import into the Lift Log: grouping into sessions, warm-ups, units, set
/// numbering, quoting, and the stable ids that make a second import overwrite instead of duplicate.
final class LiftLogImportTests: XCTestCase {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    private let csv = """
    title,start_time,end_time,exercise_title,set_index,set_type,weight_kg,reps,rpe
    Push A,2026-11-24 18:00:00,2026-11-24 19:05:00,Bench Press,0,warmup,40,10,
    Push A,2026-11-24 18:00:00,2026-11-24 19:05:00,Bench Press,1,normal,80,8,8
    Push A,2026-11-24 18:00:00,2026-11-24 19:05:00,Bench Press,2,normal,80,7,9
    Push A,2026-11-24 18:00:00,2026-11-24 19:05:00,"Dips, weighted",0,normal,10,12,
    Push A,2026-12-01 18:00:00,2026-12-01 19:00:00,Bench Press,0,normal,82.5,8,
    """

    func testRowsAreGroupedIntoSessionsByStartAndTitle() {
        let result = LiftLogImport.parse(csv: csv, timeZone: berlin)
        XCTAssertEqual(result.sessions.count, 2)
        XCTAssertEqual(result.skippedRows, 0)
        XCTAssertEqual(result.sessions[0].sets.count, 4)
        XCTAssertEqual(result.sessions[0].title, "Push A")
    }

    func testTimesAreReadInTheGivenZone() {
        let first = LiftLogImport.parse(csv: csv, timeZone: berlin).sessions[0]
        // 18:00 in Berlin in November is 17:00 UTC.
        XCTAssertEqual(first.start, Date(timeIntervalSince1970: 1_795_539_600 + 0))
        XCTAssertEqual(first.end?.timeIntervalSince(first.start), 65 * 60)
    }

    func testWarmupsUnitsAndQuotedNamesSurvive() {
        let sets = LiftLogImport.parse(csv: csv, timeZone: berlin).sessions[0].sets
        XCTAssertTrue(sets[0].isWarmup)
        XCTAssertFalse(sets[1].isWarmup)
        XCTAssertEqual(sets[1].weightKg, 80)
        XCTAssertEqual(sets[1].reps, 8)
        XCTAssertEqual(sets[1].rpe, 8)
        XCTAssertNil(sets[0].rpe)
        XCTAssertEqual(sets[3].exercise, "Dips, weighted")
    }

    func testTheFilesZeroBasedSetIndexBecomesOneBased() {
        let sets = LiftLogImport.parse(csv: csv, timeZone: berlin).sessions[0].sets
        XCTAssertEqual(sets.map(\.setIndex), [1, 2, 3, 1])
    }

    func testPoundsAreConvertedAndMissingSetIndexIsCountedPerExercise() {
        let lb = """
        title,start_time,exercise_title,weight_lb,reps
        Legs,2026-11-25 07:30:00,Squat,225,5
        Legs,2026-11-25 07:30:00,Squat,225,5
        """
        let sets = LiftLogImport.parse(csv: lb, timeZone: berlin).sessions[0].sets
        XCTAssertEqual(sets[0].weightKg!, 102.058, accuracy: 0.001)
        XCTAssertEqual(sets.map(\.setIndex), [1, 2])
    }

    func testRowsWithoutATimeOrExerciseAreSkipped() {
        let broken = """
        title,start_time,exercise_title,weight_kg,reps
        A,not a date,Squat,100,5
        A,2026-11-25 07:30:00,,100,5
        A,2026-11-25 07:30:00,Squat,100,5
        """
        let result = LiftLogImport.parse(csv: broken, timeZone: berlin)
        XCTAssertEqual(result.skippedRows, 2)
        XCTAssertEqual(result.sessions.first?.sets.count, 1)
    }

    func testIdsAreStableSoASecondImportOverwrites() {
        let a = LiftLogImport.parse(csv: csv, timeZone: berlin).sessions[0]
        let b = LiftLogImport.parse(csv: csv, timeZone: berlin).sessions[0]
        let (sessionA, setsA) = LiftLogImport.rows(for: a, deviceId: "d", sport: "Strength Training")
        let (sessionB, setsB) = LiftLogImport.rows(for: b, deviceId: "d", sport: "Strength Training")
        XCTAssertEqual(sessionA.id, sessionB.id)
        XCTAssertEqual(setsA.map(\.id), setsB.map(\.id))
        XCTAssertNotEqual(LiftLogImport.sessionId(start: a.start, title: "Push A"),
                          LiftLogImport.sessionId(start: a.start, title: "Pull A"))
    }

    func testASessionWithoutAnEndIsStillFinished() {
        let noEnd = """
        title,start_time,exercise_title,weight_kg,reps
        A,2026-11-25 07:30:00,Squat,100,5
        """
        let session = LiftLogImport.parse(csv: noEnd, timeZone: berlin).sessions[0]
        let (row, sets) = LiftLogImport.rows(for: session, deviceId: "d", sport: "Strength Training")
        XCTAssertEqual(row.endTs, row.startTs)
        XCTAssertEqual(sets.first?.sessionId, row.id)
        XCTAssertEqual(row.sport, "Strength Training")
    }
}
