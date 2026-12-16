import Foundation
import Testing
@testable import ProfilePicker

@Suite struct SettingsDocumentTests {
    private func sampleConfig() -> Config {
        var config = Config()
        config.fallback = .open(target: Target(bundleID: "com.brave.Browser", profile: "Profile 1"))
        config.rules = [
            Rule(
                name: "GitHub",
                conditions: [Condition(field: .host, pattern: "*.github.com")],
                action: .open(target: Target(bundleID: "com.google.Chrome"))
            ),
            Rule(
                name: "Slack",
                conditions: [Condition(field: .sourceApp, pattern: "com.tinyspeck.slackmacgap")],
                action: .showPicker
            ),
            Rule(
                name: "Office Zoom",
                conditions: [
                    Condition(field: .urlRegex, pattern: #"zoom\.us/j/\d+"#),
                    Condition(field: .schedule, schedule: .workingHours),
                    Condition(field: .location, location: LocationRegion(name: "Office", latitude: 50.0875, longitude: 14.4214, radiusMeters: 300)),
                ],
                action: .open(target: Target(bundleID: "us.zoom.xos"))
            ),
        ]
        config.hiddenTargets = [
            Target(bundleID: "com.brave.Browser", profile: "Profile 2"),
            Target(bundleID: "com.apple.Safari"),
        ]
        config.customApps = ["us.zoom.xos", "com.figma.Desktop"]
        config.urlTransforms = [
            .stripTracking,
            URLTransform(name: "Unwrap", summary: "Unwrap Google redirects", isEnabled: false, script: URLTransform.unwrapRedirectTemplateScript),
        ]
        config.dismissedBuiltInTransforms = [URLTransform.httpToHTTPSBuiltInID]
        config.miniPreview = MiniPreviewSettings(
            width: 820,
            height: 600,
            position: .lastPosition,
            floatOnTop: true,
            ephemeralSession: true,
            javaScriptEnabled: false,
            closeOnOpenInBrowser: true,
            closeOnFocusLoss: true,
            preferredTarget: Target(bundleID: "com.brave.Browser", profile: "Profile 1")
        )
        config.showMenuBarIcon = false
        config.systemBrowserID = "com.apple.Safari"
        return config
    }

    @Test func roundTripKeepsPortableSettings() throws {
        let config = sampleConfig()
        let data = try SettingsDocument.make(
            config: config,
            exportedAt: Date(timeIntervalSince1970: 0),
            generator: "Profile Picker test"
        ).encoded()

        let snapshot = try SettingsDocument.decode(data)
        #expect(snapshot.rules == config.rules)
        #expect(snapshot.urlTransforms == config.urlTransforms)
        #expect(Set(snapshot.dismissedBuiltInTransforms) == config.dismissedBuiltInTransforms)
        #expect(snapshot.fallback == config.fallback)
        #expect(snapshot.miniPreview == config.miniPreview)
        #expect(Set(snapshot.hiddenTargets) == config.hiddenTargets)
        #expect(snapshot.customApps == config.customApps)
        #expect(snapshot.showMenuBarIcon == false)

        let applied = snapshot.applied(to: Config())
        #expect(applied.dismissedBuiltInTransforms == config.dismissedBuiltInTransforms)
        #expect(applied.miniPreview == config.miniPreview)
        #expect(applied.customApps == config.customApps)
    }

    @Test func exportWritesAVersionedEnvelopeWithoutTheSystemBrowser() throws {
        let data = try SettingsDocument.make(config: sampleConfig()).encoded()
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["format"] as? String == SettingsDocument.format)
        #expect(object["version"] as? Int == SettingsDocument.currentVersion)
        #expect(!String(decoding: data, as: UTF8.self).contains("systemBrowserID"))
    }

    @Test func applyingKeepsTheCurrentSystemBrowser() {
        var current = Config()
        current.systemBrowserID = "com.apple.Safari"

        let applied = SettingsSnapshot(config: sampleConfig()).applied(to: current)
        #expect(applied.systemBrowserID == "com.apple.Safari")
    }

    @Test func applyingRemapsPerRulePluginReferencesAcrossRegeneratedIDs() {
        var config = Config()
        let customPlugin = URLTransform(
            name: "Custom Rewriter",
            isEnabled: false,
            script: URLTransform.rewriteHostTemplateScript
        )
        config.urlTransforms = [.stripTracking, customPlugin]
        config.rules = [
            Rule(
                name: "Reddit",
                conditions: [Condition(field: .host, pattern: "*.reddit.com")],
                urlTransforms: [
                    .plugin(customPlugin),
                    .inline(URLTransform(name: "Inline", script: URLTransform.starterTemplateScript)),
                ],
                action: .showPicker
            ),
        ]

        let applied = SettingsSnapshot(config: config).applied(to: Config())
        let importedCustom = applied.urlTransforms.first { $0.name == "Custom Rewriter" }
        let importedRef = applied.rules.first?.urlTransforms.first
        #expect(importedCustom != nil)
        #expect(importedCustom?.id != customPlugin.id)
        #expect(importedRef?.pluginID == importedCustom?.id)
        #expect(importedRef?.resolve(in: applied.urlTransforms)?.name == "Custom Rewriter")
        #expect(applied.rules.first?.urlTransforms.last?.inlineTransform?.name == "Inline")
    }

    @Test func applyingRegeneratesRuleAndConditionIdentities() {
        var config = Config()
        let duplicateID = UUID()
        var first = Rule(name: "One", conditions: [Condition(field: .host, pattern: "one.example")], action: .showPicker)
        first.id = duplicateID
        var second = Rule(name: "Two", conditions: [Condition(field: .host, pattern: "two.example")], action: .showPicker)
        second.id = duplicateID
        config.rules = [first, second]

        let applied = SettingsSnapshot(config: config).applied(to: Config())
        #expect(Set(applied.rules.map(\.id)).count == 2)
        let conditionIDs = applied.rules.flatMap(\.conditions).map(\.id)
        #expect(Set(conditionIDs).count == conditionIDs.count)
        #expect(applied.rules.map(\.name) == ["One", "Two"])
    }

    @Test func importTrimsIdentifiersAndPatterns() throws {
        let json = """
        {
          "format": "cz.ondralinek.ppicker.settings",
          "version": 1,
          "settings": {
            "fallback": {"open": {"target": {"bundleID": " com.brave.Browser ", "profile": " Profile 1 "}}},
            "rules": [{
              "name": "  Work  ",
              "conditions": [{"field": "host", "pattern": "  *.example.com  "}],
              "action": {"open": {"target": {"bundleID": " com.google.Chrome ", "profile": ""}}}
            }],
            "hiddenTargets": [{"bundleID": " com.apple.Safari "}]
          }
        }
        """

        let applied = try SettingsDocument.decode(Data(json.utf8)).applied(to: Config())
        #expect(applied.rules.first?.name == "Work")
        #expect(applied.rules.first?.conditions.first?.pattern == "*.example.com")
        #expect(applied.fallback == .open(target: Target(bundleID: "com.brave.Browser", profile: "Profile 1")))
        #expect(applied.rules.first?.action == .open(target: Target(bundleID: "com.google.Chrome")))
        #expect(applied.hiddenTargets == [Target(bundleID: "com.apple.Safari")])
    }

    @Test func acceptsMissingOptionalSettingsFields() throws {
        let json = """
        {
          "format": "cz.ondralinek.ppicker.settings",
          "version": 1,
          "settings": {}
        }
        """

        let snapshot = try SettingsDocument.decode(Data(json.utf8))
        #expect(snapshot.rules.isEmpty)
        #expect(snapshot.fallback == .showPicker)
        #expect(snapshot.hiddenTargets.isEmpty)
        #expect(snapshot.showMenuBarIcon)
    }

    @Test func rejectsMalformedJSON() {
        #expect(throws: SettingsDocumentError.invalidJSON) {
            _ = try SettingsDocument.decode(Data("not json".utf8))
        }
    }

    @Test func rejectsOtherJSON() {
        let data = Data(#"{"format":"something.else","version":1,"settings":{}}"#.utf8)
        #expect(throws: SettingsDocumentError.notSettingsFile) {
            _ = try SettingsDocument.decode(data)
        }
    }

    @Test func rejectsANewerVersion() throws {
        let data = try SettingsDocument.make(config: Config()).encoded()
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["version"] = SettingsDocument.currentVersion + 1
        let newer = try JSONSerialization.data(withJSONObject: object)

        #expect(throws: SettingsDocumentError.unsupportedVersion(SettingsDocument.currentVersion + 1)) {
            _ = try SettingsDocument.decode(newer)
        }
    }

    @Test func rejectsANewerVersionBeforeDecodingItsSettings() {
        let futureVersion = SettingsDocument.currentVersion + 1
        let json = """
        {
          "format": "cz.ondralinek.ppicker.settings",
          "version": \(futureVersion),
          "settings": "a shape this build does not know"
        }
        """

        #expect(throws: SettingsDocumentError.unsupportedVersion(futureVersion)) {
            _ = try SettingsDocument.decode(Data(json.utf8))
        }
    }

    @Test func rejectsBlankTargets() {
        let json = """
        {
          "format": "cz.ondralinek.ppicker.settings",
          "version": 1,
          "settings": {
            "fallback": {"open": {"target": {"bundleID": "   "}}}
          }
        }
        """

        #expect(throws: SettingsDocumentError.invalidTarget) {
            _ = try SettingsDocument.decode(Data(json.utf8))
        }
    }

    @Test func rejectsBlankCustomApp() {
        let json = """
        {
          "format": "cz.ondralinek.ppicker.settings",
          "version": 2,
          "settings": {
            "customApps": ["us.zoom.xos", "  "]
          }
        }
        """

        #expect(throws: SettingsDocumentError.invalidTarget) {
            _ = try SettingsDocument.decode(Data(json.utf8))
        }
    }
}
