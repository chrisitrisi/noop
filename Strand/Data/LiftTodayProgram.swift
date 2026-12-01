import Foundation

/// Fork extra: which saved program to suggest for a given day.
///
/// A wearer who trains a fixed split ("Mo Unterkörper A", "Di Oberkörper A", …) should not have to
/// find the right program every time. The suggestion comes from, in order:
///   1. a program the wearer pinned to that weekday (long-press a program → "Suggest on <day>"),
///   2. a program whose NAME starts with that weekday — German or English, short or long
///      ("Di", "Di.", "Dienstag", "Tue", "Tuesday") — or names the day in full anywhere.
/// Nothing matching means no suggestion; every program stays startable from the list either way.
enum LiftTodayProgram {

    /// `@AppStorage` key for the pinned programs: "weekday=programId" pairs joined by ";".
    /// Weekday uses `Calendar` numbering (1 = Sunday … 7 = Saturday).
    static let pinsKey = "noop.fork.liftWeekdayPrograms"

    /// Day tokens per `Calendar` weekday. The short ones only match as a name's FIRST word, so an
    /// exercise-y word elsewhere in a name ("Do it") cannot pick a day; full names match anywhere.
    private static let shortTokens: [Int: Set<String>] = [
        1: ["so", "sun"], 2: ["mo", "mon"], 3: ["di", "tue", "tues"], 4: ["mi", "wed"],
        5: ["do", "thu", "thur", "thurs"], 6: ["fr", "fri"], 7: ["sa", "sat"],
    ]
    private static let fullTokens: [Int: Set<String>] = [
        1: ["sonntag", "sunday"], 2: ["montag", "monday"], 3: ["dienstag", "tuesday"],
        4: ["mittwoch", "wednesday"], 5: ["donnerstag", "thursday"], 6: ["freitag", "friday"],
        7: ["samstag", "sonnabend", "saturday"],
    ]

    /// The words of a name, lowercased, split on anything that is not a letter.
    static func words(_ name: String) -> [String] {
        name.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
    }

    /// Whether a program's name names this weekday.
    static func nameMatches(_ name: String, weekday: Int) -> Bool {
        let w = words(name)
        guard let first = w.first else { return false }
        if shortTokens[weekday]?.contains(first) == true { return true }
        let full = fullTokens[weekday] ?? []
        return w.contains { full.contains($0) }
    }

    static func decodePins(_ raw: String) -> [Int: String] {
        var out: [Int: String] = [:]
        for pair in raw.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, let day = Int(parts[0]), (1...7).contains(day), !parts[1].isEmpty else { continue }
            out[day] = parts[1]
        }
        return out
    }

    static func encodePins(_ pins: [Int: String]) -> String {
        pins.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
    }

    /// The suggested program id for `weekday` among `programs` (id, name), or nil.
    static func suggestion(weekday: Int, programs: [(id: String, name: String)], pins: [Int: String]) -> String? {
        if let pinned = pins[weekday], programs.contains(where: { $0.id == pinned }) { return pinned }
        return programs.first { nameMatches($0.name, weekday: weekday) }?.id
    }

    /// The weekday's localized full name ("Dienstag"), for labels.
    static func weekdayName(_ weekday: Int, calendar: Calendar = .current) -> String {
        let names = calendar.weekdaySymbols
        return names.indices.contains(weekday - 1) ? names[weekday - 1] : ""
    }
}

/// Fork extra: Lift Log preferences shared by the Lift Log screen and the session start.
enum LiftForkPrefs {
    /// Offer a warm-up set before each weighted exercise. Default ON.
    static let warmupKey = "noop.fork.liftWarmupSets"
    /// Show the Lift Log as its own tab in the iPhone tab bar. Default ON.
    static let tabKey = "noop.fork.liftTab"
}
