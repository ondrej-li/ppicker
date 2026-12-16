# App Store submission — Profile Picker

Everything needed to maintain the App Store Connect record and submit **version 1.2.0**.
Ready-to-paste plain-text copies of all text fields live in [AppStore/Submission/](AppStore/Submission/README.md).

| Field | Value |
|---|---|
| App name | **Profile Picker** |
| Bundle ID | **cz.ondralinek.ppicker** |
| SKU | **PROFILEPICKER1** |
| Version | **1.2.0** |
| Team ID | **B592D69P29** |
| Primary language | English (U.S.) |
| Category | Utilities (secondary: Productivity) |
| Price | Free, no in-app purchases |
| Support URL | **https://ppicker.ondralinek.cz/support.html** |
| Marketing URL | **https://ppicker.ondralinek.cz/** |
| Privacy Policy URL | **https://ppicker.ondralinek.cz/privacy.html** |
| App icon | `AppStore/AppIcon-1024.png` (also in the asset catalogue) |

## Listing copy (version 1.2.0)

Copy-paste directly from the files in `AppStore/Submission/`:

- **Subtitle (≤ 30 chars):** [`AppStore/Submission/subtitle.txt`](AppStore/Submission/subtitle.txt) — `Route, clean & preview links`
- **Promotional text (≤ 170 chars):** [`AppStore/Submission/promotional-text.txt`](AppStore/Submission/promotional-text.txt)
- **Keywords (≤ 100 chars):** [`AppStore/Submission/keywords.txt`](AppStore/Submission/keywords.txt)
- **Description (≤ 4000 chars):** [`AppStore/Submission/description.txt`](AppStore/Submission/description.txt)
- **What’s New (≤ 4000 chars):** [`AppStore/Submission/whats-new.txt`](AppStore/Submission/whats-new.txt)
- **App Review Notes (≤ 4000 chars):** [`AppStore/Submission/review-notes.txt`](AppStore/Submission/review-notes.txt)

## App Privacy

At **App Privacy** choose **Data Not Collected**.

- `ProfilePicker/PrivacyInfo.xcprivacy` declares no collected data and no required-reason APIs.
- No account, advertising, analytics or crash-reporting service is used.
- Optional **Location Services** (`com.apple.security.personal-information.location`) is initialized only if the user adds a Location rule or clicks *Use Current*, and coordinates remain strictly on-device.
- Optional **Mini-preview** (`com.apple.security.network.client`) loads only URLs the user opens in Mini-preview, using a non-persistent (private) `WKWebsiteDataStore` by default.

## Age rating

> **Important for 1.2.0:** Because 1.2.0 introduces the built-in `WKWebView` **Mini-preview** window (which can render arbitrary web URLs), answer **Yes** to **Unrestricted Web Access** in the App Store Connect Age Rating questionnaire (and **None** to all other content questions). Apple requires this for any app that embeds a general-purpose web view.

## Export compliance

`ITSAppUsesNonExemptEncryption` is set to `false` in `Info.plist`: the app uses no custom/non-exempt encryption (Mini-preview uses standard macOS WebKit/TLS). No additional export-compliance documents are needed.

## Screenshots

Mac screenshots must be 16:10 (1–10 images, PNG or JPEG, RGB, no alpha):

| Size | Typical use |
|---|---|
| 1280 × 800 | smallest accepted |
| 1440 × 900 | most common MacBook |
| 2560 × 1600 | Retina, recommended |
| 2880 × 1800 | Retina, largest |

Recommended screenshots for **1.2.0**:

1. **Floating Picker** — browser profiles + native apps (Zoom/Figma) + Mini-preview (`⌘P`) button.
2. **Mini-preview window** — lightweight floating preview browser showing a clean example page and the **Open in \<Browser/Profile\>** toolbar button & dropdown.
3. **Rules & Rule Editor** — schedule (weekdays 9–5 / weekends), location radius, URL regex, per-rule URL mutators, and "Test a link".
4. **URL Plugins** — built-in Strip Tracking, Upgrade HTTP to HTTPS, Unwrap Redirects + sandboxed JS editor & live "Try it" output.
5. **Browsers & Apps** — detected Chromium profiles + "Other applications" section.
6. **General & Portable Settings** — catch-all set to Mini-preview / Picker + JSON Export/Import.

Capture on a Mac with a clean desktop (`⇧⌘4` or `screencapture -i`) and crop to 16:10 (e.g. 2880 × 1800 or 2560 × 1600). Avoid real personal names, emails, or private URLs.

## TestFlight

**Beta App Description**

```
Profile Picker is a smart default browser, URL cleaner, and mini-preview browser for macOS. Route links by app, host, URL regex, schedule, or location; open links in browser profiles or native apps; strip tracking parameters or run custom sandboxed JavaScript plugins globally or per rule; and peek at links in a private Mini-preview window before opening a full browser.
```

**What to Test (1.2.0)**

```
1. Rules: create rules using Schedule (e.g. weekdays 9–5, weekends), Location (with radius), and URL (regex), and verify them in "Test a link" with custom time/coordinates.
2. Target apps: add a non-browser app (e.g. Zoom, Figma, Spotify) in Settings ▸ Browsers & Apps, or choose one directly in a rule's "Open with" menu.
3. URL Plugins: test Strip Tracking, Upgrade HTTP to HTTPS, and Unwrap Redirects globally in Settings ▸ URL Plugins, and attach a library plugin or inline custom JavaScript mutator to a specific rule.
4. Mini-preview: set General ▸ When no rule matches to "Mini-preview", customize window size/position/privacy in Settings ▸ Mini-preview, click a link, and hand off to a full browser or profile via ⌘O or the dropdown. Also try ⌘P from the floating picker.
5. Export & Import Settings (Settings ▸ General): export JSON, modify settings, re-import, and verify rules, per-rule plugins, URL plugins, custom apps, and Mini-preview settings are restored intact.
```

## Submission checklist (1.2.0)

- [x] App record created in App Store Connect (`cz.ondralinek.ppicker`).
- [x] TestFlight CI workflow configured ([`.github/workflows/testflight.yml`](.github/workflows/testflight.yml)) and 1.2.0 builds uploaded.
- [ ] Update Subtitle, Promotional Text, Description, Keywords, and What’s New from `AppStore/Submission/`.
- [ ] Update Age Rating questionnaire (**Unrestricted Web Access: Yes** for Mini-preview).
- [ ] Upload updated 1.2.0 screenshots (16:10, RGB PNG/JPEG, no alpha).
- [ ] Paste updated App Review Notes from [`AppStore/Submission/review-notes.txt`](AppStore/Submission/review-notes.txt).
- [ ] Select the latest 1.2.0 build on the 1.2.0 version page and click **Add for Review**.
