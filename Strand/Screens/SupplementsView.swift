import SwiftUI
import StrandDesign
import WhoopStore

/// The Supplements screen (fork extra): the wearer's own list (creatine, vitamins, protein powder…), a tick
/// per supplement for today, the last two weeks at a glance, streaks, and an optional morning reminder whose
/// "Taken" button ticks the whole list without opening the app. Everything stays on the device; see
/// `SupplementStore` for where it lives.
struct SupplementsView: View {
    @EnvironmentObject private var repo: Repository

    @State private var list: [Supplement] = SupplementStore.loadList()
    @State private var taken: [String: Set<String>] = [:]
    @State private var editing = false
    @State private var newName = ""
    @State private var newDose = ""
    @State private var reminderOn = SupplementReminder.isEnabled
    @State private var reminderTime = SupplementsView.time(fromMinute: SupplementReminder.minuteOfDay)
    @State private var showReminderDenied = false

    private static let historyDays = 14

    private var today: String { Repository.localDayKey(Date()) }
    private var ids: [String] { list.map(\.id) }

    var body: some View {
        ScreenScaffold(title: "Supplements", subtitle: "Tick off what you took today.") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                if list.isEmpty {
                    emptyCard
                } else {
                    todayCard
                    historySection
                }
                manageCard
                reminderCard
                Text("Self-tracking, not medical advice. Ask a doctor or pharmacist about doses and combinations.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: repo.refreshSeq) { await load() }
        .alert("Notifications are off for NOOP. Allow them in Settings to get the reminder.", isPresented: $showReminderDenied) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: - Today

    private var todayCard: some View {
        let done = SupplementStore.isDone(day: today, ids: ids, taken: taken)
        let streak = SupplementStore.streak(ids: ids, taken: taken, today: today)
        return NoopCard(tint: done ? StrandPalette.statusPositive : StrandPalette.accent) {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                HStack {
                    Text("Today").strandOverline()
                    Spacer()
                    if streak > 0 {
                        Text(verbatim: "🔥 " + String(localized: "Streak: \(streak)"))
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                ForEach(list) { item in
                    checkRow(item)
                }
                HStack {
                    if done {
                        Label("All taken", systemImage: "checkmark.seal.fill")
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.statusPositive)
                    } else {
                        Text(verbatim: String(localized: "\(takenToday) of \(list.count) taken"))
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                        Spacer()
                        Button("Take all") { takeAll() }
                            .buttonStyle(.plain)
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.accent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var takenToday: Int { list.filter { (taken[today] ?? []).contains($0.id) }.count }

    private func checkRow(_ item: Supplement) -> some View {
        let isTaken = (taken[today] ?? []).contains(item.id)
        return Button { toggle(item, taken: !isTaken) } label: {
            HStack(spacing: NoopMetrics.gap) {
                Image(systemName: isTaken ? "checkmark.circle.fill" : "circle")
                    .font(StrandFont.headline)
                    .foregroundStyle(isTaken ? StrandPalette.statusPositive : StrandPalette.textTertiary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: item.name)
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                    if !item.dose.isEmpty {
                        Text(verbatim: item.dose)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: item.name))
        .accessibilityAddTraits(isTaken ? .isSelected : [])
    }

    // MARK: - History

    private var historySection: some View {
        let days = SupplementStore.recentDays(endingAt: today, count: Self.historyDays)
        return VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Last 14 days")
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                    ForEach(list) { item in
                        let streak = SupplementStore.streak(ids: [item.id], taken: taken, today: today)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(verbatim: item.name)
                                    .font(StrandFont.subhead)
                                    .foregroundStyle(StrandPalette.textPrimary)
                                Spacer()
                                Text(verbatim: String(localized: "Streak: \(streak)"))
                                    .font(StrandFont.captionNumber)
                                    .foregroundStyle(StrandPalette.textTertiary)
                            }
                            HStack(spacing: 4) {
                                ForEach(days, id: \.self) { day in
                                    let hit = (taken[day] ?? []).contains(item.id)
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(hit ? StrandPalette.statusPositive : StrandPalette.surfaceInset)
                                        .overlay(RoundedRectangle(cornerRadius: 3)
                                            .strokeBorder(day == today ? StrandPalette.hairlineStrong
                                                                       : StrandPalette.hairline, lineWidth: 1))
                                        .frame(height: 16)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: daysLabel(item.id, days)))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// "9 of 14 days" for the strip's accessibility label.
    private func daysLabel(_ id: String, _ days: [String]) -> String {
        let hits = days.filter { (taken[$0] ?? []).contains(id) }.count
        return String(localized: "\(hits) of \(days.count) days")
    }

    // MARK: - Manage

    private var emptyCard: some View {
        NoopCard(tint: StrandPalette.accent) {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                Text("What do you take?")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("Add your supplements below, then tick them off each morning.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Starter names not on the list yet, localised.
    private var openSuggestions: [String] {
        let have = Set(list.map { $0.name.lowercased() })
        return SupplementStore.suggestions
            .map { String(localized: String.LocalizationValue($0)) }
            .filter { !have.contains($0.lowercased()) }
    }

    private var manageCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                HStack {
                    Text("Your supplements").strandOverline()
                    Spacer()
                    if !list.isEmpty {
                        Button(editing ? LocalizedStringKey("Done") : LocalizedStringKey("Edit")) { editing.toggle() }
                            .buttonStyle(.plain)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.accent)
                    }
                }
                if editing {
                    ForEach(list) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: item.name)
                                    .font(StrandFont.body)
                                    .foregroundStyle(StrandPalette.textPrimary)
                                if !item.dose.isEmpty {
                                    Text(verbatim: item.dose)
                                        .font(StrandFont.caption)
                                        .foregroundStyle(StrandPalette.textTertiary)
                                }
                            }
                            Spacer()
                            Button { remove(item) } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(StrandPalette.stressBright)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Remove"))
                        }
                    }
                }
                HStack(spacing: 8) {
                    field("Name, e.g. Creatine", text: $newName)
                    field("Dose", text: $newDose)
                        .frame(maxWidth: 110)
                    Button { add(name: newName, dose: newDose) } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(StrandFont.headline)
                            .foregroundStyle(SupplementStore.normalized(newName) == nil
                                             ? StrandPalette.textTertiary : StrandPalette.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(SupplementStore.normalized(newName) == nil)
                    .accessibilityLabel(Text("Add"))
                }
                if !openSuggestions.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], alignment: .leading,
                              spacing: 8) {
                        ForEach(openSuggestions, id: \.self) { name in
                            Button { add(name: name, dose: "") } label: {
                                Text(verbatim: "+ " + name)
                                    .font(StrandFont.caption)
                                    .foregroundStyle(StrandPalette.textSecondary)
                                    .lineLimit(1)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity)
                                    .background(Capsule().fill(StrandPalette.surfaceInset))
                                    .overlay(Capsule().strokeBorder(StrandPalette.hairline, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func field(_ placeholder: LocalizedStringKey, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .font(StrandFont.body)
            .foregroundStyle(StrandPalette.textPrimary)
            .textFieldStyle(.plain)
            .padding(NoopMetrics.cardPadding / 2)
            .background(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius / 2)
                .fill(StrandPalette.surfaceInset))
            .onSubmit { add(name: newName, dose: newDose) }
    }

    // MARK: - Reminder

    private var reminderCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                Toggle(isOn: $reminderOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Morning reminder")
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text("Only on days you have not ticked everything yet. Press \"Taken\" right in the notification.")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                .onChangeCompat(of: reminderOn) { on in
                    guard on != SupplementReminder.isEnabled else { return }
                    SupplementReminder.setEnabled(on, doneDays: doneDays) { ok in
                        if !ok {
                            reminderOn = false
                            showReminderDenied = true
                        }
                    }
                }
                if reminderOn {
                    DatePicker("Time", selection: $reminderTime, displayedComponents: .hourAndMinute)
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .onChangeCompat(of: reminderTime) { t in
                            SupplementReminder.setMinuteOfDay(Self.minute(of: t), doneDays: doneDays)
                        }
                }
            }
        }
    }

    private var doneDays: Set<String> { SupplementStore.doneDays(ids: ids, taken: taken) }

    static func time(fromMinute minute: Int) -> Date {
        Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
    }

    static func minute(of date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    // MARK: - Actions

    private func load() async {
        list = SupplementStore.loadList()
        taken = SupplementStore.taken(from: await repo.supplementRows(days: 60))
        SupplementReminder.reschedule(doneDays: doneDays)
    }

    private func toggle(_ item: Supplement, taken isTaken: Bool) {
        let day = today
        // Optimistic: the tick shows at once, the write follows.
        if isTaken { taken[day, default: []].insert(item.id) } else { taken[day]?.remove(item.id) }
        Task {
            await repo.setSupplement(item, taken: isTaken, day: day)
            await load()
        }
    }

    private func takeAll() {
        let day = today
        taken[day, default: []].formUnion(ids)
        Task {
            await repo.takeAllSupplements(day: day)
            await load()
        }
    }

    private func add(name: String, dose: String) {
        guard let clean = SupplementStore.normalized(name) else { return }
        list.append(Supplement(name: clean, dose: SupplementStore.normalized(dose) ?? ""))
        SupplementStore.saveList(list)
        newName = ""
        newDose = ""
        SupplementReminder.reschedule(doneDays: doneDays)
    }

    /// Takes a supplement off the list. Its past ticks stay in the history store.
    private func remove(_ item: Supplement) {
        list.removeAll { $0.id == item.id }
        SupplementStore.saveList(list)
        if list.isEmpty { editing = false }
        SupplementReminder.reschedule(doneDays: doneDays)
    }
}
