import Foundation

/// Environmental inputs for evaluating time- and location-based rules.
nonisolated struct RuleContext: Sendable {
    var date: Date
    var calendar: Calendar
    var location: GeoCoordinate?

    init(
        date: Date = Date(),
        calendar: Calendar = .current,
        location: GeoCoordinate? = nil
    ) {
        self.date = date
        self.calendar = calendar
        self.location = location
    }
}

/// Decides what to do with a link. Pure logic, no UI, no side effects.
nonisolated enum RuleEngine {
    struct Decision: Equatable {
        var action: LinkAction
        /// The rule that matched, or `nil` when the fallback was used.
        var rule: Rule?
    }

    static func decide(
        url: URL,
        sourceBundleID: String?,
        config: Config,
        context: RuleContext = RuleContext()
    ) -> Decision {
        if let rule = firstMatch(url: url, sourceBundleID: sourceBundleID, rules: config.rules, context: context) {
            return Decision(action: rule.action, rule: rule)
        }
        return Decision(action: config.fallback, rule: nil)
    }

    static func firstMatch(
        url: URL,
        sourceBundleID: String?,
        rules: [Rule],
        context: RuleContext = RuleContext()
    ) -> Rule? {
        rules.first { rule in
            rule.isEnabled
                && !rule.conditions.isEmpty   // a rule without conditions never matches
                && rule.conditions.allSatisfy { matches($0, url: url, sourceBundleID: sourceBundleID, context: context) }
        }
    }

    static func matches(
        _ condition: Condition,
        url: URL,
        sourceBundleID: String?,
        context: RuleContext = RuleContext()
    ) -> Bool {
        switch condition.field {
        case .sourceApp:
            let alternatives = splitAlternatives(condition.pattern)
            guard !alternatives.isEmpty, let sourceBundleID else { return false }
            return alternatives.contains { Glob.matches($0, sourceBundleID) }

        case .host:
            let alternatives = splitAlternatives(condition.pattern)
            guard !alternatives.isEmpty,
                  let host = url.host(percentEncoded: false),
                  !host.isEmpty else { return false }
            return alternatives.contains { Glob.matchesHost($0, host) }

        case .url:
            let alternatives = splitAlternatives(condition.pattern)
            guard !alternatives.isEmpty else { return false }
            let key = urlKey(url)
            return alternatives.contains { Glob.matches(stripScheme($0), key) }

        case .urlRegex:
            let pattern = condition.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty,
                  let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            else { return false }
            let text = url.absoluteString
            let range = NSRange(text.startIndex..., in: text)
            return regex.firstMatch(in: text, range: range) != nil

        case .schedule:
            guard let schedule = condition.schedule else { return false }
            return matchesSchedule(schedule, date: context.date, calendar: context.calendar)

        case .location:
            guard let region = condition.location, let current = context.location else { return false }
            return region.matches(current)
        }
    }

    /// Returns an error description if `pattern` is not a valid regular expression, or `nil` if valid.
    static func validateRegex(_ pattern: String) -> String? {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Enter a regular expression." }
        do {
            _ = try NSRegularExpression(pattern: trimmed, options: [.caseInsensitive])
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func matchesSchedule(_ schedule: TimeSchedule, date: Date, calendar: Calendar = .current) -> Bool {
        guard schedule.isValid else { return false }
        let weekdayRaw = calendar.component(.weekday, from: date)
        guard let today = Weekday(rawValue: weekdayRaw) else { return false }

        if schedule.allDay || schedule.startMinute == schedule.endMinute {
            return schedule.weekdays.contains(today)
        }

        let currentMinute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        if schedule.startMinute < schedule.endMinute {
            return schedule.weekdays.contains(today)
                && currentMinute >= schedule.startMinute
                && currentMinute < schedule.endMinute
        } else {
            // Overnight window: e.g. 22:00–06:00, or 18:00–00:00 (endMinute == 0).
            return (schedule.weekdays.contains(today) && currentMinute >= schedule.startMinute)
                || (schedule.weekdays.contains(today.previous) && currentMinute < schedule.endMinute)
        }
    }

    /// The URL without its scheme, e.g. `github.com/org/repo?tab=1`.
    static func urlKey(_ url: URL) -> String {
        stripScheme(url.absoluteString)
    }

    private static func splitAlternatives(_ pattern: String) -> [String] {
        pattern
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func stripScheme(_ string: String) -> String {
        guard let range = string.range(of: "://"),
              string[string.startIndex..<range.lowerBound].allSatisfy({ $0.isLetter || $0.isNumber || "+-.".contains($0) })
        else { return string }
        return String(string[range.upperBound...])
    }
}

/// Case-insensitive wildcard matching: `*` matches any run of characters, `?` matches one.
nonisolated enum Glob {
    static func matches(_ pattern: String, _ text: String) -> Bool {
        let p = Array(pattern.lowercased())
        let t = Array(text.lowercased())
        var pi = 0, ti = 0
        var starIndex = -1, starMatch = 0

        while ti < t.count {
            if pi < p.count, p[pi] == "*" {
                starIndex = pi
                starMatch = ti
                pi += 1
            } else if pi < p.count, p[pi] == "?" || p[pi] == t[ti] {
                pi += 1
                ti += 1
            } else if starIndex >= 0 {
                pi = starIndex + 1
                starMatch += 1
                ti = starMatch
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }

    /// Like `matches`, but `*.example.com` also matches `example.com` itself.
    static func matchesHost(_ pattern: String, _ host: String) -> Bool {
        if pattern.hasPrefix("*."), host.lowercased() == pattern.dropFirst(2).lowercased() {
            return true
        }
        return matches(pattern, host)
    }
}
