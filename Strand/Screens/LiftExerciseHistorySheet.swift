import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import WhoopStore

/// One exercise's history (fork extra): the trend of its best set, the last session, the session a week
/// before it for comparison, then every session with every set. Warm-ups are marked "W", as in the
/// session detail. Read-only; sets are edited from the session itself.
struct LiftExerciseHistorySheet: View {
    @EnvironmentObject var repo: Repository
    let exercise: String

    @State private var entries: [LiftExerciseHistoryEntry] = []
    @State private var loaded = false

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    private var unitSystem: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    var body: some View {
        ScreenScaffold(title: LocalizedStringKey(exercise)) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                if !loaded {
                    ComingSoon(what: "Reading the session…", symbol: "dumbbell")
                } else if let latest = entries.first {
                    if entries.count > 1 { trendCard }
                    entryCard(latest, heading: "Last time")
                    if let previous = LiftExerciseHistory.lastWeek(before: latest, in: entries) {
                        entryCard(previous, heading: "Last week", comparedTo: latest)
                    }
                    SectionHeader("All sessions")
                    ForEach(entries) { entryCard($0, heading: nil) }
                } else {
                    NoopCard {
                        Text("No sets logged for this exercise yet.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            }
        }
        #if os(iOS)
        .presentationDragIndicator(.visible)
        #else
        .frame(width: 560, height: 780)
        #endif
        .background(StrandPalette.surfaceBase)
        .task { await load() }
    }

    // MARK: Trend

    /// The best working set of each session, by estimated 1RM like everywhere else, as its weight.
    private var trendPoints: [TrendPoint] {
        entries.reversed().compactMap { entry in
            guard let kg = entry.summary?.bestWeightKg else { return nil }
            return TrendPoint(id: entry.id, date: entry.date,
                              weight: LiftFormat.display(fromKilograms: kg, system: unitSystem))
        }
    }

    private var trendCard: some View {
        NoopCard(tint: StrandPalette.effortColor) {
            VStack(alignment: .leading, spacing: NoopMetrics.rowSpacing) {
                Text("Top set").strandOverline()
                Chart(trendPoints) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Weight", point.weight))
                        .foregroundStyle(StrandPalette.effortColor)
                    PointMark(x: .value("Date", point.date), y: .value("Weight", point.weight))
                        .foregroundStyle(StrandPalette.effortColor)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 160)
                .accessibilityHidden(true)
            }
        }
    }

    // MARK: Sessions

    private func entryCard(_ entry: LiftExerciseHistoryEntry, heading: LocalizedStringKey?,
                           comparedTo newer: LiftExerciseHistoryEntry? = nil) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.rowSpacing) {
                if let heading { Text(heading).strandOverline() }
                HStack {
                    Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 0)
                    if let e1rm = entry.summary?.bestEstimatedOneRepMaxKg {
                        Text(String(localized: "≈ \(LiftFormat.weight(e1rm, system: unitSystem)) estimated 1RM"))
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                ForEach(entry.sets, id: \.id) { setRow($0) }
                if let newer, let delta = oneRepMaxDelta(from: entry, to: newer) {
                    Text(delta)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
        }
    }

    private func setRow(_ set: LiftSetRow) -> some View {
        HStack(spacing: NoopMetrics.gap) {
            Text(set.isWarmup ? String(localized: "W") : "\(set.setIndex)")
                .font(StrandFont.caption)
                .foregroundStyle(set.isWarmup ? StrandPalette.metricAmber : StrandPalette.effortColor)
                .frame(width: 24, alignment: .leading)
            Text(verbatim: setLine(set))
                .font(StrandFont.subhead)
                .foregroundStyle(set.isWarmup ? StrandPalette.textSecondary : StrandPalette.textPrimary)
                .monospacedDigit()
            Spacer(minLength: 0)
            if let rpe = set.rpe {
                Text(String(localized: "RPE \(LiftFormat.trim(rpe))"))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    /// "80 kg × 8", "Bodyweight × 12" style, from the same formatters the session uses.
    private func setLine(_ set: LiftSetRow) -> String {
        let weight = set.weightKg.map { LiftFormat.weight($0, system: unitSystem) }
        let reps = set.reps.map { "× \($0)" }
        return [weight, reps].compactMap { $0 }.joined(separator: " ")
    }

    /// How the newer session's best estimated 1RM compares with this one's, e.g. "+2.5 kg since".
    private func oneRepMaxDelta(from older: LiftExerciseHistoryEntry, to newer: LiftExerciseHistoryEntry) -> String? {
        guard let a = older.summary?.bestEstimatedOneRepMaxKg,
              let b = newer.summary?.bestEstimatedOneRepMaxKg else { return nil }
        let diff = b - a
        let sign = diff >= 0 ? "+" : "−"
        let amount = LiftFormat.weight(abs(diff), system: unitSystem)
        return String(localized: "Estimated 1RM since then: \(sign)\(amount)")
    }

    // MARK: Load

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        let now = Int(Date().timeIntervalSince1970)
        let sessions = ((try? await store.liftSessions(deviceId: repo.deviceId, fromTs: 0, toTs: now + 86_400)) ?? [])
            .filter { $0.endTs != nil }
        var setsBySession: [String: [LiftSetRow]] = [:]
        for session in sessions {
            setsBySession[session.id] = (try? await store.liftSets(sessionId: session.id)) ?? []
        }
        entries = LiftExerciseHistory.entries(exercise: exercise, sessions: sessions, setsBySession: setsBySession)
        loaded = true
    }
}

/// One session's best working set, in the reader's unit, for the trend chart.
private struct TrendPoint: Identifiable {
    let id: String
    let date: Date
    let weight: Double
}
