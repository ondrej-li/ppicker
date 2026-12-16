# CI & TestFlight Publishing

This repository uses GitHub Actions (`macos-26` runner) for CI and TestFlight publishing, following the same secret/variable schema as `ondrej-li/lora` and `ondrej-li/u-speak-2-ai`.

## Workflows

- **CI** (`.github/workflows/ci.yml`): runs on every push/PR. Generates `ProfilePicker.xcodeproj` via XcodeGen, runs unit tests, and builds Debug, Release, and AppStore configurations.
- **TestFlight** (`.github/workflows/testflight.yml`): runs on `testflight-v*` tag pushes or manual `workflow_dispatch`. Archives the `AppStore` macOS build, installs/creates the `MAC_APP_STORE` provisioning profile via `ci/appstore-profile.py`, exports the signed `.pkg`, and uploads it to TestFlight via `xcrun altool`.

## Required GitHub Secrets & Variables

Set these on `ondrej-li/ppicker` using the same Apple Developer credentials used by `ondrej-li/lora` / `ondrej-li/u-speak-2-ai`:

| Kind | Name | Description |
| --- | --- | --- |
| Secret | `APPLE_TEAM_ID` | Apple Developer Team ID (`B592D69P29`) |
| Secret | `APP_CONNECT_KEY_ID` | App Store Connect API Key ID |
| Secret | `APP_CONNECT_ISSUER_ID` | App Store Connect Issuer UUID |
| Secret | `APP_CONNECT_KEY_P8` | Base64-encoded `AuthKey_<id>.p8` |
| Secret | `BUILD_CERTIFICATE_P12` | Base64-encoded Apple Distribution `.p12` |
| Secret | `BUILD_CERTIFICATE_PASSWORD` | Password for `BUILD_CERTIFICATE_P12` |
| Variable | `APPLE_CERT_ID` | App Store Connect certificate ID matching `BUILD_CERTIFICATE_P12` (e.g. `BU7N5YVX29` or `77VN5D45BR`) |

### Additional requirement for macOS `.pkg` signing

Unlike iOS `.ipa` uploads, exporting a **Mac App Store `.pkg`** also requires a **3rd Party Mac Developer Installer** (*Mac Installer Distribution*) certificate in the signing keychain. You can provide it in either of two ways:

1. **Separate secret (recommended if reusing your iOS `.p12` as-is):**
   - Secret `MAC_INSTALLER_CERTIFICATE_P12`: Base64-encoded `.p12` of your **3rd Party Mac Developer Installer** certificate.
   - Secret `MAC_INSTALLER_CERTIFICATE_PASSWORD` *(optional)*: Password for that `.p12` (defaults to `BUILD_CERTIFICATE_PASSWORD` if omitted).
2. **Combined `.p12`:** Export both **Apple Distribution** and **3rd Party Mac Developer Installer** together into `BUILD_CERTIFICATE_P12`.

## Configuring via `gh` CLI

From a machine that holds the `.p8` and `.p12` files:

```sh
gh secret set APPLE_TEAM_ID -R ondrej-li/ppicker --body "B592D69P29"
gh secret set APP_CONNECT_KEY_ID -R ondrej-li/ppicker --body "<KEY_ID>"
gh secret set APP_CONNECT_ISSUER_ID -R ondrej-li/ppicker --body "<ISSUER_UUID>"
base64 -i AuthKey_<KEY_ID>.p8 | tr -d '\n' | gh secret set APP_CONNECT_KEY_P8 -R ondrej-li/ppicker
base64 -i apple-distribution.p12 | tr -d '\n' | gh secret set BUILD_CERTIFICATE_P12 -R ondrej-li/ppicker
gh secret set BUILD_CERTIFICATE_PASSWORD -R ondrej-li/ppicker --body "<P12_PASSWORD>"
base64 -i mac-installer.p12 | tr -d '\n' | gh secret set MAC_INSTALLER_CERTIFICATE_P12 -R ondrej-li/ppicker
gh secret set MAC_INSTALLER_CERTIFICATE_PASSWORD -R ondrej-li/ppicker --body "<INSTALLER_P12_PASSWORD>"
gh variable set APPLE_CERT_ID -R ondrej-li/ppicker --body "<CERT_ID>"
```
