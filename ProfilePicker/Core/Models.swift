import Foundation

/// Where a link should be opened: a browser (optionally in a specific profile) or any other application.
nonisolated struct Target: Codable, Hashable, Sendable {
    /// Bundle identifier of the application, e.g. `com.brave.Browser` or `us.zoom.xos`.
    var bundleID: String
    /// Chromium profile directory, e.g. `Default` or `Profile 1`.
    /// `nil` opens the link the way the app normally would (a browser's last used profile, or a plain app).
    var profile: String?

    init(bundleID: String, profile: String? = nil) {
        self.bundleID = bundleID
        self.profile = profile
    }
}

/// What to do with a link.
nonisolated enum LinkAction: Codable, Hashable, Sendable {
    case showPicker
    case miniPreview
    case open(target: Target)
}

/// Configuration for the built-in mini-preview browser window.
nonisolated struct MiniPreviewSettings: Codable, Equatable, Hashable, Sendable {
    enum Position: String, Codable, CaseIterable, Sendable {
        case nearMouse
        case screenCenter
        case lastPosition
    }

    static let minWidth: Double = 360
    static let maxWidth: Double = 1800
    static let minHeight: Double = 280
    static let maxHeight: Double = 1400

    /// Window width in points.
    var width: Double = 900
    /// Window height in points.
    var height: Double = 640
    /// Where the mini-preview window opens.
    var position: Position = .nearMouse
    /// Keep the mini-preview floating above normal windows.
    var floatOnTop: Bool = true
    /// Use a non-persistent (private) web session without saving cookies or history.
    var ephemeralSession: Bool = true
    /// Enable JavaScript inside the mini-preview.
    var javaScriptEnabled: Bool = true
    /// Close the mini-preview automatically after handing the link off to a full browser/app.
    var closeOnOpenInBrowser: Bool = true
    /// Close the mini-preview when clicking outside it.
    var closeOnFocusLoss: Bool = false
    /// Preferred target for the one-click "Open in…" button (`nil` uses the system browser).
    var preferredTarget: Target?

    init() {}

    init(
        width: Double = 900,
        height: Double = 640,
        position: Position = .nearMouse,
        floatOnTop: Bool = true,
        ephemeralSession: Bool = true,
        javaScriptEnabled: Bool = true,
        closeOnOpenInBrowser: Bool = true,
        closeOnFocusLoss: Bool = false,
        preferredTarget: Target? = nil
    ) {
        self.width = Self.clampWidth(width)
        self.height = Self.clampHeight(height)
        self.position = position
        self.floatOnTop = floatOnTop
        self.ephemeralSession = ephemeralSession
        self.javaScriptEnabled = javaScriptEnabled
        self.closeOnOpenInBrowser = closeOnOpenInBrowser
        self.closeOnFocusLoss = closeOnFocusLoss
        self.preferredTarget = preferredTarget
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width = Self.clampWidth(try c.decodeIfPresent(Double.self, forKey: .width) ?? 900)
        height = Self.clampHeight(try c.decodeIfPresent(Double.self, forKey: .height) ?? 640)
        position = try c.decodeIfPresent(Position.self, forKey: .position) ?? .nearMouse
        floatOnTop = try c.decodeIfPresent(Bool.self, forKey: .floatOnTop) ?? true
        ephemeralSession = try c.decodeIfPresent(Bool.self, forKey: .ephemeralSession) ?? true
        javaScriptEnabled = try c.decodeIfPresent(Bool.self, forKey: .javaScriptEnabled) ?? true
        closeOnOpenInBrowser = try c.decodeIfPresent(Bool.self, forKey: .closeOnOpenInBrowser) ?? true
        closeOnFocusLoss = try c.decodeIfPresent(Bool.self, forKey: .closeOnFocusLoss) ?? false
        preferredTarget = try c.decodeIfPresent(Target.self, forKey: .preferredTarget)
    }

    static func clampWidth(_ value: Double) -> Double {
        guard value.isFinite else { return 900 }
        return min(max(value, minWidth), maxWidth)
    }

    static func clampHeight(_ value: Double) -> Double {
        guard value.isFinite else { return 640 }
        return min(max(value, minHeight), maxHeight)
    }
}

/// Day of the week, matching `Calendar.Component.weekday` (Sunday = 1 … Saturday = 7).
nonisolated enum Weekday: Int, Codable, CaseIterable, Hashable, Comparable, Identifiable, Sendable {
    case sunday = 1
    case monday = 2
    case tuesday = 3
    case wednesday = 4
    case thursday = 5
    case friday = 6
    case saturday = 7

    var id: Int { rawValue }

    static func < (lhs: Weekday, rhs: Weekday) -> Bool {
        lhs.displayOrder < rhs.displayOrder
    }

    /// Monday-first order (Mon = 0 … Sun = 6) for display and summaries.
    var displayOrder: Int {
        rawValue == 1 ? 6 : rawValue - 2
    }

    static let orderedMondayFirst: [Weekday] = [
        .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday,
    ]

    static let weekdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    static let weekends: Set<Weekday> = [.saturday, .sunday]
    static let everyDay: Set<Weekday> = Set(allCases)

    var shortName: String {
        switch self {
        case .sunday: "Sun"
        case .monday: "Mon"
        case .tuesday: "Tue"
        case .wednesday: "Wed"
        case .thursday: "Thu"
        case .friday: "Fri"
        case .saturday: "Sat"
        }
    }

    var veryShortName: String {
        switch self {
        case .sunday: "S"
        case .monday: "M"
        case .tuesday: "T"
        case .wednesday: "W"
        case .thursday: "T"
        case .friday: "F"
        case .saturday: "S"
        }
    }

    var previous: Weekday {
        rawValue == 1 ? .saturday : Weekday(rawValue: rawValue - 1)!
    }
}

/// A recurring weekly schedule, e.g. Mon–Fri 09:00–17:00 or weekends all day.
nonisolated struct TimeSchedule: Codable, Hashable, Sendable {
    /// Active days of the week. Must be non-empty to match.
    var weekdays: Set<Weekday>
    /// When `true`, matches the entire day on each selected weekday.
    var allDay: Bool
    /// Start time in minutes since midnight (`0..<1440`), e.g. `540` for 09:00.
    var startMinute: Int
    /// End time in minutes since midnight (`0..<1440`), e.g. `1020` for 17:00.
    /// When `endMinute < startMinute`, the window wraps overnight into the next day.
    var endMinute: Int

    init(
        weekdays: Set<Weekday> = Weekday.weekdays,
        allDay: Bool = false,
        startMinute: Int = 9 * 60,
        endMinute: Int = 17 * 60
    ) {
        self.weekdays = weekdays
        self.allDay = allDay
        self.startMinute = Self.clampMinute(startMinute)
        self.endMinute = Self.clampMinute(endMinute)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        weekdays = try c.decodeIfPresent(Set<Weekday>.self, forKey: .weekdays) ?? Weekday.weekdays
        allDay = try c.decodeIfPresent(Bool.self, forKey: .allDay) ?? false
        startMinute = Self.clampMinute(try c.decodeIfPresent(Int.self, forKey: .startMinute) ?? 9 * 60)
        endMinute = Self.clampMinute(try c.decodeIfPresent(Int.self, forKey: .endMinute) ?? 17 * 60)
    }

    static let workingHours = TimeSchedule(
        weekdays: Weekday.weekdays,
        allDay: false,
        startMinute: 9 * 60,
        endMinute: 17 * 60
    )

    static let weekends = TimeSchedule(
        weekdays: Weekday.weekends,
        allDay: true,
        startMinute: 0,
        endMinute: 0
    )

    static let everyDay = TimeSchedule(
        weekdays: Weekday.everyDay,
        allDay: true,
        startMinute: 0,
        endMinute: 0
    )

    static func clampMinute(_ minute: Int) -> Int {
        min(max(minute, 0), 23 * 60 + 59)
    }

    var isValid: Bool {
        !weekdays.isEmpty
    }

    var isOvernight: Bool {
        !allDay && startMinute > endMinute && endMinute > 0
    }

    var summary: String {
        guard !weekdays.isEmpty else { return "No days selected" }
        let daysText: String
        if weekdays == Weekday.everyDay {
            daysText = "Every day"
        } else if weekdays == Weekday.weekdays {
            daysText = "Weekdays"
        } else if weekdays == Weekday.weekends {
            daysText = "Weekends"
        } else {
            daysText = Weekday.orderedMondayFirst
                .filter { weekdays.contains($0) }
                .map(\.shortName)
                .joined(separator: ", ")
        }
        if allDay {
            return daysText
        }
        return "\(daysText), \(Self.formatTime(startMinute))–\(Self.formatTime(endMinute))"
    }

    static func formatTime(_ minute: Int) -> String {
        let clamped = clampMinute(minute)
        let hour = clamped / 60
        let min = clamped % 60
        return String(format: "%02d:%02d", hour, min)
    }
}

/// A geographic coordinate in decimal degrees.
nonisolated struct GeoCoordinate: Codable, Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite
            && (-90.0...90.0).contains(latitude)
            && (-180.0...180.0).contains(longitude)
    }

    /// Great-circle distance in meters using the Haversine formula.
    func distance(to other: GeoCoordinate) -> Double {
        let earthRadius = 6_371_000.0
        let lat1 = latitude * .pi / 180.0
        let lat2 = other.latitude * .pi / 180.0
        let dLat = (other.latitude - latitude) * .pi / 180.0
        let dLon = (other.longitude - longitude) * .pi / 180.0
        let sinHalfLat = sin(dLat / 2.0)
        let sinHalfLon = sin(dLon / 2.0)
        let a = sinHalfLat * sinHalfLat + cos(lat1) * cos(lat2) * sinHalfLon * sinHalfLon
        let c = 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
        return earthRadius * c
    }
}

/// A circular geographic area for location-based rules.
nonisolated struct LocationRegion: Codable, Hashable, Sendable {
    /// Optional human-readable label, e.g. "Office" or "Home".
    var name: String
    var latitude: Double?
    var longitude: Double?
    /// Radius in meters (must be positive).
    var radiusMeters: Double
    /// When `true`, matches inside the radius; when `false`, matches outside the radius.
    var matchInside: Bool

    init(
        name: String = "",
        latitude: Double? = nil,
        longitude: Double? = nil,
        radiusMeters: Double = 250,
        matchInside: Bool = true
    ) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
        self.matchInside = matchInside
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        latitude = try c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try c.decodeIfPresent(Double.self, forKey: .longitude)
        radiusMeters = try c.decodeIfPresent(Double.self, forKey: .radiusMeters) ?? 250
        matchInside = try c.decodeIfPresent(Bool.self, forKey: .matchInside) ?? true
    }

    var coordinate: GeoCoordinate? {
        guard let latitude, let longitude else { return nil }
        return GeoCoordinate(latitude: latitude, longitude: longitude)
    }

    var isValid: Bool {
        guard let coordinate, coordinate.isValid else { return false }
        return radiusMeters.isFinite && radiusMeters > 0
    }

    func matches(_ current: GeoCoordinate) -> Bool {
        guard let coordinate, isValid, current.isValid else { return false }
        let isInside = coordinate.distance(to: current) <= radiusMeters
        return matchInside ? isInside : !isInside
    }

    var summary: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place: String
        if !trimmed.isEmpty {
            place = trimmed
        } else if let latitude, let longitude {
            place = String(format: "%.4f, %.4f", latitude, longitude)
        } else {
            place = "unset location"
        }
        let radiusText = Self.formatRadius(radiusMeters)
        return matchInside ? "near \(place) (\(radiusText))" : "away from \(place) (\(radiusText))"
    }

    static func formatRadius(_ meters: Double) -> String {
        guard meters.isFinite && meters > 0 else { return "0 m" }
        if meters >= 1000 {
            let km = meters / 1000.0
            if km.truncatingRemainder(dividingBy: 1) == 0 {
                return "\(Int(km)) km"
            }
            return String(format: "%.1f km", km)
        }
        return "\(Int(meters.rounded())) m"
    }
}

/// A single check a link must pass for a rule to apply.
nonisolated struct Condition: Codable, Hashable, Identifiable, Sendable {
    enum Field: String, Codable, CaseIterable, Sendable {
        /// Bundle identifier of the app the link was clicked in, e.g. `com.tinyspeck.slackmacgap`.
        case sourceApp
        /// Host name, e.g. `*.example.com` (also matches `example.com`).
        case host
        /// Whole URL without the scheme, e.g. `github.com/my-org/*`.
        case url
        /// Regular expression matched against the full URL string.
        case urlRegex
        /// Recurring day-of-week and time-of-day schedule.
        case schedule
        /// Geographic area with a radius in meters.
        case location
    }

    var id = UUID()
    var field: Field
    /// Pattern for `.sourceApp`, `.host`, `.url` (wildcards, comma-separated) and `.urlRegex` (regular expression).
    var pattern: String
    /// Used when `field == .schedule`.
    var schedule: TimeSchedule?
    /// Used when `field == .location`.
    var location: LocationRegion?

    init(
        field: Field,
        pattern: String = "",
        schedule: TimeSchedule? = nil,
        location: LocationRegion? = nil
    ) {
        self.field = field
        self.pattern = pattern
        self.schedule = schedule
        self.location = location
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        field = try c.decode(Field.self, forKey: .field)
        pattern = try c.decodeIfPresent(String.self, forKey: .pattern) ?? ""
        schedule = try c.decodeIfPresent(TimeSchedule.self, forKey: .schedule)
        location = try c.decodeIfPresent(LocationRegion.self, forKey: .location)
    }
}

/// A URL mutator attached to a specific rule (either a shared plugin from the library
/// or an inline custom JavaScript plugin owned by the rule).
nonisolated struct RuleTransform: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    /// Reference to a plugin in `Config.urlTransforms`, when using a shared plugin.
    var pluginID: UUID?
    /// Fallback identifier for built-in plugins (survives reset/import).
    var builtInID: String?
    /// Inline custom JavaScript plugin owned solely by this rule.
    var inlineTransform: URLTransform?

    var isInline: Bool { inlineTransform != nil }

    init(
        id: UUID = UUID(),
        pluginID: UUID? = nil,
        builtInID: String? = nil,
        inlineTransform: URLTransform? = nil
    ) {
        self.id = id
        self.pluginID = pluginID
        self.builtInID = builtInID
        self.inlineTransform = inlineTransform
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        pluginID = try c.decodeIfPresent(UUID.self, forKey: .pluginID)
        builtInID = try c.decodeIfPresent(String.self, forKey: .builtInID)
        inlineTransform = try c.decodeIfPresent(URLTransform.self, forKey: .inlineTransform)
    }

    static func plugin(_ transform: URLTransform) -> RuleTransform {
        RuleTransform(pluginID: transform.id, builtInID: transform.builtInID, inlineTransform: nil)
    }

    static func inline(_ transform: URLTransform) -> RuleTransform {
        RuleTransform(pluginID: nil, builtInID: nil, inlineTransform: transform)
    }

    /// Resolves this rule mutator to the executable `URLTransform`.
    func resolve(in library: [URLTransform]) -> URLTransform? {
        if let inlineTransform {
            return inlineTransform
        }
        if let pluginID, let match = library.first(where: { $0.id == pluginID }) {
            return match
        }
        if let builtInID {
            if let match = library.first(where: { $0.builtInID == builtInID }) {
                return match
            }
            return URLTransform.builtIn(for: builtInID)
        }
        return nil
    }
}

/// "When all of these conditions match, do this."
nonisolated struct Rule: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var isEnabled: Bool = true
    var conditions: [Condition]
    /// URL mutators applied only when this rule matches (after global URL plugins).
    var urlTransforms: [RuleTransform] = []
    var action: LinkAction

    init(
        name: String,
        isEnabled: Bool = true,
        conditions: [Condition],
        urlTransforms: [RuleTransform] = [],
        action: LinkAction
    ) {
        self.name = name
        self.isEnabled = isEnabled
        self.conditions = conditions
        self.urlTransforms = urlTransforms
        self.action = action
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        conditions = try c.decodeIfPresent([Condition].self, forKey: .conditions) ?? []
        urlTransforms = try c.decodeIfPresent([RuleTransform].self, forKey: .urlTransforms) ?? []
        action = try c.decodeIfPresent(LinkAction.self, forKey: .action) ?? .showPicker
    }
}

/// A sandboxed JavaScript plugin that inspects and optionally rewrites incoming URLs
/// before rules are evaluated and before the link is opened.
nonisolated struct URLTransform: Codable, Hashable, Identifiable, Sendable {
    static let stripTrackingBuiltInID = "builtin.strip-tracking"
    static let httpToHTTPSBuiltInID = "builtin.http-to-https"
    static let unwrapRedirectsBuiltInID = "builtin.unwrap-redirects"

    var id = UUID()
    /// Stable identifier for built-in plugins (e.g. `"builtin.strip-tracking"`), `nil` for user plugins.
    var builtInID: String?
    var name: String
    var summary: String
    var isEnabled: Bool
    /// Sandboxed JavaScript source defining `function transform(url, context) { ... }`.
    var script: String

    var isBuiltIn: Bool { builtInID != nil }

    init(
        id: UUID = UUID(),
        builtInID: String? = nil,
        name: String,
        summary: String = "",
        isEnabled: Bool = true,
        script: String
    ) {
        self.id = id
        self.builtInID = builtInID
        self.name = name
        self.summary = summary
        self.isEnabled = isEnabled
        self.script = script
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        builtInID = try c.decodeIfPresent(String.self, forKey: .builtInID)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        script = try c.decodeIfPresent(String.self, forKey: .script) ?? ""
    }

    /// Built-in plugins installed by default.
    static var defaults: [URLTransform] {
        [stripTracking, httpToHTTPS, unwrapRedirects]
    }

    /// Built-in plugin that strips common analytics, ad-click and share tracking query parameters.
    static var stripTracking: URLTransform {
        URLTransform(
            builtInID: stripTrackingBuiltInID,
            name: "Strip Tracking",
            summary: "Removes utm_*, fbclid, gclid, and other common tracking parameters.",
            isEnabled: true,
            script: stripTrackingScript
        )
    }

    /// Built-in plugin that upgrades `http://` links to `https://`, skipping local/private hosts.
    static var httpToHTTPS: URLTransform {
        URLTransform(
            builtInID: httpToHTTPSBuiltInID,
            name: "Upgrade HTTP to HTTPS",
            summary: "Upgrades http:// links to https:// (skips localhost and local network addresses).",
            isEnabled: false,
            script: httpToHTTPSScript
        )
    }

    /// Built-in plugin that unwraps common redirect links (Google, Outlook SafeLinks, Facebook, Slack).
    static var unwrapRedirects: URLTransform {
        URLTransform(
            builtInID: unwrapRedirectsBuiltInID,
            name: "Unwrap Redirects",
            summary: "Extracts the destination URL from Google, Outlook SafeLinks, Facebook, and Slack redirects.",
            isEnabled: false,
            script: unwrapRedirectTemplateScript
        )
    }

    static func builtIn(for id: String) -> URLTransform? {
        defaults.first { $0.builtInID == id }
    }

    static let stripTrackingScript = #"""
    // Removes common analytics, ad-click, email, and share tracking parameters.
    // Runs in a sandboxed JavaScript environment (no network or file access).

    const EXACT_PARAMS = new Set([
      // Ad click & attribution IDs
      "fbclid", "gclid", "gclsrc", "gbraid", "wbraid", "dclid", "msclkid",
      "twclid", "ttclid", "li_fat_id", "yclid", "wickedid", "epik",
      "sccid", "sclid", "irclickid", "rdt_cid", "rb_clickid",
      // Email & marketing automation
      "mc_cid", "mc_eid", "mkt_tok", "_hsenc", "_hsmi", "hsctatracking",
      "vero_id", "vero_conv", "oly_anon_id", "oly_enc_id", "s_cid",
      "ml_subscriber", "ml_subscriber_hash",
      // Analytics & social share tokens
      "_ga", "_gl", "_gac", "_ke", "igshid", "igsh",
      "ref_src", "ref_url", "_branch_match_id", "_branch_referrer",
      "icid", "ncid", "cmpid",
      "ga_source", "ga_medium", "ga_term", "ga_content", "ga_campaign", "ga_place",
    ]);

    const PREFIXES = ["utm_", "mtm_", "pk_", "hsa_"];

    const HOST_PARAMS = [
      { match: (h) => h === "youtube.com" || h.endsWith(".youtube.com") || h === "youtu.be",
        params: new Set(["si", "feature", "pp"]) },
      { match: (h) => h === "spotify.com" || h.endsWith(".spotify.com"),
        params: new Set(["si", "nd", "dlsi"]) },
      { match: (h) => h === "x.com" || h === "twitter.com" || h.endsWith(".twitter.com"),
        params: new Set(["s", "t"]) },
      { match: (h) => /(^|\.)amazon\.[a-z.]+$/.test(h),
        params: new Set(["tag", "linkcode", "linkid", "ascsubtag", "ref_", "dib", "dib_tag", "psc"]),
        prefixes: ["pd_rd_", "pf_rd_"] },
    ];

    function shouldStrip(key, hostRule) {
      const k = key.toLowerCase();
      if (EXACT_PARAMS.has(k)) return true;
      for (const prefix of PREFIXES) {
        if (k.startsWith(prefix)) return true;
      }
      if (hostRule) {
        if (hostRule.params && hostRule.params.has(k)) return true;
        if (hostRule.prefixes) {
          for (const prefix of hostRule.prefixes) {
            if (k.startsWith(prefix)) return true;
          }
        }
      }
      return false;
    }

    function transform(url, context) {
      const u = new URL(url);
      if (!u.search) return url;

      const host = u.hostname.toLowerCase();
      const hostRule = HOST_PARAMS.find((r) => r.match(host));

      const toDelete = [];
      for (const key of u.searchParams.keys()) {
        if (shouldStrip(key, hostRule)) {
          toDelete.push(key);
        }
      }
      if (toDelete.length === 0) return url;

      for (const key of toDelete) {
        u.searchParams.delete(key);
      }
      return u.toString();
    }
    """#

    static let httpToHTTPSScript = #"""
    // Upgrades http:// links to https://, skipping localhost and private LAN addresses.
    function isLocalHost(host) {
      const h = host.toLowerCase();
      if (!h || h === "localhost" || h === "::1" || h === "[::1]") return true;
      if (h.endsWith(".local") || h.endsWith(".localhost") || h.endsWith(".internal")) return true;
      if (!h.includes(".")) return true; // single-label intranet hostname
      if (/^127\./.test(h) || /^10\./.test(h) || /^192\.168\./.test(h)) return true;
      if (/^172\.(1[6-9]|2\d|3[0-1])\./.test(h)) return true;
      if (/^169\.254\./.test(h)) return true;
      return false;
    }

    function transform(url, context) {
      const u = new URL(url);
      if (u.protocol !== "http:" || isLocalHost(u.hostname)) {
        return url;
      }
      u.protocol = "https:";
      if (u.port === "80") {
        u.port = "";
      }
      return u.toString();
    }
    """#

    static let starterTemplateScript = #"""
    // Return a modified URL string, or null/undefined to leave the link unchanged.
    // Available: new URL(url), u.searchParams, context.sourceApp, console.log(...)
    function transform(url, context) {
      const u = new URL(url);
      // Example: rewrite reddit.com to old.reddit.com
      // if (u.hostname === "www.reddit.com" || u.hostname === "reddit.com") {
      //   u.hostname = "old.reddit.com";
      //   return u.toString();
      // }
      return url;
    }
    """#

    static let unwrapRedirectTemplateScript = #"""
    // Unwraps redirect links from Google, Outlook SafeLinks, Facebook/Instagram, and Slack.
    function extractHTTP(candidate) {
      if (!candidate || typeof candidate !== "string") return null;
      const trimmed = candidate.trim();
      return /^https?:\/\//i.test(trimmed) ? trimmed : null;
    }

    function transform(url, context) {
      const u = new URL(url);
      const h = u.hostname.toLowerCase();

      // Google /url?q=... or /url?url=...
      if ((h === "google.com" || h.endsWith(".google.com")) && u.pathname === "/url") {
        return extractHTTP(u.searchParams.get("q") || u.searchParams.get("url")) || url;
      }

      // Microsoft Outlook SafeLinks
      if (h.endsWith(".safelinks.protection.outlook.com")) {
        return extractHTTP(u.searchParams.get("url")) || url;
      }

      // Facebook / Instagram outbound redirectors
      if ((h === "l.facebook.com" || h === "lm.facebook.com" || h === "l.instagram.com") && u.pathname === "/l.php") {
        return extractHTTP(u.searchParams.get("u")) || url;
      }

      // Slack redirector
      if (h === "slack-redir.net" && u.pathname === "/link") {
        return extractHTTP(u.searchParams.get("url")) || url;
      }

      return url;
    }
    """#

    static let rewriteHostTemplateScript = #"""
    // Redirects a host to an alternative frontend or domain.
    function transform(url, context) {
      const u = new URL(url);
      if (u.hostname === "www.reddit.com" || u.hostname === "reddit.com") {
        u.hostname = "old.reddit.com";
        return u.toString();
      }
      return url;
    }
    """#
}

/// Everything the user configures. Persisted as JSON.
nonisolated struct Config: Codable, Equatable, Sendable {
    /// Checked top to bottom; the first enabled rule whose conditions all match wins.
    var rules: [Rule] = []
    /// Sandboxed JavaScript URL transforms run top to bottom before rule matching.
    var urlTransforms: [URLTransform] = URLTransform.defaults
    /// Built-in URL plugins the user explicitly deleted, so updates do not re-add them.
    var dismissedBuiltInTransforms: Set<String> = []
    /// What happens when no rule matches.
    var fallback: LinkAction = .showPicker
    /// Settings for the built-in mini-preview browser window.
    var miniPreview: MiniPreviewSettings = MiniPreviewSettings()
    /// Browsers, profiles or apps not shown in the picker.
    var hiddenTargets: Set<Target> = []
    /// Additional non-browser applications (bundle IDs) shown in the picker and target menus.
    var customApps: [String] = []
    /// The browser that was the system default before Profile Picker took over.
    var systemBrowserID: String?
    var showMenuBarIcon: Bool = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rules = try c.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        urlTransforms = try c.decodeIfPresent([URLTransform].self, forKey: .urlTransforms) ?? URLTransform.defaults
        dismissedBuiltInTransforms = try c.decodeIfPresent(Set<String>.self, forKey: .dismissedBuiltInTransforms) ?? []
        fallback = try c.decodeIfPresent(LinkAction.self, forKey: .fallback) ?? .showPicker
        miniPreview = try c.decodeIfPresent(MiniPreviewSettings.self, forKey: .miniPreview) ?? MiniPreviewSettings()
        hiddenTargets = try c.decodeIfPresent(Set<Target>.self, forKey: .hiddenTargets) ?? []
        customApps = try c.decodeIfPresent([String].self, forKey: .customApps) ?? []
        systemBrowserID = try c.decodeIfPresent(String.self, forKey: .systemBrowserID)
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
    }

    /// Whether any enabled rule requires the Mac's current geographic location.
    var usesLocationRules: Bool {
        rules.contains { rule in
            rule.isEnabled && rule.conditions.contains { $0.field == .location }
        }
    }

    /// Whether any rule (enabled or disabled) uses a schedule condition.
    var hasScheduleRules: Bool {
        rules.contains { rule in
            rule.conditions.contains { $0.field == .schedule }
        }
    }

    /// Whether any rule (enabled or disabled) uses a location condition.
    var hasLocationRules: Bool {
        rules.contains { rule in
            rule.conditions.contains { $0.field == .location }
        }
    }
}

/// The app a link was clicked in.
nonisolated struct SourceApp: Hashable, Sendable {
    var bundleID: String
    var name: String
}

/// A link Profile Picker has been asked to open.
nonisolated struct LinkRequest: Sendable {
    var url: URL
    var source: SourceApp?
    /// The user held ⌥ Option while clicking: always show the picker.
    var forcePicker: Bool = false
}

/// A browser profile, read from the browser's `Local State` file.
nonisolated struct BrowserProfile: Hashable, Identifiable, Sendable {
    var id: String { directory }
    /// Directory name inside the browser's data folder, e.g. `Profile 1`. Stable across renames.
    var directory: String
    /// Name shown in the browser, e.g. `Work`.
    var name: String
    var email: String?
    /// Profile color as 0xAARRGGBB, when the browser stores one.
    var colorARGB: UInt32?
}
