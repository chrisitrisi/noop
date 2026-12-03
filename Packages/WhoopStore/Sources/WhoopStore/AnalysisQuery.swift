import Foundation
import GRDB

/// One cell of an Analysis query result, reduced to the JSON-compatible kinds a script runtime can hold.
/// Blobs are never handed out (raw strap frames are large and meaningless to a script); they surface as
/// a short placeholder so a `SELECT *` over a blob-carrying table still returns a readable row.
public enum AnalysisValue: Equatable, Sendable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
}

/// The result of one read-only Analysis query: column names in SELECT order, plus up to `limit` rows.
/// `truncated` is true when the statement produced more rows than the cap, so the caller can say so
/// rather than silently presenting a partial answer as complete.
public struct AnalysisQueryResult: Equatable, Sendable {
    public let columns: [String]
    public let rows: [[AnalysisValue]]
    public let truncated: Bool
}

public enum AnalysisQueryError: Error, Equatable, LocalizedError {
    /// The statement would modify the database (INSERT/UPDATE/DELETE/DDL/a writing PRAGMA). The Analysis
    /// surface is read-only by contract; it never writes, so a script cannot damage stored history.
    case notReadOnly
    /// More than one statement was supplied. Only the first would run, which would hide the rest.
    case multipleStatements

    public var errorDescription: String? {
        switch self {
        case .notReadOnly: return "Only read-only queries (SELECT / WITH) are allowed."
        case .multipleStatements: return "Run one statement per sql() call."
        }
    }
}

extension WhoopStore {
    /// Hard ceiling on rows one Analysis query may return, whatever the caller asks for. A script that
    /// needs more aggregates in SQL (GROUP BY, AVG) instead of pulling every HR sample into memory.
    public static let analysisMaxRows = 200_000

    /// Run one user-authored, READ-ONLY SQL statement for the Analysis screen and return its rows.
    ///
    /// Two independent guards keep this read-only: the statement is rejected up front unless SQLite itself
    /// reports it as read-only (`sqlite3_stmt_readonly`), and it runs inside a GRDB `read`, whose
    /// connection refuses writes. Synchronous and `nonisolated` on purpose: the script runtime calls it
    /// from its own background thread through a synchronous bridge, and the GRDB writer is `Sendable`
    /// and serialises its own access, so this never touches the actor's state.
    public nonisolated func analysisQuery(sql: String,
                                          arguments: [AnalysisValue] = [],
                                          limit: Int = WhoopStore.analysisMaxRows) throws -> AnalysisQueryResult {
        try Self.runAnalysisQuery(on: dbWriter, sql: sql, arguments: arguments, limit: limit)
    }

    static func runAnalysisQuery(on reader: any DatabaseReader, sql: String,
                                 arguments: [AnalysisValue], limit: Int) throws -> AnalysisQueryResult {
        let cap = max(1, min(limit, analysisMaxRows))
        return try reader.read { db in
            var statements = try db.allStatements(sql: sql)
            guard let statement = try statements.next() else {
                return AnalysisQueryResult(columns: [], rows: [], truncated: false)
            }
            guard try statements.next() == nil else { throw AnalysisQueryError.multipleStatements }
            guard statement.isReadOnly else { throw AnalysisQueryError.notReadOnly }

            let bound: [DatabaseValueConvertible?] = arguments.map { value in
                switch value {
                case .null: return nil
                case .int(let i): return i
                case .double(let d): return d
                case .text(let s): return s
                }
            }
            statement.arguments = StatementArguments(bound)

            let columns = statement.columnNames
            var rows: [[AnalysisValue]] = []
            var truncated = false
            let cursor = try Row.fetchCursor(statement)
            while let row = try cursor.next() {
                if rows.count == cap { truncated = true; break }
                rows.append(row.databaseValues.map(Self.analysisValue))
            }
            return AnalysisQueryResult(columns: columns, rows: rows, truncated: truncated)
        }
    }

    private static func analysisValue(_ dbValue: DatabaseValue) -> AnalysisValue {
        switch dbValue.storage {
        case .null: return .null
        case .int64(let i): return .int(i)
        case .double(let d): return .double(d)
        case .string(let s): return .text(s)
        case .blob(let data): return .text("<blob \(data.count) bytes>")
        }
    }
}
