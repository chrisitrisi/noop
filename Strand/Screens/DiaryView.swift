import SwiftUI
import StrandDesign
import WhoopStore

/// The Diary screen (fork extra): a free-text entry per day, written beside that day's mood and the body's
/// own read of it (recovery, sleep, HRV). Mood is the same daily 1–5 check-in the Mind section stores
/// (`MoodStore`), so a face picked here and one picked under Insights are the same value. Everything stays
/// on the device; see `DiaryStore` for where the text lives.
struct DiaryView: View {
    @EnvironmentObject private var repo: Repository

    @State private var entries: [DiaryEntry] = []
    @State private var moods: [String: Int] = [:]
    /// The local day the editor is writing for. Today unless an earlier entry was opened for editing.
    @State private var day = Repository.localDayKey(Date())
    @State private var draft = ""
    /// The stored text of `day`, so Save only lights up for a real change.
    @State private var stored = ""

    private var today: String { Repository.localDayKey(Date()) }

    var body: some View {
        ScreenScaffold(title: "Diary", subtitle: "Write about your day, next to how your body did.") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                editorCard
                if !history.isEmpty { historySection }
                Text("Self-tracking, not a clinical assessment. If low mood persists, talk to a professional. You deserve support.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: repo.refreshSeq) { await load() }
    }

    /// Entries other than the one open in the editor.
    private var history: [DiaryEntry] { entries.filter { $0.day != day } }

    // MARK: - Editor

    private var editorCard: some View {
        NoopCard(tint: StrandPalette.restColor) {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                HStack {
                    Text(verbatim: Self.dayTitle(day)).strandOverline()
                    Spacer()
                    if day != today {
                        Button("Today") { open(today) }
                            .buttonStyle(.plain)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.restBright)
                    }
                }
                moodRow
                ZStack(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text("What's on your mind?")
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $draft)
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 160)
                        .accessibilityLabel("Diary entry")
                }
                .padding(NoopMetrics.cardPadding / 2)
                .background(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius / 2)
                    .fill(StrandPalette.surfaceInset))
                HStack {
                    bodyChips(day)
                    Spacer()
                    Button("Save") { save() }
                        .buttonStyle(.plain)
                        .font(StrandFont.headline)
                        .foregroundStyle(canSave ? StrandPalette.restBright : StrandPalette.textTertiary)
                        .disabled(!canSave)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var canSave: Bool {
        (DiaryStore.normalized(draft) ?? "") != stored
    }

    private var moodRow: some View {
        HStack(spacing: NoopMetrics.gap) {
            ForEach(MoodStore.scale, id: \.self) { value in
                let selected = moods[day] == value
                Button { pickMood(value) } label: {
                    Text(MoodStore.face(for: value))
                        .font(StrandFont.number(20))
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(Capsule().fill(
                            selected ? StrandPalette.restColor.opacity(0.16) : StrandPalette.surfaceInset))
                        .overlay(Capsule().strokeBorder(
                            selected ? StrandPalette.restBright : StrandPalette.hairline,
                            lineWidth: selected ? 1.5 : 1))
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel("\(MoodStore.label(for: value)), mood \(value) of 5")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    // MARK: - History

    private var historySection: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("History")
            ForEach(history) { entry in
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                        HStack(spacing: 8) {
                            if let mood = moods[entry.day] {
                                Text(MoodStore.face(for: mood))
                                    .accessibilityLabel(MoodStore.label(for: mood))
                            }
                            Text(verbatim: Self.dayTitle(entry.day)).strandOverline()
                            Spacer()
                            Button("Edit") { open(entry.day) }
                                .buttonStyle(.plain)
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.restBright)
                        }
                        Text(verbatim: entry.text)
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(8)
                            .fixedSize(horizontal: false, vertical: true)
                        bodyChips(entry.day)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: - Body context

    /// That day's recovery, sleep and HRV from the merged daily cache, the same rows the rest of the app reads.
    @ViewBuilder
    private func bodyChips(_ day: String) -> some View {
        if let d = repo.days.first(where: { $0.day == day }) {
            HStack(spacing: 6) {
                if let r = d.recovery {
                    chip("Recovery", "\(Int(r.rounded()))%", StrandPalette.recoveryColor(r))
                }
                if let s = d.totalSleepMin {
                    chip("Sleep", CoupledView.hoursMinutes(s), StrandPalette.textSecondary)
                }
                if let h = d.avgHrv {
                    chip("HRV", "\(Int(h.rounded())) ms", StrandPalette.textSecondary)
                }
            }
        }
    }

    private func chip(_ label: LocalizedStringKey, _ value: String, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            Text(verbatim: value).font(StrandFont.captionNumber).foregroundStyle(tint)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(StrandPalette.surfaceInset))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Actions

    private func load() async {
        let loaded = await repo.diaryEntries()
        let moodRows = await repo.moodSeries()
        entries = loaded
        moods = Dictionary(moodRows.map { ($0.day, Int($0.value.rounded())) }, uniquingKeysWith: { _, last in last })
        let current = loaded.first(where: { $0.day == day })?.text ?? ""
        // Keep unsaved typing across a background data refresh.
        if draft == stored { draft = current }
        stored = current
    }

    private func open(_ newDay: String) {
        day = newDay
        stored = entries.first(where: { $0.day == newDay })?.text ?? ""
        draft = stored
    }

    private func save() {
        let text = draft
        let target = day
        Task {
            await repo.saveDiary(day: target, text: text)
            await load()
        }
    }

    private func pickMood(_ value: Int) {
        moods[day] = value
        let target = day
        Task { await repo.saveMood(day: target, value: value) }
    }

    // MARK: - Formatting

    private static let keyParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// "Fri, 5 Dec" in the reader's locale; the raw key if it does not parse.
    static func dayTitle(_ key: String) -> String {
        guard let date = keyParser.date(from: key) else { return key }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
