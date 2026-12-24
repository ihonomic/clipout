import ClipoutCore
import SwiftUI

/// The start page: the app's name and slogan on the left, your streak of
/// practice days (spoken or written) on the right, then a calendar that
/// shades each day by how much you practised.
struct HomeView: View {
    @ObservedObject var model: WritingModel
    let open: (MainView.Tab) -> Void

    private static let weeks = 26
    /// The day under the pointer: its box shows at once (a .help tooltip
    /// takes seconds and often doesn't come on such small squares).
    @State private var hovered: Date?
    private let calendar = Calendar.current

    var body: some View {
        let streak = model.streak
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .center, spacing: 32) {
                    VStack(alignment: .leading, spacing: 14) {
                        AppName()
                        AnimatedSlogan(text: L("Die Wörter, die ich schon kenne, müssen genutzt werden."))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    numbers(streak)
                }
                heatmap(streak)
                HStack(spacing: 12) {
                    start(.speaking)
                    start(.writing)
                    start(.copy)
                }
            }
            .frame(maxWidth: 860)
            .padding(.horizontal, 40).padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Numbers

    private func numbers(_ streak: Streak) -> some View {
        let now = streak.current()
        let practisedToday = streak.day(Date()).total > 0
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "flame.fill").foregroundStyle(now > 0 ? .orange : .secondary)
                        .font(.system(size: 30))
                        .symbolEffect(.bounce, options: .nonRepeating, value: now)
                    Text("\(now)").font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                }
                Text(now == 1 ? L("Tag in Folge") : L("Tage in Folge")).font(.headline)
                Text(practisedToday ? L("Heute schon geübt ✓")
                                    : (now > 0 ? L("Heute noch sprechen oder schreiben, sonst reißt der Streak.")
                                               : L("Sprich oder schreib heute, dann beginnt dein Streak.")))
                    .font(.callout).foregroundStyle(practisedToday ? .green : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 12) {
                GridRow {
                    stat(Self.minutes(streak.day(Date()).seconds), L("heute gesprochen"))
                    stat("\(streak.daysThisWeek())", L("Tage diese Woche"))
                    stat("\(streak.longest)", L("Längster Streak"))
                }
                GridRow {
                    stat("\(streak.totalSpoken)", L("Mal gesprochen"))
                    stat("\(streak.totalWritten)", L("Sätze geschrieben"))
                }
            }
        }
        .frame(width: 340, alignment: .leading)
        .surface(padding: 18)
        .appearAnimation(delay: 0.1)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Calendar

    private func heatmap(_ streak: Streak) -> some View {
        let grid = streak.grid(weeks: Self.weeks)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return VStack(alignment: .leading, spacing: 6) {
            Text(L("Übungstage")).font(.headline)
            HStack(alignment: .top, spacing: 4) {
                // weekday letters, starting with the calendar's first weekday
                VStack(alignment: .trailing, spacing: 4) {
                    Text(" ").font(.caption2)
                    ForEach(0..<7, id: \.self) { d in
                        Text(symbols[(first + d) % 7]).font(.caption2).foregroundStyle(.secondary)
                            .frame(height: Self.cell)
                    }
                }
                ForEach(grid.indices, id: \.self) { w in
                    VStack(spacing: 4) {
                        Text(monthLabel(grid, w)).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize().frame(width: Self.cell, alignment: .leading)
                        ForEach(0..<7, id: \.self) { d in
                            cell(grid[w][d], streak)
                                .zIndex(grid[w][d] != nil && grid[w][d] == hovered ? 1 : 0)
                        }
                    }
                    // the box over the hovered day lies above the other weeks
                    .zIndex(grid[w].contains { $0 != nil && $0 == hovered } ? 1 : 0)
                }
            }
            HStack(spacing: 4) {
                Spacer()
                Text(L("weniger")).font(.caption2).foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 3).fill(Self.shade(level)).frame(width: 11, height: 11)
                }
                Text(L("mehr")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .surface(padding: 18)
    }

    private static let cell: CGFloat = 16

    @ViewBuilder
    private func cell(_ date: Date?, _ streak: Streak) -> some View {
        if let date {
            let day = streak.day(date)
            let today = calendar.isDateInToday(date)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Self.shade(streak.level(date)))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(today ? Color.primary.opacity(0.6) : .clear, lineWidth: 1.5))
                .frame(width: Self.cell, height: Self.cell)
                .scaleEffect(hovered == date ? 1.25 : 1)
                .animation(Motion.snappy, value: hovered == date)
                .onHover { inside in
                    if inside { hovered = date } else if hovered == date { hovered = nil }
                }
                .overlay(alignment: .bottom) {
                    if hovered == date {
                        tooltip(date, day)
                            .fixedSize()
                            .offset(y: -(Self.cell + 8))
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
        } else {
            Color.clear.frame(width: Self.cell, height: Self.cell)
        }
    }

    private func tooltip(_ date: Date, _ day: Streak.Day) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.caption.weight(.semibold))
            if day.total == 0 {
                Text(L("Nicht geübt")).font(.caption).foregroundStyle(.secondary)
            } else {
                Label(L("%d× gesprochen · %@", day.spoken, Self.minutes(day.seconds)), systemImage: "mic.fill")
                    .font(.caption).foregroundStyle(day.spoken > 0 ? .primary : .secondary)
                Label(L("%d Sätze geschrieben", day.written), systemImage: "sparkles")
                    .font(.caption).foregroundStyle(day.written > 0 ? .primary : .secondary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }

    /// "12 Min.", or seconds under a minute ("40 s").
    static func minutes(_ seconds: Double) -> String {
        seconds < 60 ? L("%d s", Int(seconds.rounded())) : L("%d Min.", Int((seconds / 60).rounded()))
    }

    /// The month's short name above the first week that starts in it.
    private func monthLabel(_ grid: [[Date?]], _ w: Int) -> String {
        guard let day = grid[w].compactMap({ $0 }).first else { return "" }
        let month = calendar.component(.month, from: day)
        if w > 0, let before = grid[w - 1].compactMap({ $0 }).first,
           calendar.component(.month, from: before) == month { return "" }
        return day.formatted(.dateTime.month(.abbreviated))
    }

    /// One hue, light to dark: 0 is an empty day.
    private static func shade(_ level: Int) -> Color {
        level == 0 ? Color.primary.opacity(0.07) : Color.teal.opacity([0, 0.3, 0.5, 0.75, 1][level])
    }

    // MARK: Start buttons

    private func start(_ tab: MainView.Tab) -> some View {
        Button { open(tab) } label: {
            Label(tab.title, systemImage: tab.icon)
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .foregroundStyle(tab.color)
        .background(tab.color.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .hoverHighlight(Radius.card)
    }
}

/// "Clipout" in a gradient that slowly drifts.
private struct AppName: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let drift = (sin(context.date.timeIntervalSinceReferenceDate * 0.6) + 1) / 2
            Text("Clipout")
                .font(.system(size: 46, weight: .heavy, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [.orange, .pink, .purple, .orange],
                                                startPoint: UnitPoint(x: -drift, y: 0.5),
                                                endPoint: UnitPoint(x: 2 - drift, y: 0.5)))
        }
        .appearAnimation()
    }
}

/// The slogan, word by word: each word fades, rises and sharpens in after
/// the one before. Starts again whenever the start page opens.
private struct AnimatedSlogan: View {
    let text: String
    @State private var shown = 0

    private var words: [String] { text.split(separator: " ").map(String.init) }

    var body: some View {
        let words = words
        FlowLayout(spacing: 8) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                let on = index < shown
                Text(word)
                    .font(.system(size: 28, weight: .semibold, design: .serif))
                    // the last two words carry the point ("genutzt werden", "be used")
                    .foregroundStyle(index >= words.count - 2
                                     ? AnyShapeStyle(LinearGradient(colors: [.orange, .pink],
                                                                    startPoint: .leading, endPoint: .trailing))
                                     : AnyShapeStyle(.primary))
                    .opacity(on ? 1 : 0)
                    .offset(y: on ? 0 : 10)
                    .blur(radius: on ? 0 : 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .task {
            shown = 0
            try? await Task.sleep(for: .milliseconds(300))
            for index in words.indices {
                guard !Task.isCancelled else { return }
                withAnimation(Motion.smooth) { shown = index + 1 }
                try? await Task.sleep(for: .milliseconds(140))
            }
        }
    }
}
