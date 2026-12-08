import Foundation

/// The default name for a new journal entry.
public enum JournalEntryName {
    /// Builds a name like `2026.12.08 Tuesday - ` for the given date.
    public static func makeDefault(
        for date: Date,
        calendar: Calendar = .current,
        timeZone: TimeZone? = nil
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var datedCalendar = calendar
        if let timeZone { datedCalendar.timeZone = timeZone }
        formatter.calendar = datedCalendar
        formatter.timeZone = datedCalendar.timeZone
        formatter.dateFormat = "yyyy.MM.dd EEEE - "
        return formatter.string(from: date)
    }
}
