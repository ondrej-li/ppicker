import Foundation
import Testing
@testable import ProfilePicker

@Suite struct GlobTests {
    @Test func wildcards() {
        #expect(Glob.matches("*", "anything"))
        #expect(Glob.matches("github.com/org/*", "github.com/org/repo/pull/1"))
        #expect(!Glob.matches("github.com/org/*", "github.com/other/repo"))
        #expect(Glob.matches("a?c", "abc"))
        #expect(!Glob.matches("a?c", "ac"))
        #expect(Glob.matches("*.example.com", "docs.example.com"))
        #expect(!Glob.matches("*.example.com", "example.org"))
        #expect(Glob.matches("*mid*", "has-mid-in-it"))
    }

    @Test func caseInsensitive() {
        #expect(Glob.matches("GitHub.com", "github.COM"))
    }

    @Test func wildcardSubdomainAlsoMatchesApex() {
        #expect(Glob.matchesHost("*.example.com", "example.com"))
        #expect(Glob.matchesHost("*.example.com", "a.b.example.com"))
        #expect(!Glob.matchesHost("*.example.com", "notexample.com"))
    }
}

@Suite struct RuleEngineTests {
    let brave = Target(bundleID: "com.brave.Browser", profile: "Profile 1")
    let chrome = Target(bundleID: "com.google.Chrome")

    func rule(_ name: String, _ conditions: [Condition], _ target: Target, enabled: Bool = true) -> Rule {
        Rule(name: name, isEnabled: enabled, conditions: conditions, action: .open(target: target))
    }

    @Test func urlKeyDropsScheme() {
        #expect(RuleEngine.urlKey(URL(string: "https://github.com/org/repo?x=1")!) == "github.com/org/repo?x=1")
    }

    @Test func fallbackWhenNothingMatches() {
        var config = Config()
        config.fallback = .open(target: chrome)
        let decision = RuleEngine.decide(url: URL(string: "https://example.com")!, sourceBundleID: nil, config: config)
        #expect(decision.action == .open(target: chrome))
        #expect(decision.rule == nil)
    }

    @Test func firstMatchingRuleWins() {
        var config = Config()
        config.rules = [
            rule("disabled", [Condition(field: .host, pattern: "*")], chrome, enabled: false),
            rule("work", [Condition(field: .host, pattern: "*.corp.com")], brave),
            rule("all", [Condition(field: .host, pattern: "*")], chrome),
        ]
        #expect(RuleEngine.decide(url: URL(string: "https://wiki.corp.com/x")!, sourceBundleID: nil, config: config).rule?.name == "work")
        #expect(RuleEngine.decide(url: URL(string: "https://other.com")!, sourceBundleID: nil, config: config).rule?.name == "all")
    }

    @Test func allConditionsMustMatch() {
        let slackWork = rule("slack work", [
            Condition(field: .sourceApp, pattern: "com.tinyspeck.slackmacgap"),
            Condition(field: .url, pattern: "https://github.com/corp/*"),
        ], brave)
        let rules = [slackWork]
        let url = URL(string: "https://github.com/corp/repo")!
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: "com.tinyspeck.slackmacgap", rules: rules) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: "com.apple.mail", rules: rules) == nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: rules) == nil)
        #expect(RuleEngine.firstMatch(url: URL(string: "https://github.com/me/repo")!,
                                      sourceBundleID: "com.tinyspeck.slackmacgap", rules: rules) == nil)
    }

    @Test func commaSeparatedAlternatives() {
        let rules = [rule("apps", [Condition(field: .sourceApp, pattern: "com.a, com.b")], brave)]
        let url = URL(string: "https://x.com")!
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: "com.b", rules: rules) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: "com.c", rules: rules) == nil)
    }

    @Test func emptyRulesAndPatternsNeverMatch() {
        let url = URL(string: "https://x.com")!
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: "a", rules: [rule("none", [], brave)]) == nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: "a",
                                      rules: [rule("blank", [Condition(field: .host, pattern: " ")], brave)]) == nil)
    }

    // MARK: - URL Regex

    @Test func urlRegexMatchesFullURLAndAllowsCommasInQuantifiers() {
        let prRule = rule("pr", [
            Condition(field: .urlRegex, pattern: #"^https://github\.com/[^/]+/[^/]+/pull/\d{1,5}$"#),
        ], brave)

        #expect(RuleEngine.firstMatch(url: URL(string: "https://github.com/org/repo/pull/42")!,
                                      sourceBundleID: nil, rules: [prRule]) != nil)
        #expect(RuleEngine.firstMatch(url: URL(string: "HTTPS://GITHUB.COM/org/repo/pull/12345")!,
                                      sourceBundleID: nil, rules: [prRule]) != nil)
        #expect(RuleEngine.firstMatch(url: URL(string: "https://github.com/org/repo/pull/123456")!,
                                      sourceBundleID: nil, rules: [prRule]) == nil)
        #expect(RuleEngine.firstMatch(url: URL(string: "http://github.com/org/repo/pull/42")!,
                                      sourceBundleID: nil, rules: [prRule]) == nil)
    }

    @Test func urlRegexInvalidOrBlankNeverMatchesAndReportsValidationError() {
        let invalid = rule("bad", [Condition(field: .urlRegex, pattern: "[unclosed")], brave)
        let blank = rule("blank", [Condition(field: .urlRegex, pattern: "   ")], brave)
        let url = URL(string: "https://example.com")!

        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [invalid, blank]) == nil)
        #expect(RuleEngine.validateRegex("[unclosed") != nil)
        #expect(RuleEngine.validateRegex("   ") != nil)
        #expect(RuleEngine.validateRegex(#"zoom\.us/j/\d+"#) == nil)
    }

    // MARK: - Schedule

    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func utcDate(year: Int, month: Int, day: Int, hour: Int, minute: Int) -> Date {
        let components = DateComponents(
            timeZone: TimeZone(secondsFromGMT: 0),
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )
        return utcCalendar().date(from: components)!
    }

    @Test func workingHoursScheduleMatchesWeekdays9To5() {
        // 2026-12-14 is Monday, 2026-12-18 is Friday, 2026-12-19 is Saturday.
        let workRule = rule("work hours", [
            Condition(field: .schedule, schedule: .workingHours),
        ], brave)
        let url = URL(string: "https://example.com")!
        let cal = utcCalendar()

        let mon0859 = RuleContext(date: utcDate(year: 2026, month: 12, day: 14, hour: 8, minute: 59), calendar: cal)
        let mon0900 = RuleContext(date: utcDate(year: 2026, month: 12, day: 14, hour: 9, minute: 0), calendar: cal)
        let fri1659 = RuleContext(date: utcDate(year: 2026, month: 12, day: 18, hour: 16, minute: 59), calendar: cal)
        let fri1700 = RuleContext(date: utcDate(year: 2026, month: 12, day: 18, hour: 17, minute: 0), calendar: cal)
        let sat1200 = RuleContext(date: utcDate(year: 2026, month: 12, day: 19, hour: 12, minute: 0), calendar: cal)

        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [workRule], context: mon0859) == nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [workRule], context: mon0900) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [workRule], context: fri1659) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [workRule], context: fri1700) == nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [workRule], context: sat1200) == nil)
    }

    @Test func weekendsAllDaySchedule() {
        let weekendRule = rule("weekends", [
            Condition(field: .schedule, schedule: .weekends),
        ], chrome)
        let url = URL(string: "https://example.com")!
        let cal = utcCalendar()

        let fri2359 = RuleContext(date: utcDate(year: 2026, month: 12, day: 18, hour: 23, minute: 59), calendar: cal)
        let sat0000 = RuleContext(date: utcDate(year: 2026, month: 12, day: 19, hour: 0, minute: 0), calendar: cal)
        let sun2359 = RuleContext(date: utcDate(year: 2026, month: 12, day: 20, hour: 23, minute: 59), calendar: cal)
        let mon0000 = RuleContext(date: utcDate(year: 2026, month: 12, day: 21, hour: 0, minute: 0), calendar: cal)

        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [weekendRule], context: fri2359) == nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [weekendRule], context: sat0000) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [weekendRule], context: sun2359) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [weekendRule], context: mon0000) == nil)
    }

    @Test func overnightScheduleWrapsIntoNextMorning() {
        let night = TimeSchedule(weekdays: [.friday], allDay: false, startMinute: 22 * 60, endMinute: 6 * 60)
        let nightRule = rule("night", [Condition(field: .schedule, schedule: night)], chrome)
        let url = URL(string: "https://example.com")!
        let cal = utcCalendar()

        let fri2159 = RuleContext(date: utcDate(year: 2026, month: 12, day: 18, hour: 21, minute: 59), calendar: cal)
        let fri2200 = RuleContext(date: utcDate(year: 2026, month: 12, day: 18, hour: 22, minute: 0), calendar: cal)
        let sat0300 = RuleContext(date: utcDate(year: 2026, month: 12, day: 19, hour: 3, minute: 0), calendar: cal)
        let sat0600 = RuleContext(date: utcDate(year: 2026, month: 12, day: 19, hour: 6, minute: 0), calendar: cal)

        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [nightRule], context: fri2159) == nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [nightRule], context: fri2200) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [nightRule], context: sat0300) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [nightRule], context: sat0600) == nil)
    }

    @Test func emptyWeekdaysScheduleNeverMatches() {
        let empty = TimeSchedule(weekdays: [], allDay: true, startMinute: 0, endMinute: 0)
        let emptyRule = rule("empty", [Condition(field: .schedule, schedule: empty)], brave)
        #expect(RuleEngine.firstMatch(url: URL(string: "https://example.com")!, sourceBundleID: nil, rules: [emptyRule]) == nil)
    }

    // MARK: - Location

    @Test func locationMatchesInsideAndOutsideRadius() {
        let pragueCenter = GeoCoordinate(latitude: 50.0875, longitude: 14.4214)
        // ~111 m north of pragueCenter
        let nearby = GeoCoordinate(latitude: 50.0885, longitude: 14.4214)
        // ~5 km away
        let farAway = GeoCoordinate(latitude: 50.1325, longitude: 14.4214)

        let officeRegion = LocationRegion(
            name: "Office",
            latitude: pragueCenter.latitude,
            longitude: pragueCenter.longitude,
            radiusMeters: 250,
            matchInside: true
        )
        let awayRegion = LocationRegion(
            name: "Office",
            latitude: pragueCenter.latitude,
            longitude: pragueCenter.longitude,
            radiusMeters: 250,
            matchInside: false
        )

        let atOffice = rule("at office", [Condition(field: .location, location: officeRegion)], brave)
        let awayFromOffice = rule("away", [Condition(field: .location, location: awayRegion)], chrome)
        let url = URL(string: "https://example.com")!

        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [atOffice], context: RuleContext(location: nearby)) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [atOffice], context: RuleContext(location: farAway)) == nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [atOffice], context: RuleContext(location: nil)) == nil)

        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [awayFromOffice], context: RuleContext(location: farAway)) != nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [awayFromOffice], context: RuleContext(location: nearby)) == nil)
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [awayFromOffice], context: RuleContext(location: nil)) == nil)
    }

    @Test func combinedHostScheduleLocationAndTargetAppRule() {
        let zoom = Target(bundleID: "us.zoom.xos")
        let office = LocationRegion(name: "Office", latitude: 50.0875, longitude: 14.4214, radiusMeters: 300)
        let meetingRule = rule("office zoom", [
            Condition(field: .urlRegex, pattern: #"zoom\.us/j/\d+"#),
            Condition(field: .schedule, schedule: .workingHours),
            Condition(field: .location, location: office),
        ], zoom)

        let url = URL(string: "https://us02web.zoom.us/j/123456789")!
        let cal = utcCalendar()
        let atOfficeDuringWork = RuleContext(
            date: utcDate(year: 2026, month: 12, day: 16, hour: 11, minute: 30),
            calendar: cal,
            location: GeoCoordinate(latitude: 50.0876, longitude: 14.4215)
        )
        let atOfficeOnWeekend = RuleContext(
            date: utcDate(year: 2026, month: 12, day: 19, hour: 11, minute: 30),
            calendar: cal,
            location: GeoCoordinate(latitude: 50.0876, longitude: 14.4215)
        )

        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [meetingRule], context: atOfficeDuringWork)?.action == .open(target: zoom))
        #expect(RuleEngine.firstMatch(url: url, sourceBundleID: nil, rules: [meetingRule], context: atOfficeOnWeekend) == nil)
    }
}

@Suite struct ProfileParserTests {
    let fixture = """
    {
      "profile": {
        "last_used": "Default",
        "info_cache": {
          "Profile 10": { "name": "Ten" },
          "Profile 2": { "name": "", "gaia_name": "Gaia Two" },
          "Default": { "name": "def", "user_name": "me@example.com", "profile_highlight_color": -15326446 },
          "Profile 1": { "name": "work", "default_avatar_fill_color": -16777216 }
        }
      }
    }
    """

    @Test func parsesFullLocalState() {
        let profiles = ProfileParser.parse(Data(fixture.utf8))
        #expect(profiles.map(\.directory) == ["Default", "Profile 1", "Profile 2", "Profile 10"])
        #expect(profiles[0].name == "def")
        #expect(profiles[0].email == "me@example.com")
        #expect(profiles[0].colorARGB == UInt32(truncatingIfNeeded: Int64(-15326446)))
        #expect(profiles[1].colorARGB == 0xFF00_0000)
        #expect(profiles[2].name == "Gaia Two")
        #expect(profiles[3].email == nil)
    }

    @Test func parsesInfoCacheOnly() {
        let data = Data(#"{ "Default": { "name": "solo" } }"#.utf8)
        #expect(ProfileParser.parse(data).map(\.name) == ["solo"])
    }

    @Test func garbageGivesNoProfiles() {
        #expect(ProfileParser.parse(Data("not json".utf8)).isEmpty)
    }
}

@Suite struct ConfigTests {
    @Test func roundTrip() throws {
        var config = Config()
        config.fallback = .open(target: Target(bundleID: "com.brave.Browser", profile: "Profile 1"))
        config.rules = [
            Rule(name: "r", conditions: [
                Condition(field: .host, pattern: "*.x.com"),
                Condition(field: .urlRegex, pattern: #"^https://x\.com/\w+"#),
                Condition(field: .schedule, schedule: .workingHours),
                Condition(field: .location, location: LocationRegion(name: "Office", latitude: 50.0875, longitude: 14.4214, radiusMeters: 250)),
            ], action: .open(target: Target(bundleID: "us.zoom.xos"))),
        ]
        config.hiddenTargets = [Target(bundleID: "com.apple.Safari")]
        config.customApps = ["us.zoom.xos", "com.figma.Desktop"]
        config.urlTransforms = [
            .stripTracking,
            URLTransform(name: "Old Reddit", summary: "Use old.reddit.com", isEnabled: true, script: URLTransform.rewriteHostTemplateScript),
        ]
        config.miniPreview = MiniPreviewSettings(
            width: 760,
            height: 560,
            position: .screenCenter,
            floatOnTop: false,
            ephemeralSession: false,
            javaScriptEnabled: true,
            closeOnOpenInBrowser: false,
            closeOnFocusLoss: true,
            preferredTarget: Target(bundleID: "com.apple.Safari")
        )
        let decoded = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config))
        #expect(decoded == config)
        #expect(decoded.usesLocationRules)
        #expect(decoded.hasScheduleRules)
    }

    @Test func miniPreviewActionAndDimensionClamping() throws {
        var config = Config()
        config.fallback = .miniPreview
        let decision = RuleEngine.decide(url: URL(string: "https://example.com")!, sourceBundleID: nil, config: config)
        #expect(decision.action == .miniPreview)

        let clamped = MiniPreviewSettings(width: 50, height: 9999)
        #expect(clamped.width == MiniPreviewSettings.minWidth)
        #expect(clamped.height == MiniPreviewSettings.maxHeight)
    }

    @Test func missingKeysUseDefaults() throws {
        let decoded = try JSONDecoder().decode(Config.self, from: Data(#"{ "rules": [] }"#.utf8))
        #expect(decoded.fallback == .showPicker)
        #expect(decoded.customApps.isEmpty)
        #expect(decoded.urlTransforms.map(\.builtInID) == [
            URLTransform.stripTrackingBuiltInID,
            URLTransform.httpToHTTPSBuiltInID,
            URLTransform.unwrapRedirectsBuiltInID,
        ])
        #expect(decoded.showMenuBarIcon)
        #expect(!decoded.usesLocationRules)
    }
}
