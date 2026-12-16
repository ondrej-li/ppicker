import AppKit
import SwiftUI

struct URLTransformsSettingsView: View {
    @Bindable var state: AppState
    @State private var selection: URLTransform.ID?
    @State private var editing: URLTransform?
    @State private var isNewPlugin = false
    @State private var testURL = ""

    private var hasMissingBuiltIns: Bool {
        let existing = Set(state.config.urlTransforms.compactMap(\.builtInID))
        return URLTransform.defaults.contains { builtIn in
            guard let id = builtIn.builtInID else { return false }
            return !existing.contains(id)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 12) {
                Text("Checked plugins run globally from top to bottom in a sandboxed JavaScript environment (no network or file access) "
                     + "before rules are checked. Unchecked plugins can still be attached to individual rules. Drag to reorder.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                List(selection: $selection) {
                    ForEach($state.config.urlTransforms) { $transform in
                        URLTransformRow(transform: $transform)
                            .tag(transform.id)
                    }
                    .onMove { state.config.urlTransforms.move(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.bordered)
                .alternatingRowBackgrounds()
                .frame(minHeight: 100)
                .overlay {
                    if state.config.urlTransforms.isEmpty {
                        Text("No URL plugins. Click + to write a custom JavaScript plugin, or restore built-ins.")
                            .foregroundStyle(.secondary)
                    }
                }
                .contextMenu(forSelectionType: URLTransform.ID.self) { ids in
                    if let id = ids.first, let item = transform(id) {
                        Button("Edit…") { edit(item) }
                        Button("Duplicate") { duplicate(item) }
                        if let builtInID = item.builtInID, let original = URLTransform.builtIn(for: builtInID),
                           item.script != original.script || item.name != original.name || item.summary != original.summary {
                            Button("Reset to Default") { resetBuiltIn(item) }
                        }
                        Divider()
                        Button("Delete", role: .destructive) { delete(id) }
                    }
                } primaryAction: { ids in
                    if let id = ids.first, let item = transform(id) { edit(item) }
                }

                HStack(spacing: 6) {
                    Button { addPlugin() } label: { Image(systemName: "plus").frame(width: 16) }
                        .help("Add a JavaScript URL plugin")
                    Button {
                        if let selection { delete(selection) }
                    } label: { Image(systemName: "minus").frame(width: 16) }
                        .help("Delete the selected plugin")
                        .disabled(selection == nil)
                    if hasMissingBuiltIns {
                        Button("Restore Built-ins") { restoreBuiltIns() }
                    }
                    Spacer()
                    Button("Edit…") {
                        if let selection, let item = transform(selection) { edit(item) }
                    }
                    .disabled(selection == nil)
                }

                GroupBox("Test URL plugins") {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("Input").gridColumnAlignment(.trailing)
                            TextField(
                                "Input URL",
                                text: $testURL,
                                prompt: Text("https://example.com/page?utm_source=newsletter&fbclid=123&id=42")
                            )
                            .labelsHidden()
                        }
                        GridRow {
                            Text("Output")
                            testOutput
                        }
                    }
                    .padding(6)
                }
            }
            .padding(20)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .navigationTitle("URL Plugins")
        .sheet(item: $editing) { item in
            URLTransformEditorView(transform: item, isNew: isNewPlugin) { saved in
                if let index = state.config.urlTransforms.firstIndex(where: { $0.id == saved.id }) {
                    state.config.urlTransforms[index] = saved
                } else {
                    state.config.urlTransforms.append(saved)
                }
                selection = saved.id
            }
        }
    }

    @ViewBuilder
    private var testOutput: some View {
        let trimmed = testURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let url = URL(string: trimmed.contains("://") ? trimmed : "https://\(trimmed)") {
            let result = URLTransformEngine.apply(state.config.urlTransforms, to: url)
            VStack(alignment: .leading, spacing: 3) {
                if result.didChange {
                    Text(result.url.absoluteString)
                        .fontWeight(.medium)
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Text("Modified by \(result.appliedTransforms.joined(separator: " → "))")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Text("Unchanged")
                        .foregroundStyle(.secondary)
                }
                if let firstError = result.errors.first {
                    Text("\(firstError.pluginName): \(firstError.message)")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        } else {
            Text("Paste a link to preview how enabled plugins transform it.")
                .foregroundStyle(.secondary)
        }
    }

    private func transform(_ id: URLTransform.ID) -> URLTransform? {
        state.config.urlTransforms.first { $0.id == id }
    }

    private func addPlugin() {
        isNewPlugin = true
        editing = URLTransform(
            name: "",
            summary: "",
            isEnabled: true,
            script: URLTransform.starterTemplateScript
        )
    }

    private func edit(_ item: URLTransform) {
        isNewPlugin = false
        editing = item
    }

    private func duplicate(_ item: URLTransform) {
        let copy = URLTransform(
            builtInID: nil,
            name: "\(item.name) copy",
            summary: item.summary,
            isEnabled: item.isEnabled,
            script: item.script
        )
        if let index = state.config.urlTransforms.firstIndex(where: { $0.id == item.id }) {
            state.config.urlTransforms.insert(copy, at: index + 1)
        }
    }

    private func resetBuiltIn(_ item: URLTransform) {
        guard let builtInID = item.builtInID,
              let original = URLTransform.builtIn(for: builtInID),
              let index = state.config.urlTransforms.firstIndex(where: { $0.id == item.id })
        else { return }
        var restored = original
        restored.id = item.id
        restored.isEnabled = item.isEnabled
        state.config.urlTransforms[index] = restored
    }

    private func restoreBuiltIns() {
        state.config.dismissedBuiltInTransforms.removeAll()
        let existing = Set(state.config.urlTransforms.compactMap(\.builtInID))
        for builtIn in URLTransform.defaults {
            guard let id = builtIn.builtInID, !existing.contains(id) else { continue }
            state.config.urlTransforms.append(builtIn)
        }
    }

    private func delete(_ id: URLTransform.ID) {
        if let builtInID = transform(id)?.builtInID {
            state.config.dismissedBuiltInTransforms.insert(builtInID)
        }
        state.config.urlTransforms.removeAll { $0.id == id }
        if selection == id { selection = nil }
    }
}

private struct URLTransformRow: View {
    @Binding var transform: URLTransform

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Enabled", isOn: $transform.isEnabled)
                .labelsHidden()
                .toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(transform.name.isEmpty ? "Untitled plugin" : transform.name)
                        .fontWeight(.medium)
                    if transform.isBuiltIn {
                        Text("Built-in")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: .capsule)
                    }
                }
                Text(transform.summary.isEmpty ? "Custom JavaScript URL plugin" : transform.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .opacity(transform.isEnabled ? 1 : 0.5)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Plugin editor

struct URLTransformEditorView: View {
    @State var transform: URLTransform
    let isNew: Bool
    let onSave: (URLTransform) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var sampleURL = "https://example.com/article?utm_source=newsletter&fbclid=abc123&id=42"
    @State private var testResult: URLTransformEngine.TestResult?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("Name").gridColumnAlignment(.trailing)
                        TextField("Name", text: $transform.name, prompt: Text("e.g. Strip Tracking"))
                            .labelsHidden()
                    }
                    GridRow {
                        Text("Description")
                        TextField("Description", text: $transform.summary, prompt: Text("Optional short summary"))
                            .labelsHidden()
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("JavaScript (sandboxed)")
                            .font(.headline)
                        Spacer()
                        Menu("Insert Template") {
                            Button("Starter template") {
                                transform.script = URLTransform.starterTemplateScript
                            }
                            Button("Strip Tracking") {
                                transform.script = URLTransform.stripTrackingScript
                            }
                            Button("Upgrade HTTP to HTTPS") {
                                transform.script = URLTransform.httpToHTTPSScript
                            }
                            Button("Unwrap Redirects (Google, Outlook, Facebook, Slack)") {
                                transform.script = URLTransform.unwrapRedirectTemplateScript
                            }
                            Button("Rewrite host (Reddit → old.reddit.com)") {
                                transform.script = URLTransform.rewriteHostTemplateScript
                            }
                        }
                        .controlSize(.small)
                        .fixedSize()

                        if let builtInID = transform.builtInID,
                           let original = URLTransform.builtIn(for: builtInID),
                           transform.script != original.script {
                            Button("Reset to Default") {
                                transform.script = original.script
                            }
                            .controlSize(.small)
                        }
                    }

                    JavaScriptCodeEditor(text: $transform.script)
                        .frame(minHeight: 220)

                    Text("Define function transform(url, context) returning a URL string, or null/undefined to leave unchanged. "
                         + "Available: new URL(url), u.searchParams, context.sourceApp, console.log(…).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                GroupBox("Try it") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Test URL", text: $sampleURL, prompt: Text("https://example.com/?utm_source=test"))
                                .labelsHidden()
                                .onSubmit { runTest() }
                            Button("Run Test") { runTest() }
                                .controlSize(.small)
                        }
                        if let testResult {
                            if let error = testResult.error {
                                Label(error, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            } else if testResult.didChange {
                                Label(testResult.outputURL.absoluteString, systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                            } else {
                                Text("Unchanged")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !testResult.logs.isEmpty {
                                Text(testResult.logs.joined(separator: "\n"))
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4)
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .padding(20)

            Divider()

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Plugin" : "Save") {
                    var saved = transform
                    saved.name = saved.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    saved.summary = saved.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(saved)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!isValid)
            }
            .padding()
        }
        .frame(width: 640, height: 580)
        .onAppear { runTest() }
    }

    private var isValid: Bool {
        !transform.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !transform.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func runTest() {
        let trimmed = sampleURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed.contains("://") ? trimmed : "https://\(trimmed)")
        else {
            testResult = nil
            return
        }
        testResult = URLTransformEngine.test(script: transform.script, url: url)
    }
}

/// Plain-text monospaced editor with smart quotes, smart dashes, and autocorrect disabled
/// so JavaScript syntax is never corrupted while typing.
private struct JavaScriptCodeEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder

        let textView = NSTextView()
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.delegate = context.coordinator
        textView.string = text

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            textView.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: JavaScriptCodeEditor

        init(parent: JavaScriptCodeEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}
