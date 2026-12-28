import Foundation

enum DayAppearance: Equatable {
    case light
    case dark

    var label: String {
        self == .light ? "Light" : "Dark"
    }
}

struct DaySchedule: Equatable {
    var lightMinutes: Int
    var darkMinutes: Int

    static let `default` = DaySchedule(lightMinutes: 7 * 60, darkMinutes: 19 * 60)

    static func load() -> DaySchedule {
        let defaults = UserDefaults.standard
        let light = defaults.object(forKey: Key.lightMinutes) as? Int ?? DaySchedule.default.lightMinutes
        let dark = defaults.object(forKey: Key.darkMinutes) as? Int ?? DaySchedule.default.darkMinutes
        return DaySchedule(lightMinutes: light, darkMinutes: dark).normalized() ?? .default
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(lightMinutes, forKey: Key.lightMinutes)
        defaults.set(darkMinutes, forKey: Key.darkMinutes)
    }

    func normalized() -> DaySchedule? {
        guard (0..<24 * 60).contains(lightMinutes),
              (0..<24 * 60).contains(darkMinutes),
              lightMinutes != darkMinutes else {
            return nil
        }
        return self
    }

    func appearance(atMinutes minutes: Int) -> DayAppearance {
        let minute = ((minutes % 1440) + 1440) % 1440
        if lightMinutes == darkMinutes {
            return .light
        }
        if lightMinutes < darkMinutes {
            return (minute >= lightMinutes && minute < darkMinutes) ? .light : .dark
        }
        return (minute >= lightMinutes || minute < darkMinutes) ? .light : .dark
    }

    func clockText() -> String {
        "\(Self.clock(lightMinutes))–\(Self.clock(darkMinutes))"
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    private enum Key {
        static let lightMinutes = "lightMinutes"
        static let darkMinutes = "darkMinutes"
    }
}

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case compact, twoLine, iconOnly, full

    static let defaultsKey = "menuBarStyle"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: "Compact"
        case .twoLine: "Two Lines"
        case .iconOnly: "Icon Only"
        case .full: "Full"
        }
    }

    var detail: String {
        switch self {
        case .compact: "Time only, plus +1 when the date differs"
        case .twoLine: "Date stacked above the time"
        case .iconOnly: "Only the light or dark icon"
        case .full: "Weekday, date, and time"
        }
    }

    static func load(_ defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .compact
    }
}

/// What the status item shows for one style. `caption` is the upper line of the
/// two-line style; `dayBadge` marks a date that differs from the system clock's.
struct MenuBarText: Equatable {
    var time: String
    var dayBadge: String?
    var caption: String?
}

enum ChinaClock {
    static let china = TimeZone(identifier: "Asia/Shanghai")!
    static let sanFrancisco = TimeZone(identifier: "America/Los_Angeles")!

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func chinaCalendar() -> Calendar {
        calendar(china)
    }

    /// Whole offset taken from the system time-zone database, so Pacific Daylight Time is included.
    static func sanFranciscoLag(at date: Date) -> (hours: Int, minutes: Int) {
        let seconds = china.secondsFromGMT(for: date) - sanFrancisco.secondsFromGMT(for: date)
        return (seconds / 3600, abs(seconds) % 3600 / 60)
    }

    static func sanFranciscoUsesDaylightSaving(at date: Date) -> Bool {
        sanFrancisco.isDaylightSavingTime(for: date)
    }

    static func nextSanFranciscoDaylightSavingTransition(after date: Date) -> Date? {
        sanFrancisco.nextDaylightSavingTimeTransition(after: date)
    }

    static func minutesSinceChinaMidnight(at date: Date) -> Int {
        let parts = chinaCalendar().dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func appearance(at date: Date, schedule: DaySchedule) -> DayAppearance {
        schedule.appearance(atMinutes: minutesSinceChinaMidnight(at: date))
    }

    static func menuBarTitle(at date: Date) -> String {
        let parts = chinaCalendar().dateComponents([.month, .day, .weekday, .hour, .minute], from: date)
        return String(
            format: "%@ %@ %d %02d:%02d",
            weekdayName(parts.weekday),
            monthName(parts.month),
            parts.day ?? 0,
            parts.hour ?? 0,
            parts.minute ?? 0
        )
    }

    static func zoneLine(at date: Date, timeZone: TimeZone) -> String {
        "\(dateText(at: date, timeZone: timeZone)) \(timeText(at: date, timeZone: timeZone))"
    }

    /// "10:54"
    static func timeText(at date: Date, timeZone: TimeZone) -> String {
        let parts = calendar(timeZone).dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// "Thu Dec 3"
    static func dateText(at date: Date, timeZone: TimeZone) -> String {
        let parts = calendar(timeZone).dateComponents([.month, .day, .weekday], from: date)
        return String(format: "%@ %@ %d", weekdayName(parts.weekday), monthName(parts.month), parts.day ?? 0)
    }

    /// "Thu 12/3", narrow enough for the upper line of the two-line menu bar style.
    static func shortDateText(at date: Date, timeZone: TimeZone) -> String {
        let parts = calendar(timeZone).dateComponents([.month, .day, .weekday], from: date)
        return String(format: "%@ %d/%d", weekdayName(parts.weekday), parts.month ?? 0, parts.day ?? 0)
    }

    /// Calendar days from the reference zone's date to the shown zone's date at one instant:
    /// +1 when the shown zone is already on the next day. Zones 26 hours apart can reach ±2.
    static func dayShift(at date: Date, shown: TimeZone, reference: TimeZone) -> Int {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        func dayNumber(_ zone: TimeZone) -> Int? {
            let parts = calendar(zone).dateComponents([.year, .month, .day], from: date)
            guard let midnight = utc.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) else {
                return nil
            }
            return Int((midnight.timeIntervalSince1970 / 86_400).rounded(.down))
        }
        guard let shownDay = dayNumber(shown), let referenceDay = dayNumber(reference) else { return 0 }
        return shownDay - referenceDay
    }

    static func dayBadge(_ shift: Int) -> String? {
        if shift == 0 { return nil }
        return shift > 0 ? "+\(shift)" : "\u{2212}\(-shift)"
    }

    static func menuBarText(style: MenuBarStyle, at date: Date, actual: TimeZone, system: TimeZone) -> MenuBarText {
        switch style {
        case .compact:
            MenuBarText(
                time: timeText(at: date, timeZone: actual),
                dayBadge: dayBadge(dayShift(at: date, shown: actual, reference: system)),
                caption: nil
            )
        case .twoLine:
            MenuBarText(time: timeText(at: date, timeZone: actual), dayBadge: nil, caption: shortDateText(at: date, timeZone: actual))
        case .iconOnly:
            MenuBarText(time: "", dayBadge: nil, caption: nil)
        case .full:
            MenuBarText(time: zoneLine(at: date, timeZone: actual), dayBadge: nil, caption: nil)
        }
    }

    static func offsetSummary(at date: Date) -> String {
        let saving = sanFrancisco.isDaylightSavingTime(for: date)
        let style: TimeZone.NameStyle = saving ? .daylightSaving : .standard
        let name = sanFrancisco.localizedName(for: style, locale: Locale(identifier: "en"))
            ?? (saving ? "Daylight Time" : "Standard Time")
        let lag = sanFranciscoLag(at: date)
        if lag.minutes == 0 {
            return "\(name) · \(lag.hours)h behind UTC+8"
        }
        return "\(name) · \(lag.hours)h \(lag.minutes)m behind UTC+8"
    }

    static func lagSummary(actual: TimeZone, disguise: TimeZone, at date: Date) -> String {
        guard let lag = lagText(actual: actual, disguise: disguise, at: date) else {
            return "The disguise and actual time zones currently have the same time"
        }
        let phrase = lag.hasSuffix("ahead") ? "\(lag) of" : lag
        return "Disguise time zone is \(phrase) the actual time zone"
    }

    /// "13h behind" when the disguise clock is behind the actual one; nil when they agree.
    static func lagText(actual: TimeZone, disguise: TimeZone, at date: Date) -> String? {
        let seconds = actual.secondsFromGMT(for: date) - disguise.secondsFromGMT(for: date)
        if seconds == 0 { return nil }
        let magnitude = abs(seconds)
        let hours = magnitude / 3600
        let minutes = (magnitude % 3600) / 60
        let relation = seconds > 0 ? "behind" : "ahead"
        return minutes == 0 ? "\(hours)h \(relation)" : "\(hours)h \(minutes)m \(relation)"
    }

    static func nextMinute(after date: Date, timeZone: TimeZone) -> Date {
        let calendar = calendar(timeZone)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        if let thisMinute = calendar.date(from: parts),
           let next = calendar.date(byAdding: .minute, value: 1, to: thisMinute),
           next > date {
            return next
        }
        return date.addingTimeInterval(60)
    }

    static func nextMinute(after date: Date) -> Date {
        let calendar = chinaCalendar()
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        if let thisMinute = calendar.date(from: parts),
           let next = calendar.date(byAdding: .minute, value: 1, to: thisMinute),
           next > date {
            return next
        }
        return date.addingTimeInterval(60)
    }

    static func nextTransition(after date: Date, schedule: DaySchedule) -> (date: Date, appearance: DayAppearance)? {
        guard schedule.normalized() != nil else { return nil }
        let calendar = chinaCalendar()
        let start = calendar.startOfDay(for: date)
        var candidates: [(Date, DayAppearance)] = []
        for day in 0...1 {
            guard let base = calendar.date(byAdding: .day, value: day, to: start) else { continue }
            for minutes in [schedule.lightMinutes, schedule.darkMinutes] {
                guard let instant = calendar.date(byAdding: .minute, value: minutes, to: base), instant > date else {
                    continue
                }
                candidates.append((instant, appearance(at: instant, schedule: schedule)))
            }
        }
        return candidates.min { $0.0 < $1.0 }
    }

    static func nextChangeDescription(after date: Date, schedule: DaySchedule) -> String {
        guard let next = nextTransition(after: date, schedule: schedule) else {
            return "Same appearance all day"
        }
        return "Switches to \(next.appearance.label) \(relativeDay(next.date, now: date))"
    }

    static func report(at date: Date, schedule: DaySchedule) -> String {
        var lines = [
            "Menu bar \(menuBarTitle(at: date))",
            "UTC+8 \(zoneLine(at: date, timeZone: china))",
            "San Francisco \(zoneLine(at: date, timeZone: sanFrancisco))",
            offsetSummary(at: date),
            "Appearance \(appearance(at: date, schedule: schedule).label) · \(nextChangeDescription(after: date, schedule: schedule))",
            "System time zone \(TimeZone.current.identifier)",
        ]
        if let transition = nextSanFranciscoDaylightSavingTransition(after: date) {
            lines.append("Next San Francisco DST change \(zoneLine(at: transition, timeZone: sanFrancisco))")
        }
        return lines.joined(separator: "\n")
    }

    private static func relativeDay(_ date: Date, now: Date) -> String {
        let calendar = chinaCalendar()
        let time = clockTime(date)
        if calendar.isDate(date, inSameDayAs: now) {
            return "today at \(time)"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow at \(time)"
        }
        let parts = calendar.dateComponents([.month, .day], from: date)
        return String(format: "on %@ %d at %@", monthName(parts.month), parts.day ?? 0, time)
    }

    private static func clockTime(_ date: Date) -> String {
        let parts = chinaCalendar().dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func monthName(_ month: Int?) -> String {
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let index = (month ?? 1) - 1
        guard names.indices.contains(index) else { return "?" }
        return names[index]
    }

    private static func weekdayName(_ weekday: Int?) -> String {
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let index = (weekday ?? 1) - 1
        guard names.indices.contains(index) else { return "?" }
        return names[index]
    }
}
