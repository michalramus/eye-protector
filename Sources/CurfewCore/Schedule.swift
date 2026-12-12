import Foundation

/// Which rule, if any, covers a given instant.
public enum CurfewPeriod: String, Codable, Equatable, Sendable {
    case free
    case night
    case weekend
}

/// The curfew calendar: turns an instant into a period, and finds the next
/// instant at which the shield is due to rise.
///
/// Reads no clock of its own — every instant arrives as an argument — so the
/// whole of a year's worth of boundaries can be checked in a unit test.
public struct Schedule: Sendable {
    public let config: CurfewConfig
    private let calendar: Calendar

    public init(config: CurfewConfig = .default, calendar: Calendar = .current) {
        self.config = config
        self.calendar = calendar
    }

    public func period(at now: Date) -> CurfewPeriod {
        let components = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        guard
            let weekday = components.weekday,
            let hour = components.hour,
            let minute = components.minute
        else {
            // A date the calendar cannot decompose is not a reason to hand the
            // night back: everything here fails closed.
            return .night
        }

        if config.weekendDays.contains(weekday) {
            return .weekend
        }
        return isWithinNight(TimeOfDay(hour: hour, minute: minute)) ? .night : .free
    }

    /// Whether the night window covers a time of day, midnight wrap included.
    ///
    /// A zero-length window — `nightStart == nightEnd` — blocks nothing. The
    /// alternative reading, "blocks everything", would turn one fat-fingered
    /// digit in the config file into a machine that never unlocks.
    func isWithinNight(_ time: TimeOfDay) -> Bool {
        if config.nightStart == config.nightEnd { return false }
        if config.nightStart < config.nightEnd {
            return time >= config.nightStart && time < config.nightEnd
        }
        return time >= config.nightStart || time < config.nightEnd
    }

    public func grace(for period: CurfewPeriod) -> TimeInterval {
        switch period {
        case .free: 0
        case .night: config.nightGrace
        case .weekend: config.weekendGrace
        }
    }

    /// The next instant at which a free period turns into a blocked one.
    public func nextShieldRise(after now: Date) -> Date? {
        nextShieldRise(after: now, within: Self.searchLimit)
    }

    /// The next shield rise no further than `within` seconds ahead.
    public func nextShieldRise(after now: Date, within searchLength: TimeInterval) -> Date? {
        guard period(at: now) == .free else { return nil }
        return findNextInstant(after: now, within: searchLength) { period(at: $0) != .free }
    }

    /// The next instant at which a blocked period turns into a free one.
    public func nextShieldFall(after now: Date) -> Date? {
        guard period(at: now) != .free else { return nil }
        return findNextInstant(after: now, within: Self.searchLimit) { period(at: $0) == .free }
    }

    /// The start of the free stretch that ends at `shieldRise`, or nil when
    /// that stretch is longer than `searchLength` seconds.
    public func previousShieldFall(before shieldRise: Date, within searchLength: TimeInterval) -> Date? {
        var cursor = shieldRise
        let limit = shieldRise.addingTimeInterval(-searchLength)
        while let previousMinute = calendar.date(byAdding: .minute, value: -1, to: cursor), previousMinute >= limit {
            if period(at: previousMinute) != .free {
                return cursor
            }
            cursor = previousMinute
        }
        return nil
    }

    /// Eight days, longer than any gap a weekly schedule makes.
    private static let searchLimit: TimeInterval = 8 * 24 * 3600

    /// Walks forward a minute at a time, so a reader can check it by eye.
    /// Gives up past `searchLength` seconds after `now`.
    private func findNextInstant(
        after now: Date,
        within searchLength: TimeInterval,
        matching isMatch: (Date) -> Bool
    ) -> Date? {
        let fields = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        guard var cursor = calendar.date(from: fields) else { return nil }

        let limit = now.addingTimeInterval(searchLength)
        while true {
            guard let nextMinute = calendar.date(byAdding: .minute, value: 1, to: cursor) else {
                return nil
            }
            cursor = nextMinute
            if cursor > limit {
                return nil
            }
            if isMatch(cursor) {
                return cursor
            }
        }
    }
}
