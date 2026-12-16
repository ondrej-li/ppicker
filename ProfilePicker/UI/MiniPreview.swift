import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@Observable
final class MiniPreviewModel {
    var currentURL: URL?
    var source: SourceApp?
    var pageTitle: String = ""
    var isLoading: Bool = false
    var estimatedProgress: Double = 0
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var loadError: String?
    var copiedURL: Bool = false

    var host: String {
        guard let url = currentURL else { return "" }
        if url.isFileURL { return url.lastPathComponent }
        return (url.host(percentEncoded: false) ?? url.absoluteString)
            .replacingOccurrences(of: "www.", with: "", options: .anchored)
    }

    var displayTitle: String {
        let trimmed = pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? host : trimmed
    }

    var isSecure: Bool {
        currentURL?.scheme?.lowercased() == "https"
    }
}

/// Manages the built-in lightweight WKWebView preview window.
final class MiniPreviewController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    private let state: AppState
    private let showPicker: (LinkRequest) -> Void
    private let model = MiniPreviewModel()

    private var window: NSWindow?
    private var webView: WKWebView?
    private var observations: [NSKeyValueObservation] = []
    private var configuredEphemeral: Bool?
    private var configuredJavaScript: Bool?
    private var lastFrameOrigin: NSPoint?
    private var isPresentingPanel = false

    init(state: AppState, showPicker: @escaping (LinkRequest) -> Void) {
        self.state = state
        self.showPicker = showPicker
    }

    func show(_ request: LinkRequest) {
        if state.catalog.browsers.isEmpty {
            Task { await state.refreshBrowsers() }
        }

        let settings = state.config.miniPreview
        let needsRebuild = webView == nil
            || configuredEphemeral != settings.ephemeralSession
            || configuredJavaScript != settings.javaScriptEnabled

        if needsRebuild {
            rebuildWebView(settings: settings)
        }

        let wasVisible = window?.isVisible == true
        let window = ensureWindow(settings: settings, rebuildContent: needsRebuild)
        window.level = settings.floatOnTop ? .floating : .normal

        if !wasVisible {
            let size = NSSize(
                width: MiniPreviewSettings.clampWidth(settings.width),
                height: MiniPreviewSettings.clampHeight(settings.height)
            )
            window.setContentSize(size)
            position(window, mode: settings.position)
        }

        model.currentURL = request.url
        model.source = request.source
        model.pageTitle = ""
        model.loadError = nil
        model.copiedURL = false
        model.isLoading = true
        model.estimatedProgress = 0.05

        if let webView {
            if request.url.isFileURL {
                webView.loadFileURL(request.url, allowingReadAccessTo: request.url.deletingLastPathComponent())
            } else {
                webView.load(URLRequest(url: request.url))
            }
        }

        window.title = model.host.isEmpty ? "Mini-preview" : model.host
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        if let origin = window?.frame.origin {
            lastFrameOrigin = origin
        }
        resetWebViewMedia()
        window?.orderOut(nil)
    }

    // MARK: - Actions

    var defaultOpenTarget: Target? {
        if let preferred = state.config.miniPreview.preferredTarget,
           state.catalog.isInstalled(preferred.bundleID) {
            return preferred
        }
        if let systemID = state.systemBrowserID {
            return Target(bundleID: systemID)
        }
        return state.catalog.browsers.first.map { Target(bundleID: $0.bundleID) }
    }

    func openInDefaultBrowser() {
        if let target = defaultOpenTarget {
            openIn(target: target)
        } else {
            openInPicker()
        }
    }

    func openIn(target: Target) {
        guard let url = model.currentURL else { return }
        if state.config.miniPreview.closeOnOpenInBrowser {
            close()
        }
        Task {
            do {
                try await Launcher.open(url, in: target, helper: state.helper)
            } catch {
                logger.error("Mini-preview open failed: \(error.localizedDescription, privacy: .public)")
                showPicker(LinkRequest(url: url, source: model.source, forcePicker: true))
            }
        }
    }

    func openInPicker() {
        guard let url = model.currentURL else { return }
        let source = model.source
        close()
        showPicker(LinkRequest(url: url, source: source, forcePicker: true))
    }

    func chooseApplicationAndOpen() {
        guard model.currentURL != nil else { return }
        isPresentingPanel = true
        defer { isPresentingPanel = false }

        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier
        else { return }
        openIn(target: Target(bundleID: bundleID))
    }

    func copyCurrentURL() {
        guard let string = model.currentURL?.absoluteString else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        model.copiedURL = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            self?.model.copiedURL = false
        }
    }

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func reloadOrStop() {
        guard let webView else { return }
        if webView.isLoading {
            webView.stopLoading()
        } else if let url = model.currentURL, webView.url == nil || webView.url?.absoluteString == "about:blank" {
            webView.load(URLRequest(url: url))
        } else {
            webView.reload()
        }
    }

    // MARK: - Window & WebView setup

    private func rebuildWebView(settings: MiniPreviewSettings) {
        observations.removeAll()
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = settings.ephemeralSession ? .nonPersistent() : .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = settings.javaScriptEnabled

        let wv = WKWebView(frame: .zero, configuration: configuration)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsMagnification = true

        observations = [
            wv.observe(\.estimatedProgress, options: [.new]) { [weak self] _, change in
                let value = change.newValue ?? 0
                Task { @MainActor [weak self] in
                    self?.model.estimatedProgress = value
                }
            },
            wv.observe(\.isLoading, options: [.new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor [weak self] in
                    self?.model.isLoading = value
                }
            },
            wv.observe(\.canGoBack, options: [.new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor [weak self] in
                    self?.model.canGoBack = value
                }
            },
            wv.observe(\.canGoForward, options: [.new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor [weak self] in
                    self?.model.canGoForward = value
                }
            },
            wv.observe(\.title, options: [.new]) { [weak self] _, change in
                let value = change.newValue ?? nil
                Task { @MainActor [weak self] in
                    guard let self, let title = value else { return }
                    self.model.pageTitle = title
                    if !title.isEmpty {
                        self.window?.title = title
                    }
                }
            },
            wv.observe(\.url, options: [.new]) { [weak self] _, change in
                let value = change.newValue ?? nil
                Task { @MainActor [weak self] in
                    guard let self, let url = value, url.absoluteString != "about:blank" else { return }
                    self.model.currentURL = url
                }
            },
        ]

        webView = wv
        configuredEphemeral = settings.ephemeralSession
        configuredJavaScript = settings.javaScriptEnabled
    }

    private func ensureWindow(settings: MiniPreviewSettings, rebuildContent: Bool) -> NSWindow {
        if let existing = window {
            if rebuildContent, let webView {
                installRootView(in: existing, webView: webView)
            }
            return existing
        }

        let win = NSWindow(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: MiniPreviewSettings.clampWidth(settings.width),
                height: MiniPreviewSettings.clampHeight(settings.height)
            ),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Mini-preview"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.minSize = NSSize(width: MiniPreviewSettings.minWidth, height: MiniPreviewSettings.minHeight)
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        win.delegate = self

        if let webView {
            installRootView(in: win, webView: webView)
        }
        window = win
        return win
    }

    private func installRootView(in window: NSWindow, webView: WKWebView) {
        let rootView = MiniPreviewView(
            model: model,
            state: state,
            webView: webView,
            defaultTarget: { [weak self] in self?.defaultOpenTarget },
            goBack: { [weak self] in self?.goBack() },
            goForward: { [weak self] in self?.goForward() },
            reloadOrStop: { [weak self] in self?.reloadOrStop() },
            copyURL: { [weak self] in self?.copyCurrentURL() },
            openInDefault: { [weak self] in self?.openInDefaultBrowser() },
            openInTarget: { [weak self] target in self?.openIn(target: target) },
            openInPicker: { [weak self] in self?.openInPicker() },
            chooseApp: { [weak self] in self?.chooseApplicationAndOpen() }
        )
        let container = NSView()
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        window.contentView = container
    }

    private func position(_ window: NSWindow, mode: MiniPreviewSettings.Position) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = window.frame.size

        var origin: NSPoint
        switch mode {
        case .nearMouse:
            origin = NSPoint(x: mouse.x - size.width * 0.35, y: mouse.y - size.height * 0.5)
        case .screenCenter:
            origin = NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2
            )
        case .lastPosition:
            if let saved = lastFrameOrigin {
                origin = saved
            } else {
                origin = NSPoint(
                    x: visible.midX - size.width / 2,
                    y: visible.midY - size.height / 2
                )
            }
        }

        let maxX = max(visible.minX, visible.maxX - size.width)
        let maxY = max(visible.minY, visible.maxY - size.height)
        origin.x = min(max(origin.x, visible.minX), maxX)
        origin.y = min(max(origin.y, visible.minY), maxY)
        window.setFrameOrigin(origin)
    }

    private func resetWebViewMedia() {
        webView?.stopLoading()
        if let blank = URL(string: "about:blank") {
            webView?.load(URLRequest(url: blank))
        }
        model.isLoading = false
        model.estimatedProgress = 0
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        if let origin = window?.frame.origin {
            lastFrameOrigin = origin
        }
        resetWebViewMedia()
    }

    func windowDidMove(_ notification: Notification) {
        if let origin = window?.frame.origin {
            lastFrameOrigin = origin
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !isPresentingPanel, state.config.miniPreview.closeOnFocusLoss else { return }
        close()
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
            return .allow
        }
        let internalSchemes: Set<String> = ["http", "https", "about", "blob", "data", "file"]
        if internalSchemes.contains(scheme) {
            return .allow
        } else {
            NSWorkspace.shared.open(url)
            return .cancel
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        model.loadError = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadError(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadError(error)
    }

    private func handleLoadError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        // WebKit frame-load-interrupted error when handing off a custom scheme or download.
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return
        }
        model.loadError = error.localizedDescription
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

// MARK: - SwiftUI Chrome

private struct MiniPreviewView: View {
    @Bindable var model: MiniPreviewModel
    let state: AppState
    let webView: WKWebView
    let defaultTarget: () -> Target?
    let goBack: () -> Void
    let goForward: () -> Void
    let reloadOrStop: () -> Void
    let copyURL: () -> Void
    let openInDefault: () -> Void
    let openInTarget: (Target) -> Void
    let openInPicker: () -> Void
    let chooseApp: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            progressBar
            if let error = model.loadError {
                errorBanner(error)
            }
            MiniPreviewWebViewHost(webView: webView)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Button(action: goBack) {
                    Image(systemName: "chevron.left")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(!model.canGoBack)
                .keyboardShortcut("[", modifiers: .command)
                .help("Back (⌘[)")

                Button(action: goForward) {
                    Image(systemName: "chevron.right")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(!model.canGoForward)
                .keyboardShortcut("]", modifiers: .command)
                .help("Forward (⌘])")

                Button(action: reloadOrStop) {
                    Image(systemName: model.isLoading ? "xmark" : "arrow.clockwise")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("r", modifiers: .command)
                .help(model.isLoading ? "Stop loading" : "Reload (⌘R)")
            }

            addressPill

            Button(action: copyURL) {
                Image(systemName: model.copiedURL ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(model.copiedURL ? Color.green : Color.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .help("Copy current URL (⇧⌘C)")

            openInBrowserControl
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var addressPill: some View {
        HStack(spacing: 6) {
            Image(systemName: model.isSecure ? "lock.fill" : "globe")
                .font(.caption)
                .foregroundStyle(model.isSecure ? Color.secondary : Color.orange)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.displayTitle)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(model.currentURL?.absoluteString ?? "")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if state.config.miniPreview.ephemeralSession {
                Image(systemName: "eye.slash")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .help("Private session (cookies and history are not saved)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
        .frame(maxWidth: .infinity)
    }

    private var openInBrowserControl: some View {
        let primaryTarget = defaultTarget()
        let primaryName = primaryTarget.map { state.catalog.displayName(for: $0) } ?? "Browser"
        return HStack(spacing: 2) {
            Button(action: openInDefault) {
                HStack(spacing: 5) {
                    if let target = primaryTarget {
                        Image(nsImage: state.catalog.icon(for: target.bundleID))
                            .resizable()
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "arrow.up.forward.app")
                    }
                    Text("Open in \(primaryName)")
                        .lineLimit(1)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .keyboardShortcut("o", modifiers: .command)
            .help("Open current page in \(primaryName) (⌘O)")

            Menu {
                Button {
                    openInPicker()
                } label: {
                    Label("Choose in Picker…", systemImage: "macwindow.on.rectangle")
                }

                ForEach(state.catalog.browsers) { browser in
                    Divider()
                    Button {
                        openInTarget(Target(bundleID: browser.bundleID))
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
                            openInTarget(Target(bundleID: browser.bundleID, profile: profile.directory))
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
                            openInTarget(option.target)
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
                    chooseApp()
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .frame(width: 20, height: 22)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Open in another browser, profile, or app")
        }
    }

    @ViewBuilder
    private var progressBar: some View {
        if model.isLoading && model.estimatedProgress > 0 && model.estimatedProgress < 1 {
            ProgressView(value: model.estimatedProgress)
                .progressViewStyle(.linear)
                .controlSize(.mini)
                .frame(height: 2)
        } else {
            Divider()
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("Open in Browser") {
                openInDefault()
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.orange.opacity(0.12))
    }
}

private struct MiniPreviewWebViewHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        embed(webView, in: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if webView.superview !== container {
            embed(webView, in: container)
        }
    }

    private func embed(_ webView: WKWebView, in container: NSView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
    }
}
