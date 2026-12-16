import Foundation
import Testing
@testable import ProfilePicker

@Suite struct URLTransformEngineTests {
    @Test func stripTrackingRemovesCommonTrackersAndPreservesLegitimateParams() {
        let input = URL(string: "https://example.com/article?utm_source=newsletter&UTM_Medium=email&fbclid=abc&id=42&page=2#comments")!
        let result = URLTransformEngine.apply([.stripTracking], to: input)

        #expect(result.didChange)
        #expect(result.appliedTransforms == ["Strip Tracking"])
        #expect(result.errors.isEmpty)
        #expect(result.url.absoluteString == "https://example.com/article?id=42&page=2#comments")
    }

    @Test func stripTrackingDropsQueryCompletelyWhenOnlyTrackersPresent() {
        let input = URL(string: "https://example.com/post?utm_campaign=launch&gclid=12345&mc_eid=deadbeef")!
        let result = URLTransformEngine.apply([.stripTracking], to: input)

        #expect(result.didChange)
        #expect(result.url.absoluteString == "https://example.com/post")
    }

    @Test func stripTrackingAppliesHostSpecificRulesWithoutBreakingOtherSites() {
        let youtube = URL(string: "https://youtu.be/dQw4w9WgXcQ?si=tracker123&t=42")!
        #expect(URLTransformEngine.apply([.stripTracking], to: youtube).url.absoluteString == "https://youtu.be/dQw4w9WgXcQ?t=42")

        let twitter = URL(string: "https://x.com/user/status/123?s=20&t=sharetoken")!
        #expect(URLTransformEngine.apply([.stripTracking], to: twitter).url.absoluteString == "https://x.com/user/status/123")

        let generic = URL(string: "https://example.com/search?s=swift&t=1")!
        let genericResult = URLTransformEngine.apply([.stripTracking], to: generic)
        #expect(!genericResult.didChange)
        #expect(genericResult.url == generic)

        let amazon = URL(string: "https://www.amazon.com/dp/B000000000?tag=aff-20&pd_rd_w=xyz&keywords=book")!
        #expect(URLTransformEngine.apply([.stripTracking], to: amazon).url.absoluteString == "https://www.amazon.com/dp/B000000000?keywords=book")
    }

    @Test func pipelineChainsMultiplePluginsInOrderAndSkipsDisabledOnes() {
        let unwrap = URLTransform(
            name: "Unwrap Google",
            isEnabled: true,
            script: URLTransform.unwrapRedirectTemplateScript
        )
        let disabledHostRewrite = URLTransform(
            name: "Disabled Rewrite",
            isEnabled: false,
            script: """
            function transform(url) {
              const u = new URL(url);
              u.hostname = "broken.example";
              return u.toString();
            }
            """
        )

        let input = URL(string: "https://www.google.com/url?q=https%3A%2F%2Fexample.com%2Fdocs%3Futm_source%3Dgoogle%26tab%3D1")!
        let result = URLTransformEngine.apply([unwrap, disabledHostRewrite, .stripTracking], to: input)

        #expect(result.didChange)
        #expect(result.appliedTransforms == ["Unwrap Google", "Strip Tracking"])
        #expect(result.errors.isEmpty)
        #expect(result.url.absoluteString == "https://example.com/docs?tab=1")
    }

    @Test func customPluginReceivesContextAndLogsOutput() {
        let script = """
        function transform(url, context) {
          console.log("source:", context.sourceApp);
          if (context.sourceApp === "com.tinyspeck.slackmacgap") {
            const u = new URL(url);
            u.pathname = "/hello world";
            u.hash = "from-slack";
            return u.toString();
          }
          return null;
        }
        """
        let input = URL(string: "https://example.com/original")!

        let fromSlack = URLTransformEngine.test(script: script, url: input, sourceBundleID: "com.tinyspeck.slackmacgap")
        #expect(fromSlack.error == nil)
        #expect(fromSlack.didChange)
        #expect(fromSlack.outputURL.absoluteString == "https://example.com/hello%20world#from-slack")
        #expect(fromSlack.logs == ["source: com.tinyspeck.slackmacgap"])

        let fromMail = URLTransformEngine.test(script: script, url: input, sourceBundleID: "com.apple.mail")
        #expect(fromMail.error == nil)
        #expect(!fromMail.didChange)
        #expect(fromMail.outputURL == input)
    }

    @Test func sandboxExposesNoNetworkOrProcessGlobals() {
        let script = """
        function transform(url) {
          if (typeof fetch !== "undefined" || typeof XMLHttpRequest !== "undefined" || typeof require !== "undefined") {
            throw new Error("Sandbox leaked!");
          }
          return url;
        }
        """
        let result = URLTransformEngine.test(script: script, url: URL(string: "https://example.com")!)
        #expect(result.error == nil)
        #expect(!result.didChange)
    }

    @Test func rejectsDisallowedSchemesAndInvalidOutputs() {
        let jsScheme = """
        function transform() { return "javascript:alert(1)"; }
        """
        let fileScheme = """
        function transform() { return "file:///etc/passwd"; }
        """
        let badReturn = """
        function transform() { return 12345; }
        """
        let missingFn = "const x = 1;"
        let url = URL(string: "https://example.com")!

        #expect(URLTransformEngine.test(script: jsScheme, url: url).error != nil)
        #expect(URLTransformEngine.test(script: fileScheme, url: url).error != nil)
        #expect(URLTransformEngine.test(script: badReturn, url: url).error != nil)
        #expect(URLTransformEngine.test(script: missingFn, url: url).error != nil)
    }

    @Test func failingPluginIsSkippedSafelyInPipeline() {
        let broken = URLTransform(name: "Broken", isEnabled: true, script: "function transform() { throw new Error('boom'); }")
        let input = URL(string: "https://example.com/page?utm_source=x&ok=1")!
        let result = URLTransformEngine.apply([broken, .stripTracking], to: input)

        #expect(result.errors.count == 1)
        #expect(result.errors.first?.pluginName == "Broken")
        #expect(result.url.absoluteString == "https://example.com/page?ok=1")
        #expect(result.appliedTransforms == ["Strip Tracking"])
    }

    @Test func runawayScriptTimesOutCleanly() {
        let loop = "function transform(url) { while (true) {} }"
        let input = URL(string: "https://example.com")!
        let result = URLTransformEngine.test(script: loop, url: input, timeout: 0.1)

        #expect(result.error != nil)
        #expect(result.outputURL == input)
    }

    @Test func httpToHTTPSUpgradesPublicURLsAndSkipsLocalAddresses() {
        var upgrade = URLTransform.httpToHTTPS
        upgrade.isEnabled = true

        let publicURL = URL(string: "http://example.com/docs?page=1#top")!
        let publicResult = URLTransformEngine.apply([upgrade], to: publicURL)
        #expect(publicResult.didChange)
        #expect(publicResult.url.absoluteString == "https://example.com/docs?page=1#top")

        let port80 = URL(string: "http://example.com:80/path")!
        #expect(URLTransformEngine.apply([upgrade], to: port80).url.absoluteString == "https://example.com/path")

        let localURLs = [
            "http://localhost:3000/app",
            "http://127.0.0.1:8080/health",
            "http://192.168.1.10/admin",
            "http://10.0.0.5/status",
            "http://172.16.4.2/metrics",
            "http://printer.local/config",
            "http://intranet/wiki",
            "https://example.com/already-secure",
        ]
        for raw in localURLs {
            let url = URL(string: raw)!
            let res = URLTransformEngine.apply([upgrade], to: url)
            #expect(!res.didChange, "Expected \(raw) to stay unchanged, got \(res.url.absoluteString)")
        }
    }

    @Test func unwrapRedirectsHandlesGoogleOutlookFacebookAndSlack() {
        var unwrap = URLTransform.unwrapRedirects
        unwrap.isEnabled = true

        let safelink = URL(string: "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fdocs.example.com%2Fspec&data=abc")!
        #expect(URLTransformEngine.apply([unwrap], to: safelink).url.absoluteString == "https://docs.example.com/spec")

        let fb = URL(string: "https://l.facebook.com/l.php?u=https%3A%2F%2Fexample.org%2Fnews&h=xyz")!
        #expect(URLTransformEngine.apply([unwrap], to: fb).url.absoluteString == "https://example.org/news")

        let slack = URL(string: "https://slack-redir.net/link?url=https%3A%2F%2Fgithub.com%2Forg%2Frepo")!
        #expect(URLTransformEngine.apply([unwrap], to: slack).url.absoluteString == "https://github.com/org/repo")

        let malicious = URL(string: "https://www.google.com/url?q=javascript%3Aalert(1)")!
        #expect(!URLTransformEngine.apply([unwrap], to: malicious).didChange)
    }

    @Test func perRuleTransformsRunDisabledLibraryPluginsAndInlineCustomJS() {
        let library = URLTransform.defaults // httpToHTTPS is disabled globally
        let httpPlugin = library.first { $0.builtInID == URLTransform.httpToHTTPSBuiltInID }!
        #expect(!httpPlugin.isEnabled)

        let inlineAddTheme = URLTransform(
            name: "Force Dark Theme",
            isEnabled: true,
            script: """
            function transform(url) {
              const u = new URL(url);
              u.searchParams.set("theme", "dark");
              return u.toString();
            }
            """
        )
        let ruleTransforms: [RuleTransform] = [
            .plugin(httpPlugin),
            .inline(inlineAddTheme),
        ]

        let input = URL(string: "http://docs.example.com/guide")!
        let globalResult = URLTransformEngine.apply(library, to: input)
        #expect(!globalResult.didChange)

        let ruleResult = URLTransformEngine.applyRuleTransforms(ruleTransforms, library: library, to: globalResult.url)
        #expect(ruleResult.didChange)
        #expect(ruleResult.errors.isEmpty)
        #expect(ruleResult.appliedTransforms == ["Upgrade HTTP to HTTPS", "Force Dark Theme"])
        #expect(ruleResult.url.absoluteString == "https://docs.example.com/guide?theme=dark")
    }
}
