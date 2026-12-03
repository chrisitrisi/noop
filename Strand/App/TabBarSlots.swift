import SwiftUI

/// One screen the wearer can place in a configurable iPhone tab-bar slot.
///
/// Today (first) and More (last) are fixed: Today is the app's home, and More is the index that keeps
/// every screen reachable whatever the wearer removes from the bar. The three slots between them are
/// the wearer's choice.
enum TabBarChoice: String, CaseIterable, Identifiable {
    case none
    case trends, sleep, coach, analysis
    case workouts, hydration, live, health, stress, liftLog, breathe, explore

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .none: return "None"
        case .trends: return "Trends"
        case .sleep: return "Sleep"
        case .coach: return "Coach"
        case .analysis: return "Analysis"
        case .workouts: return "Workouts"
        case .hydration: return "Hydration"
        case .live: return "Live"
        case .health: return "Health"
        case .stress: return "Stress"
        case .liftLog: return "Lift Log"
        case .breathe: return "Breathe"
        case .explore: return "Explore"
        }
    }

    /// SF Symbols, matching each screen's existing More-list row where it has one.
    var icon: String {
        switch self {
        case .none: return "minus"
        case .trends: return "chart.line.uptrend.xyaxis"
        case .sleep: return "bed.double"
        case .coach: return "sparkles"
        case .analysis: return "function"
        case .workouts: return "figure.run"
        case .hydration: return "drop.fill"
        case .live: return "waveform.path.ecg"
        case .health: return "heart.text.square.fill"
        case .stress: return "bolt.heart.fill"
        case .liftLog: return "dumbbell.fill"
        case .breathe: return "wind"
        case .explore: return "square.grid.2x2.fill"
        }
    }
}

/// The wearer's tab-bar layout, persisted as a CSV of `TabBarChoice` raw values, one per slot.
///
/// The default reproduces the bar as it shipped before the slots existed (Trends, Sleep, Coach), so an
/// install that never opens the setting sees no change.
enum TabBarSlots {
    static let storageKey = "noop.tabBarSlots"
    static let slotCount = 3
    static let defaults: [TabBarChoice] = [.trends, .sleep, .coach]
    static let defaultCSV = encode(defaults)

    /// Always `slotCount` entries. An unreadable entry falls back to that slot's default; a screen
    /// listed twice keeps its first slot and the later one becomes `.none`, so a screen never shows two
    /// tabs.
    static func decode(_ csv: String) -> [TabBarChoice] {
        let parts = csv.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var out: [TabBarChoice] = []
        for i in 0..<slotCount {
            let parsed = i < parts.count ? TabBarChoice(rawValue: parts[i]) : nil
            var choice = parsed ?? defaults[i]
            if choice != .none && out.contains(choice) { choice = .none }
            out.append(choice)
        }
        return out
    }

    static func encode(_ slots: [TabBarChoice]) -> String {
        slots.map(\.rawValue).joined(separator: ",")
    }

    /// Put `choice` into `slot`. If that screen already sits in another slot, the two slots swap, so
    /// picking a screen never silently drops one the wearer had placed.
    static func assign(_ choice: TabBarChoice, toSlot slot: Int, in csv: String) -> String {
        var slots = decode(csv)
        guard slots.indices.contains(slot) else { return encode(slots) }
        if choice != .none, let other = slots.firstIndex(of: choice), other != slot {
            slots[other] = slots[slot]
        }
        slots[slot] = choice
        return encode(slots)
    }

    /// The slots that actually render a tab. Coach is only shown while the AI Coach master switch is on,
    /// exactly as the fixed Coach tab behaved before.
    static func visible(_ slots: [TabBarChoice], coachEnabled: Bool) -> [TabBarChoice?] {
        slots.map { choice in
            switch choice {
            case .none: return nil
            case .coach where !coachEnabled: return nil
            default: return choice
            }
        }
    }
}
