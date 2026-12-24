import Foundation

/// Your practice days: a day counts when you spoke (a recorded answer) or
/// wrote (a checked line). The streak is the run of such days up to today;
/// it stays alive through today until midnight, so a day not yet practised
/// does not break it.
public struct Streak: Equatable, Sendable {
    /// Per day (start of day): how many answers you spoke and lines you wrote.
    public struct Day: Codable, Equatable, Sendable {
        public var spoken = 0
        public var written = 0
        /// How long you spoke that day (your recordings), in seconds.
        public var seconds = 0.0
        public var total: Int { spoken + written }
        public init(spoken: Int = 0, written: Int = 0, seconds: Double = 0) {
            self.spoken = spoken
            self.written = written
            self.seconds = seconds
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            spoken = try c.decodeIfPresent(Int.self, forKey: .spoken) ?? 0
            written = try c.decodeIfPresent(Int.self, forKey: .written) ?? 0
            seconds = try c.decodeIfPresent(Double.self, forKey: .seconds) ?? 0
        }
    }

    public private(set) var days: [Date: Day]
    private let calendar: Calendar

    public init(days: [Date: Day], calendar: Calendar = .current) {
        self.calendar = calendar
        self.days = days.filter { $0.value.total > 0 }
    }

    public init(spoken: [Date], written: [Date], calendar: Calendar = .current) {
        self.calendar = calendar
        var days: [Date: Day] = [:]
        for date in spoken { days[calendar.startOfDay(for: date), default: Day()].spoken += 1 }
        for date in written { days[calendar.startOfDay(for: date), default: Day()].written += 1 }
        self.days = days
    }

    public func day(_ date: Date) -> Day { days[calendar.startOfDay(for: date)] ?? Day() }

    /// Days in a row up to today (or up to yesterday while today is still open).
    public func current(now: Date = Date()) -> Int {
        var day = calendar.startOfDay(for: now)
        if days[day] == nil { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while days[day] != nil {
            count += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }

    /// The longest run ever.
    public var longest: Int {
        var best = 0
        for start in days.keys where days[calendar.date(byAdding: .day, value: -1, to: start)!] == nil {
            var day = start, run = 0
            while days[day] != nil {
                run += 1
                day = calendar.date(byAdding: .day, value: 1, to: day)!
            }
            best = max(best, run)
        }
        return best
    }

    /// Practice days in the current week (starting on the calendar's first weekday).
    public func daysThisWeek(now: Date = Date()) -> Int {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        return days.keys.filter { week.contains($0) && $0 <= now }.count
    }

    public var totalSpoken: Int { days.values.reduce(0) { $0 + $1.spoken } }
    public var totalWritten: Int { days.values.reduce(0) { $0 + $1.written } }
    public var totalSeconds: Double { days.values.reduce(0) { $0 + $1.seconds } }

    /// The calendar grid: `weeks` columns ending with the current week, each
    /// seven days from the calendar's first weekday. Days after today are nil.
    public func grid(weeks: Int, now: Date = Date()) -> [[Date?]] {
        let today = calendar.startOfDay(for: now)
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start,
              let first = calendar.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek) else { return [] }
        return (0..<weeks).map { w in
            (0..<7).map { d -> Date? in
                guard let day = calendar.date(byAdding: .day, value: w * 7 + d, to: first) else { return nil }
                return day <= today ? day : nil
            }
        }
    }

    /// Shade 0 (nothing) to 4 (a lot) of a day, against your busiest day:
    /// a scale of its own, so a calm day still shows.
    public func level(_ date: Date) -> Int {
        let total = day(date).total
        guard total > 0 else { return 0 }
        let most = max(days.values.map(\.total).max() ?? 1, 1)
        return min(4, max(1, Int((Double(total) / Double(most) * 4).rounded(.up))))
    }
}

/// What the streak is counted from: one entry per day, written the moment
/// you practise. Kept apart from your texts and conversations, so deleting
/// one of them does not take its days out of the streak.
public struct PracticeLog: Codable, Equatable, Sendable {
    /// "2026-12-24" (your calendar's day) → what you did that day.
    public var days: [String: Streak.Day] = [:]
    /// The speaking time of recordings made before the log kept it has been added.
    public var secondsCounted = false

    public init(days: [String: Streak.Day] = [:], secondsCounted: Bool = true) {
        self.days = days
        self.secondsCounted = secondsCounted
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = try c.decodeIfPresent([String: Streak.Day].self, forKey: .days) ?? [:]
        secondsCounted = try c.decodeIfPresent(Bool.self, forKey: .secondsCounted) ?? false
    }

    /// The days of an existing history, for the first start with the log.
    public init(from streak: Streak, calendar: Calendar = .current) {
        for (date, day) in streak.days { days[Self.key(date, calendar)] = day }
    }

    public mutating func addSpoken(_ date: Date = Date(), seconds: Double = 0, calendar: Calendar = .current) {
        days[Self.key(date, calendar), default: Streak.Day()].spoken += 1
        days[Self.key(date, calendar), default: Streak.Day()].seconds += seconds
    }

    /// Speaking time only (a recording counted before its length was kept).
    public mutating func addSeconds(_ seconds: Double, on date: Date, calendar: Calendar = .current) {
        guard seconds > 0 else { return }
        days[Self.key(date, calendar), default: Streak.Day()].seconds += seconds
    }

    public mutating func addWritten(_ date: Date = Date(), calendar: Calendar = .current) {
        days[Self.key(date, calendar), default: Streak.Day()].written += 1
    }

    public func streak(calendar: Calendar = .current) -> Streak {
        var byDate: [Date: Streak.Day] = [:]
        for (key, day) in days {
            let parts = key.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                  let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
            else { continue }
            byDate[calendar.startOfDay(for: date)] = day
        }
        return Streak(days: byDate, calendar: calendar)
    }

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
