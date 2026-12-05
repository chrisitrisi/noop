import Foundation

/// One screen the iPhone tab bar can hold between Today and More (fork extra). Today and More are fixed:
/// Today is home, and More is where everything that is not on the bar stays reachable.
///
/// `tag` is the TabView tag `RootTabView` has always used for that screen; the tags stay literal so a
/// tab keeps its navigation path and scroll position (indexed by tag) when the bar is rearranged.
enum TabBarItem: String, CaseIterable, Identifiable {
    case trends, sleep, training, drinks, coach, analysis, diary

    var id: String { rawValue }

    var tag: Int {
        switch self {
        case .trends:   1
        case .sleep:    2
        case .coach:    3
        case .drinks:   5
        case .training: 6
        case .analysis: 7
        case .diary:    8
        }
    }

    /// The bar label. Same words the tabs and More rows already use, so no new strings.
    var title: String {
        switch self {
        case .trends:   String(localized: "Trends")
        case .sleep:    String(localized: "Sleep")
        case .training: String(localized: "Training")
        case .drinks:   String(localized: "Drinks")
        case .coach:    String(localized: "Coach")
        case .analysis: String(localized: "Analysis")
        case .diary:    String(localized: "Diary")
        }
    }

    var icon: String {
        switch self {
        case .trends:   "chart.line.uptrend.xyaxis"
        case .sleep:    "bed.double"
        case .training: "dumbbell.fill"
        case .drinks:   "drop.fill"
        case .coach:    "sparkles"
        case .analysis: "function"
        case .diary:    "book.closed"
        }
    }
}

/// Which screens sit on the iPhone tab bar, in order (fork extra). Stored as a CSV of raw values.
///
/// An iPhone tab bar shows five items; a sixth folds the last ones into a system "More" that collides with
/// NOOP's own More tab. With Today and More fixed, that leaves `maxItems` slots.
enum TabBarLayout {
    static let storageKey = "noop.fork.tabBar"
    static let maxItems = 3

    /// The bar before it was customisable, so an update does not rearrange anyone's tabs: Trends, Sleep,
    /// then the Training tab when it was on, else Coach, else Drinks.
    static func legacy(liftTab: Bool, coachEnabled: Bool) -> [TabBarItem] {
        [.trends, .sleep] + [liftTab ? .training : (coachEnabled ? .coach : .drinks)]
    }

    /// Known items in stored order, each once. Unknown entries (a newer build's item) are skipped.
    static func decode(_ csv: String) -> [TabBarItem] {
        var seen = Set<TabBarItem>()
        return csv.split(separator: ",").compactMap { part in
            guard let item = TabBarItem(rawValue: part.trimmingCharacters(in: .whitespaces)),
                  seen.insert(item).inserted else { return nil }
            return item
        }
    }

    static func encode(_ items: [TabBarItem]) -> String {
        items.map(\.rawValue).joined(separator: ",")
    }

    /// The bar to show. `csv` nil means never customised, which falls back to `legacy`. Coach is left out
    /// while the AI Coach is switched off (the switch turns the AI off, not only the tab), and the result
    /// never exceeds `maxItems`.
    static func resolve(csv: String?, coachEnabled: Bool, liftTab: Bool) -> [TabBarItem] {
        let items = csv.map(decode) ?? legacy(liftTab: liftTab, coachEnabled: coachEnabled)
        return Array(items.filter { coachEnabled || $0 != .coach }.prefix(maxItems))
    }

    /// The bar after tapping `item`: removed when it is on the bar, otherwise added at the end. Nil when it
    /// cannot be added because the bar is full.
    static func toggling(_ item: TabBarItem, in items: [TabBarItem]) -> [TabBarItem]? {
        if items.contains(item) { return items.filter { $0 != item } }
        guard items.count < maxItems else { return nil }
        return items + [item]
    }
}
