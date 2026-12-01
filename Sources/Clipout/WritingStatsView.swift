import Charts
import ClipoutCore
import SwiftUI

/// How well you write, as charts only: right at the first check over time,
/// kinds of mistake per day and in total, practice tries over time.
struct WritingStatsView: View {
    @ObservedObject var model: WritingModel
    @AppStorage("writingStatsSpan") private var spanName = WritingStats.Span.week.rawValue
    @State private var rateSelection: Date?
    @State private var mistakeSelection: Date?
    @State private var triesSelection: Date?

    private var span: WritingStats.Span { WritingStats.Span(rawValue: spanName) ?? .week }

    var body: some View {
        let records = model.records
        let summary = WritingStats.summary(records, span: span)
        let unit = WritingStats.unit(for: span, records: records)
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack {
                    Text(L("Statistik")).font(.title2.weight(.semibold))
                    Spacer()
                    Picker("", selection: $spanName) {
                        Text(L("Woche")).tag(WritingStats.Span.week.rawValue)
                        Text(L("Monat")).tag(WritingStats.Span.month.rawValue)
                        Text(L("Alles")).tag(WritingStats.Span.all.rawValue)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                if summary.lines == 0 {
                    ContentUnavailableView(L("Noch keine geprüften Zeilen"), systemImage: "chart.xyaxis.line",
                                           description: Text(L("Schreib im Editor ein paar Sätze. Jede geprüfte Zeile zählt hier.")))
                        .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    rateChart(summary, unit: unit)
                    mistakesChart(summary, unit: unit)
                    HStack(alignment: .top, spacing: 40) {
                        kindsChart(summary)
                        triesChart(summary, unit: unit)
                    }
                }
            }
            .padding(.horizontal, 40).padding(.vertical, 24)
        }
    }

    // MARK: Right at the first check

    private func rateChart(_ summary: WritingStats.Summary, unit: Calendar.Component) -> some View {
        let points = summary.buckets.filter { $0.rate != nil }
        let selected = nearest(rateSelection, in: points, unit: unit)
        return ChartSection(title: L("Richtig beim ersten Versuch"), subtitle: rateSubtitle(summary)) {
            Chart {
                ForEach(points, id: \.start) { bucket in
                    LineMark(x: .value(L("Tag"), bucket.start, unit: unit),
                             y: .value(L("Richtig"), (bucket.rate ?? 0) * 100))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value(L("Tag"), bucket.start, unit: unit),
                              y: .value(L("Richtig"), (bucket.rate ?? 0) * 100))
                        .symbolSize(70)
                }
                .foregroundStyle(Color.green)
                if let selected {
                    RuleMark(x: .value(L("Tag"), selected.start, unit: unit))
                        .foregroundStyle(.secondary.opacity(0.5))
                        .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                            Tooltip(title: dateLabel(selected.start, unit: unit),
                                    lines: [L("%d von %d richtig", selected.correct, selected.lines)
                                            + " · " + percent(selected.rate)])
                        }
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { percentAxis }
            .chartXAxis { dateAxis(unit) }
            .chartXSelection(value: $rateSelection)
            .frame(height: 200)
        }
    }

    private func rateSubtitle(_ summary: WritingStats.Summary) -> String {
        var text = L("%@ insgesamt · %d von %d Sätzen", percent(summary.rate), summary.correct, summary.lines)
        if let now = summary.rate, let before = summary.previousRate {
            let delta = Int(((now - before) * 100).rounded())
            text += " · " + (delta >= 0 ? L("%d Punkte besser als davor", delta) : L("%d Punkte schlechter als davor", -delta))
        }
        return text
    }

    // MARK: Mistakes per day: a heat map

    /// Kinds of mistake (rows) by day (columns); the stronger the colour,
    /// the more mistakes of that kind. Rows that fade to the right: better.
    private func mistakesChart(_ summary: WritingStats.Summary, unit: Calendar.Component) -> some View {
        let groups = MistakeGroup.allCases.filter { group in summary.buckets.contains { count(of: group, in: $0) > 0 } }
        let most = max(1, summary.buckets.flatMap { bucket in groups.map { count(of: $0, in: bucket) } }.max() ?? 1)
        let selected = nearest(mistakeSelection, in: summary.buckets, unit: unit)
        return ChartSection(title: unit == .day ? L("Deine Fehler Tag für Tag") : L("Deine Fehler Woche für Woche"),
                            subtitle: L("Je kräftiger die Farbe, desto mehr Fehler dieser Art. Wird eine Zeile nach rechts blasser, wirst du besser.")) {
            Chart {
                ForEach(summary.buckets, id: \.start) { bucket in
                    ForEach(groups, id: \.self) { group in
                        let n = count(of: group, in: bucket)
                        RectangleMark(x: .value(L("Tag"), bucket.start, unit: unit),
                                      y: .value(L("Fehlerart"), group.title),
                                      width: .ratio(0.92), height: .ratio(0.86))
                            .foregroundStyle(n == 0 ? AnyShapeStyle(Color.secondary.opacity(0.08))
                                                    : AnyShapeStyle(group.color.opacity(0.25 + 0.75 * Double(n) / Double(most))))
                            .cornerRadius(4)
                            .annotation(position: .overlay) {
                                if n > 0 {
                                    Text("\(n)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.primary)
                                }
                            }
                    }
                }
                if let selected {
                    RuleMark(x: .value(L("Tag"), selected.start, unit: unit))
                        .foregroundStyle(.clear)
                        .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                            let lines = groups.compactMap { group -> String? in
                                let n = count(of: group, in: selected)
                                return n > 0 ? "\(group.title): \(n)" : nil
                            }
                            Tooltip(title: dateLabel(selected.start, unit: unit),
                                    lines: lines.isEmpty ? [L("keine Fehler")] : lines)
                        }
                }
            }
            .chartXAxis { dateAxis(unit) }
            .chartYAxis {
                AxisMarks { _ in AxisValueLabel().font(.callout) }
            }
            .chartYScale(domain: groups.map(\.title))
            .chartXSelection(value: $mistakeSelection)
            .frame(height: max(90, CGFloat(groups.count) * 38 + 30))
        }
    }

    private func count(of group: MistakeGroup, in bucket: WritingStats.Bucket) -> Int {
        bucket.kinds.filter { MistakeGroup(kind: $0.key) == group }.values.reduce(0, +)
    }

    // MARK: Kinds in total

    private func kindsChart(_ summary: WritingStats.Summary) -> some View {
        var now: [MistakeGroup: Int] = [:], before: [MistakeGroup: Int] = [:]
        for category in summary.categories {
            now[MistakeGroup(kind: category.name), default: 0] += category.now
            before[MistakeGroup(kind: category.name), default: 0] += category.before
        }
        let rows = MistakeGroup.allCases.filter { (now[$0] ?? 0) > 0 || (before[$0] ?? 0) > 0 }
            .sorted { (now[$0] ?? 0) > (now[$1] ?? 0) }
        return ChartSection(title: L("Fehlerarten im Zeitraum"),
                            subtitle: span == .all ? L("alle Fehler, die du gemacht hast") : L("Zahl dahinter: im Zeitraum davor")) {
            Chart(rows, id: \.self) { group in
                BarMark(x: .value(L("Fehler"), now[group] ?? 0), y: .value(L("Fehlerart"), group.title))
                    .foregroundStyle(group.color)
                    .cornerRadius(4)
                    .annotation(position: .trailing) {
                        let label = span == .all ? "\(now[group] ?? 0)" : "\(now[group] ?? 0)  (\(before[group] ?? 0))"
                        Text(label).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks { _ in AxisValueLabel().font(.callout) }
            }
            .frame(height: max(80, CGFloat(rows.count) * 34))
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Practice

    private func triesChart(_ summary: WritingStats.Summary, unit: Calendar.Component) -> some View {
        let points = summary.buckets.filter { $0.averageTries != nil }
        let selected = nearest(triesSelection, in: points, unit: unit)
        let subtitle = summary.averageTries.map { String(format: L("Ø %.1f Versuche im Zeitraum · weniger ist besser"), $0) }
            ?? L("Noch keine geübten Sätze")
        return ChartSection(title: L("Versuche bis zur richtigen Wiederholung"), subtitle: subtitle) {
            Chart {
                ForEach(points, id: \.start) { bucket in
                    LineMark(x: .value(L("Tag"), bucket.start, unit: unit),
                             y: .value(L("Versuche"), bucket.averageTries ?? 0))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    PointMark(x: .value(L("Tag"), bucket.start, unit: unit),
                              y: .value(L("Versuche"), bucket.averageTries ?? 0))
                        .symbolSize(70)
                }
                .foregroundStyle(MistakeGroup.other.color)
                if let selected {
                    RuleMark(x: .value(L("Tag"), selected.start, unit: unit))
                        .foregroundStyle(.secondary.opacity(0.5))
                        .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                            Tooltip(title: dateLabel(selected.start, unit: unit),
                                    lines: [String(format: L("Ø %.1f Versuche · %d Sätze"),
                                                   selected.averageTries ?? 0, selected.tries.count)])
                        }
                }
            }
            .chartYScale(domain: 1...max(3, (points.compactMap(\.averageTries).max() ?? 1).rounded(.up)))
            .chartXAxis { dateAxis(unit) }
            .chartXSelection(value: $triesSelection)
            .frame(height: max(80, CGFloat(MistakeGroup.allCases.count) * 34))
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Helpers

    private var percentAxis: some AxisContent {
        AxisMarks(values: [0, 50, 100]) { value in
            AxisGridLine().foregroundStyle(.quaternary)
            AxisValueLabel { Text("\(value.as(Int.self) ?? 0) %") }
        }
    }

    private func dateAxis(_ unit: Calendar.Component) -> some AxisContent {
        AxisMarks(values: .stride(by: unit)) { _ in
            AxisValueLabel(format: unit == .day ? .dateTime.day().month(.abbreviated)
                                                : .dateTime.day().month(.abbreviated), centered: true)
        }
    }

    private func nearest(_ date: Date?, in buckets: [WritingStats.Bucket], unit: Calendar.Component) -> WritingStats.Bucket? {
        guard let date else { return nil }
        return buckets.min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
    }

    private func dateLabel(_ date: Date, unit: Calendar.Component) -> String {
        unit == .day ? date.formatted(.dateTime.weekday(.wide).day().month(.wide))
                     : L("Woche ab %@", date.formatted(.dateTime.day().month(.abbreviated)))
    }

    private func percent(_ rate: Double?) -> String {
        rate.map { "\(Int(($0 * 100).rounded())) %" } ?? "–"
    }
}

/// A chart with its title and one line saying what it shows.
private struct ChartSection<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
            content.padding(.top, 10)
        }
    }
}

/// The hover box over a chart.
private struct Tooltip: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold))
            ForEach(lines, id: \.self) { Text($0).font(.caption.monospacedDigit()) }
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary))
    }
}
