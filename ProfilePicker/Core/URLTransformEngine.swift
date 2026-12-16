import Foundation
import JavaScriptCore

/// Executes sandboxed JavaScript URL transform plugins via JavaScriptCore.
///
/// Each plugin runs in a fresh `JSContext` with no network, filesystem, DOM, or native bridge
/// access beyond pure `URL` / `URLSearchParams` helpers and `console.log`.
nonisolated enum URLTransformEngine {
    struct PluginError: Equatable, Sendable {
        var pluginName: String
        var message: String
    }

    struct PipelineResult: Equatable, Sendable {
        var originalURL: URL
        var url: URL
        /// Names of plugins that modified the URL, in execution order.
        var appliedTransforms: [String]
        var errors: [PluginError]

        var didChange: Bool {
            url.absoluteString != originalURL.absoluteString
        }
    }

    struct TestResult: Equatable, Sendable {
        var inputURL: URL
        var outputURL: URL
        var logs: [String]
        var error: String?

        var didChange: Bool {
            error == nil && outputURL.absoluteString != inputURL.absoluteString
        }
    }

    private static let workerQueue = DispatchQueue(
        label: "cz.ondralinek.ppicker.url-transform",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private static let blockedSchemes: Set<String> = [
        "javascript",
        "data",
        "vbscript",
    ]

    /// Runs all enabled global plugins top to bottom, feeding each output URL into the next plugin.
    /// Any failing or timed-out plugin is skipped safely without breaking link routing.
    static func apply(
        _ transforms: [URLTransform],
        to url: URL,
        sourceBundleID: String? = nil,
        timeoutPerPlugin: TimeInterval = 0.5
    ) -> PipelineResult {
        let active = transforms.filter(\.isEnabled)
        return runPipeline(active, to: url, sourceBundleID: sourceBundleID, timeoutPerPlugin: timeoutPerPlugin)
    }

    /// Runs URL mutators attached to a matched rule, in order.
    /// Shared library plugins run for the matched rule even when disabled globally; inline plugins
    /// run when their `isEnabled` flag is true.
    static func applyRuleTransforms(
        _ ruleTransforms: [RuleTransform],
        library: [URLTransform],
        to url: URL,
        sourceBundleID: String? = nil,
        timeoutPerPlugin: TimeInterval = 0.5
    ) -> PipelineResult {
        let resolved: [URLTransform] = ruleTransforms.compactMap { item in
            guard let transform = item.resolve(in: library) else { return nil }
            if item.isInline, !transform.isEnabled { return nil }
            return transform
        }
        return runPipeline(resolved, to: url, sourceBundleID: sourceBundleID, timeoutPerPlugin: timeoutPerPlugin)
    }

    private static func runPipeline(
        _ transforms: [URLTransform],
        to url: URL,
        sourceBundleID: String?,
        timeoutPerPlugin: TimeInterval
    ) -> PipelineResult {
        var current = url
        var applied: [String] = []
        var errors: [PluginError] = []

        for transform in transforms {
            let trimmedScript = transform.script.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedScript.isEmpty else { continue }

            let result = test(
                script: transform.script,
                url: current,
                sourceBundleID: sourceBundleID,
                timeout: timeoutPerPlugin
            )
            if let error = result.error {
                let name = transform.name.isEmpty ? "Untitled plugin" : transform.name
                errors.append(PluginError(pluginName: name, message: error))
                continue
            }
            if result.didChange {
                current = result.outputURL
                applied.append(transform.name.isEmpty ? "Untitled plugin" : transform.name)
            }
        }

        return PipelineResult(
            originalURL: url,
            url: current,
            appliedTransforms: applied,
            errors: errors
        )
    }

    /// Runs a single plugin script against `url` in an isolated JavaScriptCore sandbox.
    static func test(
        script: String,
        url: URL,
        sourceBundleID: String? = nil,
        timeout: TimeInterval = 0.5
    ) -> TestResult {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TestResult(inputURL: url, outputURL: url, logs: [], error: "Script is empty.")
        }

        let box = LockedBox<TestResult?>(nil)
        let semaphore = DispatchSemaphore(value: 0)

        workerQueue.async {
            let outcome = executeSynchronously(script: script, url: url, sourceBundleID: sourceBundleID)
            box.set(outcome)
            semaphore.signal()
        }

        let waitResult = semaphore.wait(timeout: .now() + max(timeout, 0.05))
        if waitResult == .timedOut {
            let ms = Int((max(timeout, 0.05) * 1000).rounded())
            return TestResult(
                inputURL: url,
                outputURL: url,
                logs: [],
                error: "Plugin timed out after \(ms) ms."
            )
        }

        return box.get() ?? TestResult(
            inputURL: url,
            outputURL: url,
            logs: [],
            error: "Plugin failed to execute."
        )
    }

    // MARK: - Sandboxed execution

    private static func executeSynchronously(
        script: String,
        url: URL,
        sourceBundleID: String?
    ) -> TestResult {
        guard let vm = JSVirtualMachine(), let context = JSContext(virtualMachine: vm) else {
            return TestResult(inputURL: url, outputURL: url, logs: [], error: "Could not initialize JavaScript runtime.")
        }

        let exceptionBox = LockedBox<String?>(nil)
        let logsBox = LockedBox<[String]>([])

        context.exceptionHandler = { _, exception in
            let message = exception?.toString() ?? "Unknown JavaScript error"
            exceptionBox.set(message)
        }

        installSandboxHelpers(into: context, logsBox: logsBox)
        if let bootstrapError = exceptionBox.get() {
            return TestResult(inputURL: url, outputURL: url, logs: logsBox.get(), error: "Sandbox setup failed: \(bootstrapError)")
        }

        _ = context.evaluateScript(script)
        if let syntaxError = exceptionBox.get() {
            return TestResult(inputURL: url, outputURL: url, logs: logsBox.get(), error: syntaxError)
        }

        guard context.evaluateScript("typeof transform === 'function'")?.toBool() == true,
              let transformFn = context.objectForKeyedSubscript("transform")
        else {
            return TestResult(
                inputURL: url,
                outputURL: url,
                logs: logsBox.get(),
                error: "Script must define function transform(url, context)."
            )
        }

        let info: [String: Any] = [
            "sourceApp": sourceBundleID ?? NSNull(),
            "scheme": url.scheme ?? "",
            "host": url.host(percentEncoded: false) ?? "",
            "path": url.path(percentEncoded: false),
        ]

        let returnValue = transformFn.call(withArguments: [url.absoluteString, info])
        if let runtimeError = exceptionBox.get() {
            return TestResult(inputURL: url, outputURL: url, logs: logsBox.get(), error: runtimeError)
        }

        let logs = logsBox.get()
        guard let returnValue, !returnValue.isUndefined, !returnValue.isNull else {
            return TestResult(inputURL: url, outputURL: url, logs: logs, error: nil)
        }

        guard returnValue.isString, let rawOutput = returnValue.toString() else {
            return TestResult(
                inputURL: url,
                outputURL: url,
                logs: logs,
                error: "transform() must return a URL string, null, or undefined."
            )
        }

        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == url.absoluteString {
            return TestResult(inputURL: url, outputURL: url, logs: logs, error: nil)
        }

        guard let parsed = URL(string: trimmed),
              let outputScheme = parsed.scheme?.lowercased(),
              !outputScheme.isEmpty
        else {
            return TestResult(
                inputURL: url,
                outputURL: url,
                logs: logs,
                error: "transform() returned an invalid URL."
            )
        }

        let inputScheme = url.scheme?.lowercased()
        if blockedSchemes.contains(outputScheme) || (outputScheme == "file" && inputScheme != "file") {
            return TestResult(
                inputURL: url,
                outputURL: url,
                logs: logs,
                error: "Disallowed URL scheme “\(outputScheme):”."
            )
        }

        return TestResult(inputURL: url, outputURL: parsed, logs: logs, error: nil)
    }

    private static func installSandboxHelpers(into context: JSContext, logsBox: LockedBox<[String]>) {
        let logBlock: @convention(block) (String) -> Void = { line in
            logsBox.modify { logs in
                if logs.count < 50 {
                    logs.append(line)
                }
            }
        }
        context.setObject(logBlock, forKeyedSubscript: "__log" as NSString)

        let parseBlock: @convention(block) (String) -> Any? = { input in
            guard let components = URLComponents(string: input),
                  let scheme = components.scheme, !scheme.isEmpty
            else { return nil }
            let params: [[String]] = (components.queryItems ?? []).map {
                [$0.name, $0.value ?? ""]
            }
            return [
                "scheme": scheme.lowercased(),
                "host": components.host ?? "",
                "port": components.port.map(String.init) ?? "",
                "path": components.percentEncodedPath,
                "params": params,
                "fragment": components.percentEncodedFragment ?? "",
                "hasFragment": components.percentEncodedFragment != nil,
            ] as [String: Any]
        }
        context.setObject(parseBlock, forKeyedSubscript: "__parseURL" as NSString)

        let buildBlock: @convention(block) ([String: Any]) -> String? = { parts in
            guard let scheme = parts["scheme"] as? String, !scheme.isEmpty else { return nil }
            var components = URLComponents()
            components.scheme = scheme
            if let host = parts["host"] as? String, !host.isEmpty {
                components.host = host
            }
            if let portString = parts["port"] as? String, !portString.isEmpty {
                guard let port = Int(portString), (0...65535).contains(port) else { return nil }
                components.port = port
            }
            if let path = parts["path"] as? String {
                if Self.isValidPercentEncoded(path, allowed: .urlPathAllowed) {
                    components.percentEncodedPath = path
                } else {
                    components.path = path
                }
            }
            if let rawParams = parts["params"] as? [[Any]], !rawParams.isEmpty {
                components.queryItems = rawParams.compactMap { pair in
                    guard pair.count >= 2 else { return nil }
                    let key = String(describing: pair[0])
                    let val = String(describing: pair[1])
                    return URLQueryItem(name: key, value: val)
                }
            } else {
                components.queryItems = nil
            }
            let hasFragment = (parts["hasFragment"] as? Bool) ?? false
            if hasFragment, let fragment = parts["fragment"] as? String, !fragment.isEmpty {
                if Self.isValidPercentEncoded(fragment, allowed: .urlFragmentAllowed) {
                    components.percentEncodedFragment = fragment
                } else {
                    components.fragment = fragment
                }
            } else {
                components.percentEncodedFragment = nil
            }
            return components.url?.absoluteString
        }
        context.setObject(buildBlock, forKeyedSubscript: "__buildURL" as NSString)

        _ = context.evaluateScript(jsBootstrap)
    }

    private static func isValidPercentEncoded(_ string: String, allowed: CharacterSet) -> Bool {
        let scalars = Array(string.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let scalar = scalars[i]
            if scalar == "%" {
                guard i + 2 < scalars.count,
                      isHexDigit(scalars[i + 1]),
                      isHexDigit(scalars[i + 2])
                else { return false }
                i += 3
            } else {
                guard allowed.contains(scalar) else { return false }
                i += 1
            }
        }
        return true
    }

    private static func isHexDigit(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x30...0x39, 0x41...0x46, 0x61...0x66: true
        default: false
        }
    }

    private static let jsBootstrap = #"""
    (function () {
      const formatArg = (a) => {
        if (typeof a === "string") return a;
        if (a === undefined) return "undefined";
        try { return JSON.stringify(a); } catch (_) { return String(a); }
      };

      globalThis.console = Object.freeze({
        log: (...args) => __log(args.map(formatArg).join(" ")),
        warn: (...args) => __log(args.map(formatArg).join(" ")),
        error: (...args) => __log(args.map(formatArg).join(" ")),
      });

      class URLSearchParams {
        constructor(init) {
          this._entries = [];
          if (Array.isArray(init)) {
            for (const pair of init) {
              if (Array.isArray(pair) && pair.length >= 2) {
                this._entries.push([String(pair[0]), String(pair[1])]);
              }
            }
          } else if (typeof init === "string") {
            const clean = init.startsWith("?") ? init.slice(1) : init;
            if (clean.length > 0) {
              for (const part of clean.split("&")) {
                if (part.length === 0) continue;
                const idx = part.indexOf("=");
                const decode = (s) => {
                  try { return decodeURIComponent(s.replace(/\+/g, " ")); } catch (_) { return s; }
                };
                if (idx >= 0) {
                  this._entries.push([decode(part.slice(0, idx)), decode(part.slice(idx + 1))]);
                } else {
                  this._entries.push([decode(part), ""]);
                }
              }
            }
          } else if (init && typeof init === "object") {
            for (const key of Object.keys(init)) {
              this._entries.push([String(key), String(init[key])]);
            }
          }
        }

        get size() { return this._entries.length; }

        append(name, value) {
          this._entries.push([String(name), String(value)]);
        }

        delete(name) {
          const key = String(name);
          this._entries = this._entries.filter(([k]) => k !== key);
        }

        get(name) {
          const key = String(name);
          const found = this._entries.find(([k]) => k === key);
          return found ? found[1] : null;
        }

        getAll(name) {
          const key = String(name);
          return this._entries.filter(([k]) => k === key).map(([, v]) => v);
        }

        has(name) {
          const key = String(name);
          return this._entries.some(([k]) => k === key);
        }

        set(name, value) {
          const key = String(name);
          const val = String(value);
          let replaced = false;
          const next = [];
          for (const [k, v] of this._entries) {
            if (k === key) {
              if (!replaced) {
                next.push([key, val]);
                replaced = true;
              }
            } else {
              next.push([k, v]);
            }
          }
          if (!replaced) next.push([key, val]);
          this._entries = next;
        }

        keys() { return this._entries.map(([k]) => k)[Symbol.iterator](); }
        values() { return this._entries.map(([, v]) => v)[Symbol.iterator](); }
        entries() { return this._entries.map(([k, v]) => [k, v])[Symbol.iterator](); }
        [Symbol.iterator]() { return this.entries(); }

        forEach(cb, thisArg) {
          for (const [k, v] of this._entries) {
            cb.call(thisArg, v, k, this);
          }
        }

        toString() {
          return this._entries
            .map(([k, v]) => encodeURIComponent(k) + "=" + encodeURIComponent(v))
            .join("&");
        }
      }

      class URL {
        constructor(input) {
          const parsed = __parseURL(String(input));
          if (!parsed) {
            throw new TypeError("Invalid URL: " + input);
          }
          this._scheme = parsed.scheme || "";
          this._host = parsed.host || "";
          this._port = parsed.port || "";
          this._path = parsed.path || "";
          this.searchParams = new URLSearchParams(parsed.params || []);
          this._fragment = parsed.fragment || "";
          this._hasFragment = !!parsed.hasFragment;
        }

        get protocol() { return this._scheme ? this._scheme + ":" : ""; }
        set protocol(v) { this._scheme = String(v).replace(/:$/, "").toLowerCase(); }

        get hostname() { return this._host; }
        set hostname(v) { this._host = String(v); }

        get port() { return this._port; }
        set port(v) { this._port = String(v); }

        get host() { return this._port ? this._host + ":" + this._port : this._host; }
        set host(v) {
          const s = String(v);
          const idx = s.lastIndexOf(":");
          if (idx >= 0 && !s.endsWith("]")) {
            this._host = s.slice(0, idx);
            this._port = s.slice(idx + 1);
          } else {
            this._host = s;
            this._port = "";
          }
        }

        get pathname() { return this._path; }
        set pathname(v) { this._path = String(v); }

        get search() {
          const s = this.searchParams.toString();
          return s.length > 0 ? "?" + s : "";
        }
        set search(v) {
          this.searchParams = new URLSearchParams(String(v));
        }

        get hash() { return this._hasFragment && this._fragment.length > 0 ? "#" + this._fragment : ""; }
        set hash(v) {
          const s = String(v).replace(/^#/, "");
          this._fragment = s;
          this._hasFragment = s.length > 0;
        }

        get origin() { return this.protocol + "//" + this.host; }

        get href() { return this.toString(); }

        toString() {
          const built = __buildURL({
            scheme: this._scheme,
            host: this._host,
            port: this._port,
            path: this._path,
            params: this.searchParams._entries,
            fragment: this._fragment,
            hasFragment: this._hasFragment,
          });
          if (!built) throw new TypeError("Failed to build URL");
          return built;
        }
      }

      globalThis.URLSearchParams = URLSearchParams;
      globalThis.URL = URL;
    })();
    """#
}

private nonisolated final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func get() -> Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Value) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func modify(_ transform: (inout Value) -> Void) {
        lock.lock()
        transform(&value)
        lock.unlock()
    }
}
