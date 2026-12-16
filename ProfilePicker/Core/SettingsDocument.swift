import Foundation

/// A portable snapshot of the settings that can be moved between Macs.
///
/// `Config.systemBrowserID` is deliberately absent: it records the browser that was the system
/// default on *this* Mac, not a preference. `applied(to:)` keeps the current value.
nonisolated struct SettingsSnapshot: Codable, Equatable, Sendable {
    var rules: [Rule]
    var urlTransforms: [URLTransform]
    var dismissedBuiltInTransforms: [String]
    var fallback: LinkAction
    var miniPreview: MiniPreviewSettings
    var hiddenTargets: [Target]
    var customApps: [String]
    var showMenuBarIcon: Bool

    init(config: Config) {
        rules = config.rules
        urlTransforms = config.urlTransforms
        dismissedBuiltInTransforms = config.dismissedBuiltInTransforms.sorted()
        fallback = config.fallback
        miniPreview = config.miniPreview
        hiddenTargets = config.hiddenTargets.sorted {
            if $0.bundleID != $1.bundleID { return $0.bundleID < $1.bundleID }
            return ($0.profile ?? "") < ($1.profile ?? "")
        }
        customApps = Self.normalizedApps(config.customApps)
        showMenuBarIcon = config.showMenuBarIcon
    }

    init(
        rules: [Rule] = [],
        urlTransforms: [URLTransform] = URLTransform.defaults,
        dismissedBuiltInTransforms: [String] = [],
        fallback: LinkAction = .showPicker,
        miniPreview: MiniPreviewSettings = MiniPreviewSettings(),
        hiddenTargets: [Target] = [],
        customApps: [String] = [],
        showMenuBarIcon: Bool = true
    ) {
        self.rules = rules
        self.urlTransforms = urlTransforms
        self.dismissedBuiltInTransforms = dismissedBuiltInTransforms
        self.fallback = fallback
        self.miniPreview = miniPreview
        self.hiddenTargets = hiddenTargets
        self.customApps = customApps
        self.showMenuBarIcon = showMenuBarIcon
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rules = try c.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        urlTransforms = try c.decodeIfPresent([URLTransform].self, forKey: .urlTransforms) ?? URLTransform.defaults
        dismissedBuiltInTransforms = try c.decodeIfPresent([String].self, forKey: .dismissedBuiltInTransforms) ?? []
        fallback = try c.decodeIfPresent(LinkAction.self, forKey: .fallback) ?? .showPicker
        miniPreview = try c.decodeIfPresent(MiniPreviewSettings.self, forKey: .miniPreview) ?? MiniPreviewSettings()
        hiddenTargets = try c.decodeIfPresent([Target].self, forKey: .hiddenTargets) ?? []
        customApps = try c.decodeIfPresent([String].self, forKey: .customApps) ?? []
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
    }

    func validate() throws {
        if case .open(let target) = fallback, Self.isBlank(target) {
            throw SettingsDocumentError.invalidTarget
        }
        if let target = miniPreview.preferredTarget, Self.isBlank(target) {
            throw SettingsDocumentError.invalidTarget
        }
        for rule in rules {
            if case .open(let target) = rule.action, Self.isBlank(target) {
                throw SettingsDocumentError.invalidTarget
            }
        }
        if hiddenTargets.contains(where: Self.isBlank) {
            throw SettingsDocumentError.invalidTarget
        }
        if customApps.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            throw SettingsDocumentError.invalidTarget
        }
    }

    /// Applies the portable fields to `config` and keeps the machine-local previous default browser.
    ///
    /// Rule, condition and plugin identities are regenerated so a hand-edited file with duplicate IDs
    /// cannot confuse SwiftUI's `ForEach`.
    func applied(to config: Config) -> Config {
        var result = config
        var pluginIDMap: [UUID: UUID] = [:]
        result.urlTransforms = urlTransforms.map { transform in
            let imported = Self.imported(transform)
            pluginIDMap[transform.id] = imported.id
            return imported
        }
        result.dismissedBuiltInTransforms = Set(Self.normalizedApps(dismissedBuiltInTransforms))
        result.rules = rules.map { Self.imported($0, pluginIDMap: pluginIDMap) }
        result.fallback = Self.normalized(fallback)
        var preview = miniPreview
        preview.width = MiniPreviewSettings.clampWidth(preview.width)
        preview.height = MiniPreviewSettings.clampHeight(preview.height)
        preview.preferredTarget = preview.preferredTarget.map(Self.normalized)
        result.miniPreview = preview
        result.hiddenTargets = Set(hiddenTargets.map { Self.normalized($0) })
        result.customApps = Self.normalizedApps(customApps)
        result.showMenuBarIcon = showMenuBarIcon
        return result
    }

    private static func imported(_ transform: URLTransform) -> URLTransform {
        var copy = transform
        copy.id = UUID()
        copy.name = transform.name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.summary = transform.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    private static func isBlank(_ target: Target) -> Bool {
        target.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func normalizedApps(_ apps: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in apps {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    private static func imported(_ rule: Rule, pluginIDMap: [UUID: UUID]) -> Rule {
        var copy = rule
        copy.id = UUID()
        copy.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.action = normalized(rule.action)
        copy.conditions = rule.conditions.map { condition in
            var copy = condition
            copy.id = UUID()
            copy.pattern = condition.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            if var schedule = copy.schedule {
                schedule.startMinute = TimeSchedule.clampMinute(schedule.startMinute)
                schedule.endMinute = TimeSchedule.clampMinute(schedule.endMinute)
                copy.schedule = schedule
            }
            if var location = copy.location {
                location.name = location.name.trimmingCharacters(in: .whitespacesAndNewlines)
                copy.location = location
            }
            return copy
        }
        copy.urlTransforms = rule.urlTransforms.map { item in
            var copy = item
            copy.id = UUID()
            if let oldPluginID = item.pluginID, let mapped = pluginIDMap[oldPluginID] {
                copy.pluginID = mapped
            }
            if let inline = item.inlineTransform {
                copy.inlineTransform = imported(inline)
            }
            return copy
        }
        return copy
    }

    private static func normalized(_ action: LinkAction) -> LinkAction {
        switch action {
        case .showPicker:
            return .showPicker
        case .miniPreview:
            return .miniPreview
        case .open(let target):
            return .open(target: normalized(target))
        }
    }

    private static func normalized(_ target: Target) -> Target {
        let profile = target.profile?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Target(
            bundleID: target.bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
            profile: profile?.isEmpty == true ? nil : profile
        )
    }
}

/// The JSON envelope written by “Export Settings…”.
///
/// The envelope lets an import tell a settings file from arbitrary JSON and reject files from a
/// future version instead of silently dropping fields it does not understand.
nonisolated struct SettingsDocument: Codable, Equatable, Sendable {
    static let format = "cz.ondralinek.ppicker.settings"
    static let currentVersion = 4

    var format: String
    var version: Int
    var exportedAt: Date
    var generator: String?
    var settings: SettingsSnapshot

    init(
        settings: SettingsSnapshot,
        exportedAt: Date = Date(),
        generator: String? = nil
    ) {
        self.format = Self.format
        self.version = Self.currentVersion
        self.exportedAt = exportedAt
        self.generator = generator
        self.settings = settings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        version = try c.decode(Int.self, forKey: .version)
        exportedAt = try c.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
        generator = try c.decodeIfPresent(String.self, forKey: .generator)
        settings = try c.decode(SettingsSnapshot.self, forKey: .settings)
    }

    static func make(
        config: Config,
        exportedAt: Date = Date(),
        generator: String? = nil
    ) -> SettingsDocument {
        SettingsDocument(
            settings: SettingsSnapshot(config: config),
            exportedAt: exportedAt,
            generator: generator
        )
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data
    }

    static func decode(_ data: Data) throws -> SettingsSnapshot {
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else {
            throw SettingsDocumentError.invalidJSON
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // Read the envelope before the settings: a file from a newer version may use a shape this
        // build cannot decode, and “update the app” is a more useful message than “not a settings file”.
        let header: Header
        do {
            header = try decoder.decode(Header.self, from: data)
        } catch {
            throw SettingsDocumentError.notSettingsFile
        }
        guard header.format == Self.format else {
            throw SettingsDocumentError.notSettingsFile
        }
        guard (1...Self.currentVersion).contains(header.version) else {
            throw SettingsDocumentError.unsupportedVersion(header.version)
        }

        let document: SettingsDocument
        do {
            document = try decoder.decode(SettingsDocument.self, from: data)
        } catch {
            throw SettingsDocumentError.notSettingsFile
        }
        try document.settings.validate()
        return document.settings
    }

    private struct Header: Decodable {
        var format: String
        var version: Int
    }
}

nonisolated enum SettingsDocumentError: LocalizedError, Equatable, Sendable {
    case invalidJSON
    case notSettingsFile
    case unsupportedVersion(Int)
    case invalidTarget

    var errorDescription: String? {
        switch self {
        case .invalidJSON:
            "The file is not valid JSON."
        case .notSettingsFile:
            "The file is not a Profile Picker settings file."
        case .unsupportedVersion(let version):
            "This settings file uses format version \(version), but this build understands version "
                + "\(SettingsDocument.currentVersion). Update Profile Picker and try again."
        case .invalidTarget:
            "The settings file contains a rule, fallback or application entry without an application."
        }
    }
}
