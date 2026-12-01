#if os(iOS)
import SwiftUI
import StrandDesign

/// Settings > Tab bar (fork extra): choose which screens sit on the iPhone tab bar between Today and More,
/// and in which order. Tapping a screen adds it at the end or takes it off; whatever is not on the bar is
/// listed under More, so nothing becomes unreachable. Reads and writes the same `TabBarLayout` value
/// `RootTabView` builds the bar from, so this screen and the bar cannot disagree.
struct TabBarSettingsView: View {
    @AppStorage("noop.coachEnabled") private var coachEnabled = true
    @AppStorage(LiftForkPrefs.tabKey) private var liftTabEnabled = true
    @AppStorage(TabBarLayout.storageKey) private var tabBarCSV: String?

    private var items: [TabBarItem] {
        TabBarLayout.resolve(csv: tabBarCSV, coachEnabled: coachEnabled, liftTab: liftTabEnabled)
    }

    /// Coach is only offered while the AI Coach is on; with it off there is no Coach screen to place.
    private var choices: [TabBarItem] {
        TabBarItem.allCases.filter { coachEnabled || $0 != .coach }
    }

    var body: some View {
        ScreenScaffold(title: "Tab bar", subtitle: "Choose what sits between Today and More.") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                NoopCard { preview }
                NoopCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(choices) { item in
                            row(item)
                            if item != choices.last {
                                Rectangle().fill(StrandPalette.hairline).frame(height: 1)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous))
                }
                Text("Tap to add or remove. Up to 3 fit between Today and More, in the order you add them. Everything else stays under More.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The bar as it will look: Today, the chosen screens, More.
    private var preview: some View {
        HStack(spacing: 0) {
            previewItem(String(localized: "Today"), "square.grid.2x2")
            ForEach(items) { previewItem($0.title, $0.icon) }
            previewItem(String(localized: "More"), "ellipsis")
        }
        .accessibilityElement(children: .combine)
    }

    private func previewItem(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.accent)
            Text(title)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ item: TabBarItem) -> some View {
        let position = items.firstIndex(of: item)
        let full = position == nil && items.count >= TabBarLayout.maxItems
        return Button {
            if let next = TabBarLayout.toggling(item, in: items) {
                tabBarCSV = TabBarLayout.encode(next)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.icon)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.accent)
                    .frame(width: 28)
                Text(item.title)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: 8)
                if let position {
                    Text(verbatim: "\(position + 1)")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.surfaceBase)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(StrandPalette.accent))
                } else {
                    Circle()
                        .stroke(StrandPalette.textTertiary, lineWidth: 1.5)
                        .frame(width: 24, height: 24)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(full)
        .opacity(full ? 0.45 : 1)
        .accessibilityValue(Text(position.map { String(localized: "Position \($0 + 1)") }
                                 ?? String(localized: "Not on the tab bar")))
    }
}
#endif
