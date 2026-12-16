# App Store submission assets

Copy-paste fields and screenshot guidance for **Profile Picker 1.2.0**.

## Copy-paste fields

| Field | File | Limit | Length |
|---|---|---|---|
| Subtitle | [subtitle.txt](subtitle.txt) | 30 | 28 |
| Promotional text | [promotional-text.txt](promotional-text.txt) | 170 | 162 |
| Description | [description.txt](description.txt) | 4000 | 3507 |
| Keywords | [keywords.txt](keywords.txt) | 100 | 100 |
| What’s New | [whats-new.txt](whats-new.txt) | 4000 | 1111 |
| App Review Notes | [review-notes.txt](review-notes.txt) | 4000 | 3037 |

All files are UTF-8 plain text. Copy the whole file contents into the matching App Store Connect field.

## Screenshots

App Store Connect accepts 1–10 macOS screenshots (16:10, RGB PNG/JPEG, no alpha — e.g. **2880 × 1800** or **2560 × 1600**).

The existing staged set in `screenshots/` was rendered for 1.0.0. For **1.2.0**, capture or update screenshots to showcase the expanded capabilities:

| # | Suggested shot | What to highlight |
|---|---|---|
| 1 | Picker panel (`01-picker.png`) | Keyboard-first picker with browser profiles, native apps (e.g. Zoom/Figma), and the Mini-preview eye button (`⌘P`) |
| 2 | Mini-preview window | Lightweight floating preview browser with the "Open in \<Browser/Profile\>" hand-off toolbar |
| 3 | Rules & Rule Editor (`02-rules.png`) | Schedule (weekdays 9–5 / weekends), Location radius, URL regex, and per-rule URL mutators + live tester |
| 4 | URL Plugins tab | Built-in Strip Tracking, Upgrade HTTP to HTTPS, Unwrap Redirects + sandboxed JS editor & live "Try it" |
| 5 | Browsers & Apps tab (`03-browsers.png`) | Chromium profiles + "Other applications" section (Zoom, Figma, Spotify) |
| 6 | General / Portable Settings (`05-settings-file.png`) | Catch-all set to Mini-preview or Picker + JSON export/import |

To regenerate the staged 1.0.0 base images on macOS (requires Pillow and macOS SF fonts):

```sh
python3 scripts/make-appstore-screenshots.py
```

## Store URLs

| Field | Value |
|---|---|
| Marketing URL | <https://ppicker.ondralinek.cz/> |
| Support URL | <https://ppicker.ondralinek.cz/support.html> |
| Privacy Policy URL | <https://ppicker.ondralinek.cz/privacy.html> |

## Other listing values

- **Name:** Profile Picker
- **Bundle ID:** `cz.ondralinek.ppicker`
- **Version:** 1.2.0
- **Primary language:** English (U.S.)
- **Category:** Utilities; secondary Productivity
- **Price:** Free, no in-app purchases
- **Age rating:** Update **Unrestricted Web Access** to **Yes** in App Store Connect (required because 1.2.0 adds the built-in `WKWebView` Mini-preview window).
- **App Privacy:** Data Not Collected (optional Location Services stays strictly on-device; Mini-preview loads only user-clicked URLs in a private session by default).

The full submission checklist and review guidance are in [APPSTORE.md](../../APPSTORE.md).
