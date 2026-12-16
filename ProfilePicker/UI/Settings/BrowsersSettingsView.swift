import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct BrowsersSettingsView: View {
    @Bindable var state: AppState
    @State private var installError: String?
    @State private var addAppError: String?

    private var hasProfileBrowsers: Bool {
        state.catalog.browsers.contains(where: \.supportsProfiles)
    }

    private var customAppOptions: [TargetOption] {
        state.catalog.customAppOptions(bundleIDs: state.config.customApps)
    }

    var body: some View {
        Form {
            if hasProfileBrowsers {
                Section {
                    if AppSandbox.isEnabled {
                        helperRow
                    } else {
                        Label("Profiles are available directly in this build", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                } header: {
                    Text("Browser profiles")
                } footer: {
                    Group {
                        if AppSandbox.isEnabled {
                            Text("macOS doesn’t let App Store apps open a browser in a particular profile. A tiny helper script, "
                                 + "which you install into Profile Picker’s own scripts folder, does this for Profile Picker. "
                                 + "It can only read the browser’s list of profiles and open links.")
                        } else {
                            Text("This is a developer build, which runs outside the App Store sandbox. It reads browser profiles "
                                 + "and opens them directly, so no helper script is needed. The App Store build uses the helper.")
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }

            ForEach(state.catalog.browsers) { browser in
                Section {
                    if browser.profiles.isEmpty {
                        visibilityToggle(TargetOption(target: Target(bundleID: browser.bundleID), title: "Show in picker"))
                    } else {
                        ForEach(browser.profiles) { profile in
                            visibilityToggle(TargetOption(
                                target: Target(bundleID: browser.bundleID, profile: profile.directory),
                                title: profile.name,
                                subtitle: profile.email,
                                colorARGB: profile.colorARGB
                            ))
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        Image(nsImage: state.catalog.icon(for: browser.bundleID))
                            .resizable()
                            .frame(width: 18, height: 18)
                        Text(browser.name)
                    }
                }
            }

            if state.catalog.browsers.isEmpty && !state.catalog.isRefreshing {
                Text("No browsers found.")
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(customAppOptions) { option in
                    customAppRow(option)
                }
                Button {
                    addApplication()
                } label: {
                    Label("Add Application…", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Other applications")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add other apps (such as Zoom, Figma or Spotify) to show them in the picker and target them in rules. "
                         + "You can also choose any app directly when editing a rule.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if let addAppError {
                        Text(addAppError)
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Browsers & Apps")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await state.refreshBrowsers() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Look for browsers and profiles again")
                .disabled(state.catalog.isRefreshing)
            }
        }
        .alert("Couldn’t install the helper", isPresented: Binding(
            get: { installError != nil },
            set: { if !$0 { installError = nil } }
        )) {
            Button("OK") { installError = nil }
        } message: {
            Text(installError ?? "")
        }
    }

    private func customAppRow(_ option: TargetOption) -> some View {
        let installed = state.catalog.isInstalled(option.target.bundleID)
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { !state.config.hiddenTargets.contains(option.target) },
                set: { visible in
                    if visible {
                        state.config.hiddenTargets.remove(option.target)
                    } else {
                        state.config.hiddenTargets.insert(option.target)
                    }
                }
            )) {
                HStack(spacing: 10) {
                    Image(nsImage: state.catalog.icon(for: option.target.bundleID))
                        .resizable()
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(option.title)
                        if !installed {
                            Text("Not installed")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Button {
                state.removeCustomApp(option.target.bundleID)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Remove application")
        }
    }

    private func addApplication() {
        addAppError = nil
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
            addAppError = "Could not read the bundle identifier of “\(url.lastPathComponent)”."
            return
        }
        if bundleID == Bundle.main.bundleIdentifier {
            addAppError = "Profile Picker cannot be added as a target application."
            return
        }
        if state.catalog.browser(bundleID) != nil {
            addAppError = "\(state.catalog.appName(for: bundleID)) is already listed as a browser above."
            return
        }
        state.addCustomApp(bundleID)
    }

    @ViewBuilder
    private var helperRow: some View {
        HStack {
            switch state.helper.status {
            case .installed:
                Label("Helper installed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .outdated:
                Label("A newer helper is available", systemImage: "arrow.down.circle")
                    .foregroundStyle(.orange)
            case .notInstalled:
                Label("Helper not installed: profiles aren’t available", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            }
            Spacer()
            if state.helper.status != .installed {
                Button(state.helper.status == .outdated ? "Update Helper…" : "Install Helper…") {
                    installHelper()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func installHelper() {
        do {
            if try state.helper.install() {
                Task { await state.refreshBrowsers() }
            }
        } catch {
            installError = error.localizedDescription
        }
    }

    private func visibilityToggle(_ option: TargetOption) -> some View {
        Toggle(isOn: Binding(
            get: { !state.config.hiddenTargets.contains(option.target) },
            set: { visible in
                if visible {
                    state.config.hiddenTargets.remove(option.target)
                } else {
                    state.config.hiddenTargets.insert(option.target)
                }
            }
        )) {
            HStack(spacing: 10) {
                if option.target.profile != nil {
                    TargetAvatar(option: option, catalog: state.catalog, size: 24)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(option.title)
                    if let subtitle = option.subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
