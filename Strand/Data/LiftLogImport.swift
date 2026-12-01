import Foundation
import WhoopStore

// MARK: - Lift Log import (fork extra)
//
// Reads a set-per-row CSV in the Hevy column layout (title, start_time, end_time, exercise_title,
// set_index, set_type, weight_kg / weight_lb, reps, rpe) INTO the Lift Log: every set becomes a
// `LiftSetRow` under a `LiftSessionRow`, so imported history shows in the session list, in an
// exercise's history and as the grey "last time" numbers of the next session. (The Data Sources
// lifting import keeps only a session's totals as a workout row; that path is unchanged.)
//
// Ids are derived from the session's start and title, so importing the same file twice overwrites
// rather than duplicates. wger's "Export lifts for NOOP" writes exactly this layout.

/// One imported set, before it becomes a `LiftSetRow`.
struct LiftImportSet: Equatable {
    var exercise: String
    /// 1-based, like the Lift Log's own sets.
    var setIndex: Int
    var weightKg: Double?
    var reps: Int?
    var rpe: Double?
    var isWarmup: Bool
}

/// One imported session: the rows of the file that share a start time and title.
struct LiftImportSession: Equatable {
    var title: String?
    var start: Date
    var end: Date?
    var sets: [LiftImportSet]
}

enum LiftLogImport {
    struct Result: Equatable {
        var sessions: [LiftImportSession]
        /// Rows dropped for an unreadable time or a missing exercise name.
        var skippedRows: Int
    }

    static let poundsToKilograms = 0.45359237

    /// Hevy's zoneless timestamps (read in `timeZone`), plus ISO 8601 with an offset.
    private static let patterns = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "d MMM yyyy, HH:mm",
                                   "yyyy/MM/dd HH:mm:ss", "MM/dd/yyyy HH:mm:ss"]

    static func parseDate(_ raw: String, timeZone: TimeZone) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if let iso = ISO8601DateFormatter().date(from: text) { return iso }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = timeZone
        for pattern in patterns {
            fmt.dateFormat = pattern
            if let date = fmt.date(from: text) { return date }
        }
        return nil
    }

    /// RFC 4180 fields: commas and line breaks inside double quotes, `""` for a quote.
    static func csvRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
                } else {
                    field.append(c)
                }
            } else if c == "\"" {
                inQuotes = true
            } else if c == "," {
                row.append(field); field = ""
            } else if c == "\n" || c == "\r" {
                row.append(field); field = ""
                if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                row = []
            } else {
                field.append(c)
            }
            i += 1
        }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        return rows
    }

    static func parse(csv: String, timeZone: TimeZone = .current) -> Result {
        let rows = csvRows(csv)
        guard let header = rows.first else { return Result(sessions: [], skippedRows: 0) }
        let columns = Dictionary(header.enumerated().map {
            ($0.element.trimmingCharacters(in: .whitespaces).lowercased(), $0.offset)
        }, uniquingKeysWith: { first, _ in first })
        func cell(_ row: [String], _ names: String...) -> String? {
            for name in names {
                if let i = columns[name], i < row.count {
                    let value = row[i].trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { return value }
                }
            }
            return nil
        }
        func number(_ row: [String], _ names: String...) -> Double? {
            for name in names {
                if let i = columns[name], i < row.count,
                   let value = Double(row[i].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
                   value.isFinite {
                    return value
                }
            }
            return nil
        }

        var order: [String] = []
        var sessions: [String: LiftImportSession] = [:]
        var countsPerExercise: [String: [String: Int]] = [:]
        var skipped = 0
        for row in rows.dropFirst() {
            guard let startRaw = cell(row, "start_time", "start", "date"),
                  let start = parseDate(startRaw, timeZone: timeZone),
                  let exercise = cell(row, "exercise_title", "exercise_name", "exercise") else {
                skipped += 1
                continue
            }
            let title = cell(row, "title", "workout_name", "name")
            let key = "\(Int(start.timeIntervalSince1970))|\(title ?? "")"
            if sessions[key] == nil {
                order.append(key)
                sessions[key] = LiftImportSession(title: title, start: start, end: nil, sets: [])
            }
            if let endRaw = cell(row, "end_time", "end"), let end = parseDate(endRaw, timeZone: timeZone) {
                sessions[key]?.end = end
            }
            let setType = (cell(row, "set_type", "type") ?? "").lowercased()
            let isWarmup = ["warmup", "warm_up", "warm-up"].contains(setType)
            let weight = number(row, "weight_kg", "weight").map { max(0, $0) }
                ?? number(row, "weight_lb", "weight_lbs").map { max(0, $0) * poundsToKilograms }
            let reps = number(row, "reps", "rep_count").flatMap { (0...10_000).contains($0) ? Int($0) : nil }
            let rpe = number(row, "rpe").flatMap { (1...10).contains($0) ? $0 : nil }
            // The file's set_index is 0-based (Hevy); without one, sets are numbered per exercise.
            let running = (countsPerExercise[key]?[exercise] ?? 0) + 1
            countsPerExercise[key, default: [:]][exercise] = running
            let setIndex = number(row, "set_index").map { Int($0) + 1 } ?? running
            sessions[key]?.sets.append(LiftImportSet(exercise: exercise, setIndex: max(1, setIndex),
                                                     weightKg: weight, reps: reps, rpe: rpe, isWarmup: isWarmup))
        }
        return Result(sessions: order.compactMap { sessions[$0] }, skippedRows: skipped)
    }

    /// Stable id for an imported session, so a second import of the same file overwrites the first.
    static func sessionId(start: Date, title: String?) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for unit in (title ?? "").utf16 {
            hash ^= UInt64(unit)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return "import-\(Int(start.timeIntervalSince1970))-\(String(hash, radix: 16))"
    }

    /// The Lift Log rows for one imported session. A session with no end time ends when it started:
    /// the session list treats an open-ended session as abandoned and would hide it.
    static func rows(for session: LiftImportSession, deviceId: String, sport: String) -> (LiftSessionRow, [LiftSetRow]) {
        let id = sessionId(start: session.start, title: session.title)
        let startTs = Int(session.start.timeIntervalSince1970)
        let endTs = max(startTs, Int((session.end ?? session.start).timeIntervalSince1970))
        let sessionRow = LiftSessionRow(id: id, deviceId: deviceId, startTs: startTs, endTs: endTs,
                                        sport: sport, programId: nil, programName: session.title,
                                        sessionRpe: nil, note: session.title)
        let setRows = session.sets.enumerated().map { ord, set in
            LiftSetRow(id: "\(id)-\(ord)", deviceId: deviceId, sessionId: id, ord: ord,
                       exercise: set.exercise, primaryMuscle: nil, setIndex: set.setIndex,
                       weightKg: set.weightKg, reps: set.reps, rpe: set.rpe, isWarmup: set.isWarmup,
                       startTs: nil, endTs: nil, restSec: nil, note: nil)
        }
        return (sessionRow, setRows)
    }
}
