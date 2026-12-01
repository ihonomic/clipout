import Foundation

/// One checked line of the writing editor, as the statistics see it.
public struct WritingRecord: Equatable, Sendable {
    public var date: Date
    /// The AI let it through at the first check.
    public var correct: Bool
    /// Kinds of mistake from the first check (empty when correct).
    public var tags: [String]
    /// Tries until you wrote the correction yourself; nil if not done.
    public var tries: Int?

    public init(date: Date, correct: Bool, tags: [String] = [], tries: Int? = nil) {
        self.date = date
        self.correct = correct
        self.tags = tags
        self.tries = tries
    }
}

/// How well you write: share of sentences right at the first check, its
/// course over time, kinds of mistake now and before, practice tries.
public enum WritingStats {
    public enum Span: String, CaseIterable, Sendable {
        case week, month, all
    }

    public struct Bucket: Equatable, Sendable {
        public var start: Date
        public var lines: Int
        public var correct: Int
        /// Corrected lines by their main kind of mistake (the first tag).
        public var kinds: [String: Int] = [:]
        /// Tries of the lines practised in this bucket.
        public var tries: [Int] = []
        public var rate: Double? { lines == 0 ? nil : Double(correct) / Double(lines) }
        public var averageTries: Double? { tries.isEmpty ? nil : Double(tries.reduce(0, +)) / Double(tries.count) }
    }

    /// The bucket length of a span: days, or weeks once "all" covers more than a month.
    public static func unit(for span: Span, records: [WritingRecord], now: Date = Date(),
                            calendar: Calendar = .current) -> Calendar.Component {
        guard span == .all, let first = records.map(\.date).min() else { return .day }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: now).day ?? 0
        return days > 31 ? .weekOfYear : .day
    }

    /// The kind of mistake a corrected line counts under in the charts.
    public static func mainKind(_ tags: [String]) -> String? {
        tags.first(where: LiveCheck.categories.contains)
    }

    public struct Category: Equatable, Sendable {
        public var name: String
        public var now: Int
        public var before: Int
    }

    public struct Summary: Equatable, Sendable {
        public var lines: Int
        public var correct: Int
        public var rate: Double? { lines == 0 ? nil : Double(correct) / Double(lines) }
        /// The same rate over the span before (nil for "all" or no lines then).
        public var previousRate: Double?
        public var averageTries: Double?
        public var buckets: [Bucket]
        public var categories: [Category]
    }

    public static func summary(_ records: [WritingRecord], span: Span, now: Date = Date(),
                               calendar: Calendar = .current) -> Summary {
        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: today)!
        let start: Date
        var previousStart: Date?
        switch span {
        case .week:
            start = calendar.date(byAdding: .day, value: -6, to: today)!
            previousStart = calendar.date(byAdding: .day, value: -7, to: start)
        case .month:
            start = calendar.date(byAdding: .day, value: -29, to: today)!
            previousStart = calendar.date(byAdding: .day, value: -30, to: start)
        case .all:
            start = records.map(\.date).min().map { calendar.startOfDay(for: $0) } ?? today
        }
        let current = records.filter { $0.date >= start && $0.date < end }
        let previous = previousStart.map { from in records.filter { $0.date >= from && $0.date < start } } ?? []

        func rate(_ list: [WritingRecord]) -> Double? {
            list.isEmpty ? nil : Double(list.filter(\.correct).count) / Double(list.count)
        }
        let tries = current.compactMap(\.tries)

        let unit = unit(for: span, records: records, now: now, calendar: calendar)
        var buckets: [Bucket] = []
        var cursor = calendar.dateInterval(of: unit, for: start)?.start ?? start
        while cursor < end {
            let next = calendar.date(byAdding: unit, value: 1, to: cursor)!
            let inside = current.filter { $0.date >= cursor && $0.date < next }
            let kinds = inside.filter { !$0.correct }.compactMap { mainKind($0.tags) }
                .reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
            buckets.append(Bucket(start: cursor, lines: inside.count, correct: inside.filter(\.correct).count,
                                  kinds: kinds, tries: inside.compactMap(\.tries)))
            cursor = next
        }

        func counts(_ list: [WritingRecord]) -> [String: Int] {
            list.filter { !$0.correct }.flatMap(\.tags).filter(LiveCheck.categories.contains)
                .reduce(into: [:]) { $0[$1, default: 0] += 1 }
        }
        let nowCounts = counts(current), beforeCounts = counts(previous)
        let categories = Set(nowCounts.keys).union(beforeCounts.keys)
            .map { Category(name: $0, now: nowCounts[$0] ?? 0, before: beforeCounts[$0] ?? 0) }
            .sorted { ($0.now, $0.before, $1.name) > ($1.now, $1.before, $0.name) }

        return Summary(lines: current.count, correct: current.filter(\.correct).count,
                       previousRate: rate(previous),
                       averageTries: tries.isEmpty ? nil : Double(tries.reduce(0, +)) / Double(tries.count),
                       buckets: buckets, categories: categories)
    }
}
