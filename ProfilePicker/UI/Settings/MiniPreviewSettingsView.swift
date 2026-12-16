import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MiniPreviewSettingsView: View {
    @Bindable var state: AppState
    @State private var previewURL = "https://example.com"

    private struct SizePreset: Identifiable {
        let id: String
        let title: String
        let width: Double
        let height: Double
    }

    private static let sizePresets: [SizePreset] = [
        SizePreset(id: "compact", title: "Compact (480×680)", width: 480, height: 680),
        SizePreset(id: "medium", title: "Medium (760×560)", width: 760, height: 560),
        SizePreset(id: "large", title: "Large (900×640)", width: 900, height: 640),
        SizePreset(id: "wide", title: "Wide (1180×760)", width: 1180, height: 760),
    ]

    var body: some View {
        Form {
            Section {
                LabeledContent("Size preset") {
                    Menu("Choose preset…") {
                        ForEach(Self.sizePresets) { preset in
                            Button(preset.title) {
                                state.config.miniPreview.width = preset.width
                                state.config.miniPreview.height = preset.height
                            }
                        }
                    }
                    .fixedSize()
                }

                LabeledContent("Width") {
                    HStack(spacing: 6) {
                        TextField("Width", value: widthBinding, format: .number.grouping(.never))
                            .labelsHidden()
                            .frame(width: 72)
                            .multilineTextAlignment(.trailing)
                        Text("pt")
                            .foregroundStyle(.secondary)
                        Stepper("Width", value: widthBinding, in: MiniPreviewSettings.minWidth...MiniPreviewSettings.maxWidth, step: 20)
                            .labelsHidden()
                    }
                }

                LabeledContent("Height") {
                    HStack(spacing: 6) {
                        TextField("Height", value: heightBinding, format: .number.grouping(.never))
                            .labelsHidden()
                            .frame(width: 72)
                            .multilineTextAlignment(.trailing)
                        Text("pt")
                            .foregroundStyle(.secondary)
                        Stepper("Height", value: heightBinding, in: MiniPreviewSettings.minHeight...MiniPreviewSettings.maxHeight, step: 20)
                            .labelsHidden()
                    }
                }

                Picker("Open position", selection: $state.config.miniPreview.position) {
                    Text("Near cursor").tag(MiniPreviewSettings.Position.nearMouse)
                    Text("Center of screen").tag(MiniPreviewSettings.Position.screenCenter)
                    Text("Remember last position").tag(MiniPreviewSettings.Position.lastPosition)
                }

                Toggle("Float above other windows", isOn: $state.config.miniPreview.floatOnTop)
                Toggle("Close when clicking outside", isOn: $state.config.miniPreview.closeOnFocusLoss)
            } header: {
                Text("Window")
            } footer: {
                Text("Select “Mini-preview” in General ▸ When no rule matches (or as any rule’s action) to peek at links in a lightweight window before opening a full browser.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Default full browser") {
                    preferredTargetMenu
                        .fixedSize()
                }
                Toggle("Close after opening in full browser", isOn: $state.config.miniPreview.closeOnOpenInBrowser)
            } header: {
                Text("Hand-off to full browser")
            } footer: {
                Text("Used by the primary “Open in…” button (⌘O) in the mini-preview toolbar. You can always choose any other browser, profile or app from its dropdown.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Private session (don’t save cookies or history)", isOn: $state.config.miniPreview.ephemeralSession)
                Toggle("Enable JavaScript", isOn: $state.config.miniPreview.javaScriptEnabled)
            } header: {
                Text("Privacy & content")
            }

            Section("Try it") {
                HStack(spacing: 8) {
                    TextField("URL", text: $previewURL, prompt: Text("https://example.com"))
                        .labelsHidden()
                        .onSubmit { openSamplePreview() }
                    Button("Open Mini-preview") {
                        openSamplePreview()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Mini-preview")
    }

    private var widthBinding: Binding<Double> {
        Binding(
            get: { state.config.miniPreview.width },
            set: { state.config.miniPreview.width = MiniPreviewSettings.clampWidth($0) }
        )
    }

    private var heightBinding: Binding<Double> {
        Binding(
            get: { state.config.miniPreview.height },
            set: { state.config.miniPreview.height = MiniPreviewSettings.clampHeight($0) }
        )
    }

    private var preferredTargetMenu: some View {
        Menu {
            Button("System default browser") {
                state.config.miniPreview.preferredTarget = nil
            }

            ForEach(state.catalog.browsers) { browser in
                Divider()
                Button {
                    state.config.miniPreview.preferredTarget = Target(bundleID: browser.bundleID)
                } label: {
                    Label {
                        Text(browser.supportsProfiles && !browser.profiles.isEmpty
                             ? "\(browser.name) (last used profile)" : browser.name)
                    } icon: {
                        Image(nsImage: state.catalog.icon(for: browser.bundleID))
                    }
                }
                ForEach(browser.profiles) { profile in
                    Button {
                        state.config.miniPreview.preferredTarget = Target(bundleID: browser.bundleID, profile: profile.directory)
                    } label: {
                        Label {
                            Text("\(browser.name) — \(profile.name)")
                        } icon: {
                            Image(nsImage: state.catalog.icon(for: browser.bundleID))
                        }
                    }
                }
            }

            let appOptions = state.catalog.customAppOptions(bundleIDs: state.config.customApps)
            if !appOptions.isEmpty {
                Divider()
                ForEach(appOptions) { option in
                    Button {
                        state.config.miniPreview.preferredTarget = option.target
                    } label: {
                        Label {
                            Text(option.title)
                        } icon: {
                            Image(nsImage: state.catalog.icon(for: option.target.bundleID))
                        }
                    }
                }
            }

            Divider()
            Button("Choose Application…") {
                chooseApplication()
            }
        } label: {
            if let target = state.config.miniPreview.preferredTarget {
                let missing = !state.catalog.isInstalled(target.bundleID)
                let name = state.catalog.displayName(for: target)
                Label {
                    Text(missing ? "\(name) (not installed)" : name)
                } icon: {
                    Image(nsImage: state.catalog.icon(for: target.bundleID))
                }
            } else {
                Text("System default browser")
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
        state.config.miniPreview.preferredTarget = Target(bundleID: bundleID)
    }

    private func openSamplePreview() {
        let trimmed = previewURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed.contains("://") ? trimmed : "https://\(trimmed)")
        else { return }
        (NSApp.delegate as? AppDelegate)?.showMiniPreview(LinkRequest(url: url))
    }
}
