import XCTest
import GRDB
@testable import WhoopStore

/// The Analysis screen hands user-written SQL to the store. These pin its contract: reads work and come
/// back typed, writes of every shape are refused before they run, and the row cap is reported honestly.
final class AnalysisQueryTests: XCTestCase {

    private func seededStore() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        try await store.registryWriter.write { db in
            try db.execute(sql: """
                INSERT INTO workout (deviceId, startTs, endTs, sport, source, durationS, avgHr)
                VALUES ('my-whoop', 1000, 2800, 'Running', 'import', 1800, 142),
                       ('my-whoop', 5000, 6200, 'Cycling', 'import', 1200, NULL)
                """)
        }
        return store
    }

    func testSelectReturnsTypedRowsInColumnOrder() async throws {
        let store = try await seededStore()
        let result = try store.analysisQuery(
            sql: "SELECT sport, startTs, durationS, avgHr FROM workout WHERE deviceId = ? ORDER BY startTs",
            arguments: [.text("my-whoop")])
        XCTAssertEqual(result.columns, ["sport", "startTs", "durationS", "avgHr"])
        XCTAssertEqual(result.rows, [
            [.text("Running"), .int(1000), .double(1800), .int(142)],
            [.text("Cycling"), .int(5000), .double(1200), .null],
        ])
        XCTAssertFalse(result.truncated)
    }

    func testWithClauseIsAllowed() async throws {
        let store = try await seededStore()
        let result = try store.analysisQuery(
            sql: "WITH w AS (SELECT durationS FROM workout) SELECT COUNT(*) AS n FROM w")
        XCTAssertEqual(result.rows, [[.int(2)]])
    }

    func testWritesAreRefusedAndLeaveDataUntouched() async throws {
        let store = try await seededStore()
        for sql in ["DELETE FROM workout",
                    "UPDATE workout SET sport = 'x'",
                    "INSERT INTO workout (deviceId, startTs, endTs, sport, source) VALUES ('a', 1, 2, 'b', 'c')",
                    "DROP TABLE workout",
                    "CREATE TABLE evil (x INTEGER)"] {
            XCTAssertThrowsError(try store.analysisQuery(sql: sql), sql)
        }
        let count = try store.analysisQuery(sql: "SELECT COUNT(*) FROM workout")
        XCTAssertEqual(count.rows, [[.int(2)]])
    }

    func testMultipleStatementsAreRefused() async throws {
        let store = try await seededStore()
        XCTAssertThrowsError(try store.analysisQuery(sql: "SELECT 1; DELETE FROM workout")) { error in
            XCTAssertEqual(error as? AnalysisQueryError, .multipleStatements)
        }
    }

    func testRowCapReportsTruncation() async throws {
        let store = try await seededStore()
        let result = try store.analysisQuery(sql: "SELECT startTs FROM workout ORDER BY startTs", limit: 1)
        XCTAssertEqual(result.rows, [[.int(1000)]])
        XCTAssertTrue(result.truncated)
    }
}
