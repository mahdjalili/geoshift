import Foundation

struct ZoneChoice: Equatable {
    var identifier: String
    var place: String
    var offset: String
    var title: String
}

struct ZoneGroup: Equatable {
    var key: String
    var title: String
    var zones: [ZoneChoice]
}

enum ZonePreference {
    static let actualIdentifierKey = "actualTimeZoneIdentifier"
    static let defaultActualIdentifier = "Asia/Taipei"

    static func actualTimeZone() -> TimeZone {
        let stored = UserDefaults.standard.string(forKey: actualIdentifierKey)
        if let stored, let zone = TimeZone(identifier: stored) {
            return zone
        }
        return TimeZone(identifier: defaultActualIdentifier) ?? .current
    }

    static func saveActual(_ identifier: String) {
        guard ZoneCatalog.isValidIdentifier(identifier) else { return }
        UserDefaults.standard.set(identifier, forKey: actualIdentifierKey)
    }
}

enum ZoneCatalog {
    private static let continentOrder = [
        "Asia", "Europe", "America", "Africa", "Australia",
        "Pacific", "Atlantic", "Indian", "Antarctica", "Arctic",
    ]

    private static let continentTitles = [
        "Asia": "Asia",
        "Europe": "Europe",
        "America": "Americas",
        "Africa": "Africa",
        "Australia": "Australia",
        "Pacific": "Pacific",
        "Atlantic": "Atlantic",
        "Indian": "Indian Ocean",
        "Antarctica": "Antarctica",
        "Arctic": "Arctic",
    ]

    static func groups(
        at date: Date,
        identifiers: [String] = TimeZone.knownTimeZoneIdentifiers
    ) -> [ZoneGroup] {
        var buckets: [String: [ZoneChoice]] = [:]
        for identifier in identifiers {
            guard TimeZone(identifier: identifier) != nil else { continue }
            let key = identifier.split(separator: "/").first.map(String.init) ?? identifier
            buckets[key, default: []].append(choice(identifier: identifier, at: date))
        }
        for key in buckets.keys {
            buckets[key]?.sort { $0.place.localizedCaseInsensitiveCompare($1.place) == .orderedAscending }
        }

        var groups: [ZoneGroup] = []
        var used = Set<String>()
        for key in continentOrder {
            guard let zones = buckets[key], !zones.isEmpty else { continue }
            used.insert(key)
            groups.append(ZoneGroup(key: key, title: continentTitles[key] ?? key, zones: zones))
        }

        let extras = buckets.keys.filter { !used.contains($0) }.sorted()
        let otherZones = extras.flatMap { buckets[$0] ?? [] }
            .sorted { $0.place.localizedCaseInsensitiveCompare($1.place) == .orderedAscending }
        if !otherZones.isEmpty {
            groups.append(ZoneGroup(key: "Other", title: "Other", zones: otherZones))
        }
        return groups
    }

    static func choice(identifier: String, at date: Date) -> ZoneChoice {
        let place = placeName(identifier: identifier)
        let seconds = TimeZone(identifier: identifier)?.secondsFromGMT(for: date) ?? 0
        let offset = offsetText(seconds: seconds)
        return ZoneChoice(identifier: identifier, place: place, offset: offset, title: "\(place) (\(offset))")
    }

    /// English names from the system's ICU data: the city form ("New York Time"), the
    /// region form ("Eastern Time") and the exemplar city ("Tokyo"). The city form also
    /// fills the secondary line in lists; all three feed search.
    private struct LocalNames {
        var city: String
        var region: String
        var exemplar: String?
    }

    private static let localNames: [String: LocalNames] = {
        let locale = Locale(identifier: "en")
        let formatter = DateFormatter()
        formatter.locale = locale
        let now = Date()
        let identifiers = TimeZone.knownTimeZoneIdentifiers
        let ownCities = Set(identifiers.map(ownCity))
        var names: [String: LocalNames] = [:]
        for identifier in identifiers {
            guard let zone = TimeZone(identifier: identifier) else { continue }
            formatter.timeZone = zone
            formatter.dateFormat = "VVVV"
            let city = formatter.string(from: now)
            formatter.dateFormat = "VVV"
            let exemplar = formatter.string(from: now)
            // ICU names an alias after its canonical zone (Asia/Chongqing → Shanghai), so an
            // alias keeps no exemplar and Shanghai finds Asia/Shanghai alone. A bare "GMT"
            // has no city at all and formats as an unknown location.
            let isAlias = exemplar != ownCity(identifier) && ownCities.contains(exemplar)
            names[identifier] = LocalNames(
                city: city,
                region: zone.localizedName(for: .generic, locale: locale) ?? "",
                exemplar: identifier.contains("/") && !isAlias ? exemplar : nil
            )
        }
        return names
    }()

    private static func ownCity(_ identifier: String) -> String {
        (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ")
    }

    static func localizedName(for identifier: String) -> String? {
        localNames[identifier]?.city
    }

    static func matches(_ zone: ZoneChoice, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        let names = localNames[zone.identifier]
        let haystack = [zone.identifier.replacingOccurrences(of: "_", with: " "), zone.title,
                        names?.city ?? "", names?.region ?? "", names?.exemplar ?? ""]
        return haystack.contains { $0.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    static func filter(_ groups: [ZoneGroup], query: String) -> [ZoneGroup] {
        groups.compactMap { group in
            let zones = group.zones.filter { matches($0, query: query) }
            return zones.isEmpty ? nil : ZoneGroup(key: group.key, title: group.title, zones: zones)
        }
    }

    static func title(for identifier: String, at date: Date) -> String {
        choice(identifier: identifier, at: date).title
    }

    static func administratorScript(identifier: String) -> String? {
        guard isValidIdentifier(identifier) else { return nil }
        return """
        do shell script "/usr/sbin/systemsetup -settimezone \(identifier)" with administrator privileges with prompt "GeoShift needs administrator privileges to change the system time zone."
        """
    }

    static func isValidIdentifier(_ identifier: String) -> Bool {
        identifier.range(of: #"^[A-Za-z0-9_/+-]+$"#, options: .regularExpression) != nil
            && TimeZone(identifier: identifier) != nil
    }

    static func offsetText(seconds: Int) -> String {
        let sign = seconds >= 0 ? "+" : "-"
        let magnitude = abs(seconds)
        let hours = magnitude / 3600
        let minutes = (magnitude % 3600) / 60
        if minutes == 0 {
            return "UTC\(sign)\(hours)"
        }
        return String(format: "UTC%@%d:%02d", sign, hours, minutes)
    }

    private static func placeName(identifier: String) -> String {
        let parts = identifier.split(separator: "/").map { $0.replacingOccurrences(of: "_", with: " ") }
        guard parts.count >= 2 else { return identifier.replacingOccurrences(of: "_", with: " ") }
        return parts.dropFirst().joined(separator: "/")
    }
}
