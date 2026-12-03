import SwiftUI
import StrandDesign

/// A saved Analysis script. Stored locally as JSON in UserDefaults; never synced, never exported except
/// through the wearer's own copy/paste.
struct AnalysisScript: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var code: String
}

/// Persistence for the wearer's scripts. A JSON string under one key, so `@AppStorage` can hold it.
enum AnalysisScriptStore {
    static let storageKey = "noop.analysis.scripts"
    static let selectedKey = "noop.analysis.selected"

    static func decode(_ json: String) -> [AnalysisScript] {
        guard let data = json.data(using: .utf8),
              let scripts = try? JSONDecoder().decode([AnalysisScript].self, from: data) else { return [] }
        return scripts
    }

    static func encode(_ scripts: [AnalysisScript]) -> String {
        guard let data = try? JSONEncoder().encode(scripts) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// The Analysis screen: write a short JavaScript program against the on-device database, run it, read
/// the answer. A generic answer to "how does X affect Y in MY data" questions, so each new question is a
/// script the wearer edits rather than a feature someone has to build. Read-only by construction (see
/// `AnalysisRunner`).
struct AnalysisView: View {
    @EnvironmentObject private var repo: Repository

    @AppStorage(AnalysisScriptStore.storageKey) private var scriptsJSON = ""
    @AppStorage(AnalysisScriptStore.selectedKey) private var selectedId = ""

    @State private var draft = ""
    @State private var result: AnalysisRunResult?
    @State private var running = false
    @State private var renaming = false
    @State private var renameText = ""
    @State private var showReference = false

    private var scripts: [AnalysisScript] { AnalysisScriptStore.decode(scriptsJSON) }
    private var current: AnalysisScript? {
        scripts.first(where: { $0.id == selectedId }) ?? scripts.first
    }

    var body: some View {
        ScreenScaffold(title: "Analysis",
                       subtitle: "Ask your own questions of your data, on \(Platform.deviceNounPhrase).") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                scriptBar
                editorCard
                outputSection
                referenceSection
            }
        }
        .onAppear(perform: seedIfNeeded)
        .onChangeCompat(of: selectedId) { _ in draft = current?.code ?? "" }
        .alert("Rename script", isPresented: $renaming) {
            TextField("Name", text: $renameText)
            Button("Save") { rename(to: renameText) }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Script picker

    private var scriptBar: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Script", selection: Binding(get: { current?.id ?? "" }, set: { select($0) })) {
                    ForEach(scripts) { s in Text(verbatim: s.name).tag(s.id) }
                }
                Divider()
                Menu("New from template") {
                    ForEach(AnalysisTemplates.all) { t in
                        Button(t.title) { addScript(from: t) }
                    }
                }
                Button("New empty script") { addScript(name: String(localized: "New script"), code: "") }
                if let current {
                    Divider()
                    Button("Rename") { renameText = current.name; renaming = true }
                    Button("Delete", role: .destructive) { delete(current) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "curlybraces")
                        .foregroundStyle(StrandPalette.accent)
                    Text(verbatim: current?.name ?? "")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
            Spacer(minLength: 8)
            Button {
                Task { await run() }
            } label: {
                if running {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Run", systemImage: "play.fill")
                }
            }
            .buttonStyle(.noopPrimary)
            .disabled(running || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    // MARK: - Editor

    private var editorCard: some View {
        NoopCard(padding: 0) {
            TextEditor(text: $draft)
                .font(StrandFont.mono(12))
                .foregroundStyle(StrandPalette.textPrimary)
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable)
                #endif
                .frame(minHeight: 260)
                .padding(NoopMetrics.cardPadding / 2)
                .onChangeCompat(of: draft) { code in save(code: code) }
                .accessibilityLabel("Script editor")
        }
    }

    // MARK: - Output

    @ViewBuilder private var outputSection: some View {
        if let result {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Result").strandOverline()
                    Spacer()
                    Text("\(result.durationMs) ms")
                        .font(StrandFont.captionNumber)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                NoopCard {
                    VStack(alignment: .leading, spacing: 12) {
                        if result.blocks.isEmpty {
                            Text("The script printed nothing. Use log() or table() to show results.")
                                .font(StrandFont.subhead)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                        ForEach(result.blocks) { block in
                            outputBlock(block)
                        }
                    }
                    .textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder private func outputBlock(_ block: AnalysisOutputBlock) -> some View {
        switch block.kind {
        case .text(let s):
            Text(verbatim: s)
                .font(StrandFont.mono(12))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .error(let s):
            Label {
                Text(verbatim: s).font(StrandFont.mono(12))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .foregroundStyle(StrandPalette.recovery000)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .table(let columns, let rows):
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        ForEach(columns.indices, id: \.self) { i in
                            Text(verbatim: columns[i])
                                .font(StrandFont.mono(11, weight: .semibold))
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(rows.indices, id: \.self) { r in
                        GridRow {
                            ForEach(rows[r].indices, id: \.self) { c in
                                Text(verbatim: rows[r][c])
                                    .font(StrandFont.mono(11))
                                    .foregroundStyle(StrandPalette.textPrimary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(.bottom, 4)
            }
        }
    }

    // MARK: - Reference

    private var referenceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.24)) { showReference.toggle() }
            } label: {
                HStack {
                    Text("Reference").strandOverline()
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .rotationEffect(.degrees(showReference ? 0 : -90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showReference {
                NoopCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Scripts are JavaScript and run only on this device. They can read your data but never change it. A run stops after 30 seconds.")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                        Text(verbatim: Self.referenceText)
                            .font(StrandFont.mono(11))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    /// The helper signatures, kept in one place next to the code they describe.
    static let referenceText = """
    daily(from?, to?)      days: recovery, strain, avgHrv, restingHr, totalSleepMin …
    workouts(fromTs?, toTs?)  startTs, endTs, sport, durationS, avgHr, maxHr, strain …
    sleeps(fromTs?, toTs?)    startTs, endTs, durationMin, day (wake day) …
    hr(fromTs, toTs)       heart-rate samples { ts, bpm }
    sql(query, ...params)  any read-only SQL; ? binds params
    tables(), columns(name)
    log(...), table(rows, columns?)
    day(ts), time(ts), ts('YYYY-MM-DD'), addDays(day, n)
    mean, median, stdev, sum, round(x, digits)
    NOOP.ids.raw / imported / computed / workouts / sleep
    Timestamps are unix seconds; days are local 'YYYY-MM-DD'.
    """

    // MARK: - Actions

    private func run() async {
        save(code: draft)
        guard let sources = repo.analysisSources() else {
            result = AnalysisRunResult(blocks: [AnalysisOutputBlock(id: 0, kind: .error(String(localized: "The database is not open yet. Try again in a moment.")))],
                                       durationMs: 0)
            return
        }
        running = true
        let output = await AnalysisRunner.run(script: draft, sources: sources)
        result = output
        running = false
    }

    private func seedIfNeeded() {
        if scripts.isEmpty {
            let t = AnalysisTemplates.eveningCardio
            let seed = AnalysisScript(id: UUID().uuidString, name: String(localized: "Evening cardio vs. recovery"), code: t.code)
            scriptsJSON = AnalysisScriptStore.encode([seed])
            selectedId = seed.id
        }
        draft = current?.code ?? ""
    }

    private func select(_ id: String) {
        save(code: draft)
        selectedId = id
        result = nil
    }

    private func addScript(from template: AnalysisTemplate) {
        let name: String
        switch template.id {
        case AnalysisTemplates.eveningCardio.id: name = String(localized: "Evening cardio vs. recovery")
        case AnalysisTemplates.recoveryOverview.id: name = String(localized: "Recovery, last 30 days")
        case AnalysisTemplates.hourlyHeartRate.id: name = String(localized: "Heart rate by hour of day (SQL)")
        default: name = String(localized: "What data is there?")
        }
        addScript(name: name, code: template.code)
    }

    private func addScript(name: String, code: String) {
        save(code: draft)
        let script = AnalysisScript(id: UUID().uuidString, name: name, code: code)
        scriptsJSON = AnalysisScriptStore.encode(scripts + [script])
        selectedId = script.id
        draft = code
        result = nil
    }

    private func save(code: String) {
        guard let id = current?.id else { return }
        var all = scripts
        guard let i = all.firstIndex(where: { $0.id == id }), all[i].code != code else { return }
        all[i].code = code
        scriptsJSON = AnalysisScriptStore.encode(all)
    }

    private func rename(to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let id = current?.id else { return }
        var all = scripts
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].name = trimmed
        scriptsJSON = AnalysisScriptStore.encode(all)
    }

    private func delete(_ script: AnalysisScript) {
        let remaining = scripts.filter { $0.id != script.id }
        scriptsJSON = AnalysisScriptStore.encode(remaining)
        selectedId = remaining.first?.id ?? ""
        draft = remaining.first?.code ?? ""
        result = nil
        if remaining.isEmpty { seedIfNeeded() }
    }
}
