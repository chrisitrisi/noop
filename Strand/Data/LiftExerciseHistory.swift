import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Per-exercise history (fork extra)
//
// "What did I lift on this exercise last time, and last week?" Built from the Lift Log's own sessions
// and sets, live and imported alike, with the same per-exercise summary the session detail shows
// (`LiftMetrics.perExercise`), so the two can never rank a "best set" differently.

/// One session's sets for one exercise.
struct LiftExerciseHistoryEntry: Identifiable, Equatable {
    let session: LiftSessionRow
    /// That exercise's sets in the session, warm-ups first, then in set order.
    let sets: [LiftSetRow]
    var id: String { session.id }
    var summary: LiftMetrics.ExerciseSummary? { LiftMetrics.perExercise(sets).first }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(session.startTs)) }
}

/// One exercise in the list of everything ever logged.
struct LiftExerciseOverview: Identifiable, Equatable {
    let name: String
    let lastTs: Int
    let sessionCount: Int
    var id: String { name }
}

enum LiftExerciseHistory {
    /// The sessions that contain `exercise`, newest first. A set with zero reps was not done (it is how
    /// a finished session keeps discarded sets) and is left out, as everywhere else in the Lift Log.
    static func entries(exercise: String, sessions: [LiftSessionRow],
                        setsBySession: [String: [LiftSetRow]]) -> [LiftExerciseHistoryEntry] {
        sessions
            .compactMap { session -> LiftExerciseHistoryEntry? in
                let sets = (setsBySession[session.id] ?? [])
                    .filter { $0.exercise == exercise && LiftMetrics.isPerformed(reps: $0.reps) }
                    .sorted { ($0.isWarmup ? 0 : 1, $0.setIndex, $0.ord) < ($1.isWarmup ? 0 : 1, $1.setIndex, $1.ord) }
                return sets.isEmpty ? nil : LiftExerciseHistoryEntry(session: session, sets: sets)
            }
            .sorted { $0.session.startTs > $1.session.startTs }
    }

    /// Every exercise with at least one performed set, most recently trained first.
    static func overview(sessions: [LiftSessionRow], setsBySession: [String: [LiftSetRow]]) -> [LiftExerciseOverview] {
        var last: [String: Int] = [:]
        var count: [String: Int] = [:]
        for session in sessions {
            let names = Set((setsBySession[session.id] ?? [])
                .filter { !$0.exercise.isEmpty && LiftMetrics.isPerformed(reps: $0.reps) }
                .map(\.exercise))
            for name in names {
                last[name] = max(last[name] ?? 0, session.startTs)
                count[name, default: 0] += 1
            }
        }
        return last.map { LiftExerciseOverview(name: $0.key, lastTs: $0.value, sessionCount: count[$0.key] ?? 0) }
            .sorted { ($0.lastTs, $1.name) > ($1.lastTs, $0.name) }
    }

    /// The newest entry from at least six days before `latest`: "the same day last week" for a weekly
    /// plan, without needing the exact weekday. Nil when there is none that old.
    static func lastWeek(before latest: LiftExerciseHistoryEntry,
                         in entries: [LiftExerciseHistoryEntry]) -> LiftExerciseHistoryEntry? {
        let cutoff = latest.session.startTs - 6 * 86_400
        return entries.first { $0.session.startTs <= cutoff }
    }
}
