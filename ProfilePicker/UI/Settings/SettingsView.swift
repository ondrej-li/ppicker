import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var state: AppState
    @State private var section: Section? = .general

    enum Section: String, CaseIterable, Identifiable {
        case general, browsers, urlPlugins, miniPreview, rules
        var id: Self { self }

        var title: String {
            switch self {
            case .general: "General"
            case .browsers: "Browsers & Apps"
            case .urlPlugins: "URL Plugins"
            case .miniPreview: "Mini-preview"
            case .rules: "Rules"
            }
        }

        var icon: String {
            switch self {
            case .general: "gearshape"
            case .browsers: "globe"
            case .urlPlugins: "wand.and.stars"
            case .miniPreview: "eye"
            case .rules: "arrow.triangle.branch"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { section in
                Label(section.title, systemImage: section.icon).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 180, max: 220)
        } detail: {
            switch section ?? .general {
            case .general: GeneralSettingsView(state: state)
            case .browsers: BrowsersSettingsView(state: state)
            case .urlPlugins: URLTransformsSettingsView(state: state)
            case .miniPreview: MiniPreviewSettingsView(state: state)
            case .rules: RulesSettingsView(state: state)
            }
        }
    }
}

/// Menu for choosing what to do with a link: "Show the picker", any browser / profile,
/// any added custom app, or any other installed application via an open panel.
struct ActionPicker: View {
    let title: String
    @Binding var selection: LinkAction
    let catalog: BrowserCatalog
    let customApps: [String]

    var body: some View {
        LabeledContent(title) {
            Menu {
                Button {
                    selection = .showPicker
                } label: {
                    Text("Show the picker")
                }

                Button {
                    selection = .miniPreview
                } label: {
                    Label("Mini-preview", systemImage: "eye")
                }

                ForEach(catalog.browsers) { browser in
                    Divider()
                    Button {
                        selection = .open(target: Target(bundleID: browser.bundleID))
                    } label: {
                        Label {
                            Text(browser.supportsProfiles && !browser.profiles.isEmpty
                                 ? "\(browser.name) (last used profile)" : browser.name)
                        } icon: {
                            Image(nsImage: catalog.icon(for: browser.bundleID))
                        }
                    }
                    ForEach(browser.profiles) { profile in
                        Button {
                            selection = .open(target: Target(bundleID: browser.bundleID, profile: profile.directory))
                        } label: {
                            Label {
                                Text("\(browser.name) — \(profile.name)")
                            } icon: {
                                Image(nsImage: catalog.icon(for: browser.bundleID))
                            }
                        }
                    }
                }

                let appOptions = catalog.customAppOptions(bundleIDs: customApps)
                if !appOptions.isEmpty {
                    Divider()
                    ForEach(appOptions) { option in
                        Button {
                            selection = .open(target: option.target)
                        } label: {
                            Label {
                                Text(option.title)
                            } icon: {
                                Image(nsImage: catalog.icon(for: option.target.bundleID))
                            }
                        }
                    }
                }

                Divider()
                Button("Choose Application…") {
                    chooseApplication()
                }
            } label: {
                currentLabel
            }
            .fixedSize()
        }
    }

    @ViewBuilder
    private var currentLabel: some View {
        switch selection {
        case .showPicker:
            Text("Show the picker")
        case .miniPreview:
            Label("Mini-preview", systemImage: "eye")
        case .open(let target):
            let missing = !catalog.isInstalled(target.bundleID)
            let name = catalog.displayName(for: target)
            Label {
                Text(missing ? "\(name) (not installed)" : name)
            } icon: {
                Image(nsImage: catalog.icon(for: target.bundleID))
            }
        }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier
        else { return }
        selection = .open(target: Target(bundleID: bundleID))
    }
}

extension AppState {
    /// Short description of an action, e.g. "Brave Browser — work", "Zoom", or "Mini-preview".
    func describe(_ action: LinkAction) -> String {
        switch action {
        case .showPicker: "Show the picker"
        case .miniPreview: "Mini-preview"
        case .open(let target): catalog.displayName(for: target)
        }
    }
}
