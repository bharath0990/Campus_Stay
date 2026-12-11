# CampusStay — GitHub Android Release & In-App Update Guide

This document describes the permanent Android release identity, automated GitHub Releases APK build pipeline, SHA-256 verification model, and in-app update architecture for CampusStay (`https://github.com/bharath0990/Campus_Stay`, Flutter client under `flutter_app/`).

---

## 1. Existing Repository Findings

Before implementing the distribution and update system, inspection of the repository established:

- **Application ID & Package Identity:** Prior to Phase 2, `flutter_app/android/app/build.gradle.kts` used the template identifier `com.example.campus_stay`, `AndroidManifest.xml` displayed `"campus_stay"`, and no release keystore or `key.properties` existed in `flutter_app/android/`.
- **SDK Configuration:** `flutter_app/android/app/build.gradle.kts` uses Flutter defaults (`minSdk = flutter.minSdkVersion`, `targetSdk = flutter.targetSdkVersion`), which resolve in the installed Flutter Gradle plugin (`FlutterExtension.kt`) to `minSdkVersion = 24` (Android 7.0 Nougat) and `compileSdkVersion = 36` / `targetSdkVersion = 36`.
- **Versioning Baseline:** `flutter_app/pubspec.yaml` specifies `version: 1.0.0+1` (`versionName = 1.0.0`, `versionCode = 1`).
- **Pre-existing Compile & Test Issues Resolved:**
  - `flutter_app/lib/services/services.dart` had an invalid Supabase `.order(...)` signature and a parameter mismatch between `triggerRazorpayPayment` and `verifyPaymentSignature` (resolved fail-closed in Phase 3 without altering server-side verification security).
  - `flutter_app/lib/views/owner_dashboard_screen.dart` referenced `widget.currentUser.uid` instead of `widget.userId` (resolved in Phase 3).
  - `flutter_app/integration_test/app_test.dart` had two outdated mock method overrides (`MockSupabaseService.uploadRoomImage` and `MockPaymentService.triggerRazorpayPayment`) missing named parameters (resolved in Step 1).
- **Existing CI Workflows:** `.github/workflows/e2e.yml` validates the web static path-traversal suite, Phase 1–4.2 Node verification suites, Flutter tests, and debug builds. The release workflow was created separately in `.github/workflows/android-release.yml` so ordinary commits never publish APK releases.

---

## 2. Files Created or Changed

### Phase 2–4 (Android Identity, Release Signing, Build Fixes & Release Workflow)
- `flutter_app/android/app/build.gradle.kts` — Permanent `namespace = "com.campusstay.app"` and `applicationId = "com.campusstay.app"`; release signing loaded strictly from `android/key.properties` or environment variables (`KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`) with fail-closed `GradleException` for release tasks; debug signing restricted to debug builds.
- `flutter_app/android/app/src/main/kotlin/com/campusstay/app/MainActivity.kt` — Relocated from `com/example/campus_stay/MainActivity.kt` to `package com.campusstay.app`.
- `flutter_app/android/app/src/main/AndroidManifest.xml` — Updated `android:label="CampusStay"`.
- `.gitignore` and `flutter_app/.gitignore` — Excluded `**/key.properties`, `*.jks`, `*.keystore`, `*.p12`, and `*.pem`.
- `flutter_app/lib/services/services.dart` and `flutter_app/lib/views/owner_dashboard_screen.dart` — Minimal Dart compile fixes.
- `.github/workflows/android-release.yml` — Automated signed APK + `SHA256SUMS.txt` + `release-metadata.json` GitHub Release workflow triggered on `v*` tags or `workflow_dispatch`, with a transparent error-blocking static analysis gate (`$GITHUB_STEP_SUMMARY`).
- `docs/reports/FLUTTER_COMPILE_ERROR_REMEDIATION_PLAN.md` — Inspection and safety report for the Dart compile fixes.

### Step 1 & Phases 5–7 (Update Checker, Profile UI & Documentation)
- `flutter_app/integration_test/app_test.dart` — Aligned `MockSupabaseService.uploadRoomImage` and `MockPaymentService.triggerRazorpayPayment` signatures with production services, and added the `file_selector_windows.FileSelectorApi.showOpenDialog` Pigeon mock handler for headless desktop testing.
- `flutter_app/android/app/src/main/kotlin/com/campusstay/app/MainActivity.kt` — Added `MethodChannel("com.campusstay.app/app_info")` (`getAppVersionInfo`) reading installed `packageName`, `versionName`, and `longVersionCode` from Android `PackageManager`.
- `flutter_app/lib/services/app_update_service.dart` — Added `AppUpdateService`, `AppVersionInfo`, `ReleaseMetadata`, `GitHubReleaseInfo`, `UpdateCheckResult`, official repository HTTPS URL validation, `release-metadata.json` validation (`applicationId`, `versionName`, authoritative `versionCode`), semantic/build-number comparison, SHA-256 `SHA256SUMS.txt` parsing and local byte-verification helper, and safe external browser release-page launch.
- `flutter_app/lib/main.dart` — Registered `AppUpdateService` in `MultiProvider`.
- `flutter_app/lib/views/app_updates_section.dart` — Added reusable `AppUpdatesSection` card widget, `showUpdateAvailableDialog`, and once-per-session `runOptionalStartupUpdateCheck`, explicitly informing users that browser downloads require manual SHA-256 verification against `SHA256SUMS.txt`.
- `flutter_app/lib/views/student_home_screen.dart` — Embedded `AppUpdatesSection` in `_buildProfileView` and invoked non-blocking `runOptionalStartupUpdateCheck`.
- `flutter_app/lib/views/owner_dashboard_screen.dart` — Embedded `AppUpdatesSection` in `_buildProfileTab` and invoked non-blocking `runOptionalStartupUpdateCheck`.
- `flutter_app/test/app_update_service_test.dart` — Added unit and widget tests for update detection, `release-metadata.json` validation & rejection cases, drafts/prereleases, malformed responses, URL validation, SHA-256 checksum mismatches, rate limits/network errors, version comparisons, and UI states.
- `README.md` — Added public Android download, installation, update, minimum Android version, SHA-256 verification, and security guidance.
- `GITHUB_ANDROID_RELEASE_AND_UPDATE_GUIDE.md` — This guide.

---

## 3. Required GitHub Secrets

Configure the following Repository Secrets in GitHub (**Settings -> Secrets and variables -> Actions**) before triggering `.github/workflows/android-release.yml`:

| Secret Name | Purpose |
|---|---|
| `KEYSTORE_BASE64` | Base64-encoded PKCS12 (`.jks` / `.keystore`) signing file |
| `KEYSTORE_PASSWORD` | Password protecting the keystore |
| `KEY_ALIAS` | Alias name of the signing key inside the keystore |
| `KEY_PASSWORD` | Password protecting the key alias |

> Never commit `key.properties` or any `.jks` / `.keystore` / `.p12` / `.pem` file, and never echo secrets in workflow logs.

---

## 4. Keystore Generation and Backup Instructions

No release keystore has been generated or committed yet. When ready to establish the permanent signing identity for `com.campusstay.app`:

1. **Generate the keystore locally (PKCS12, RSA 2048-bit):**
   ```bash
   keytool -genkeypair -v \
     -keystore campusstay-release.jks \
     -alias campusstay \
     -keyalg RSA \
     -keysize 2048 \
     -validity 10000 \
     -storetype PKCS12
   ```
2. **Back up securely offline:** Store an encrypted backup of `campusstay-release.jks` along with `KEYSTORE_PASSWORD`, `KEY_ALIAS`, and `KEY_PASSWORD` in an encrypted password manager or secure offline vault. Losing this key permanently prevents upgrading existing `com.campusstay.app` installations in place.
3. **Encode for `KEYSTORE_BASE64`:**
   - **PowerShell:**
     ```powershell
     [Convert]::ToBase64String([IO.File]::ReadAllBytes("campusstay-release.jks")) | Set-Clipboard
     ```
   - **Linux / macOS:**
     ```bash
     base64 -w 0 campusstay-release.jks
     ```
4. **Add the four secrets** in GitHub Repository Settings and delete any temporary plain-text copies.

---

## 5. Release Creation Steps

Once signing secrets are configured in GitHub:

1. Update `version:` in `flutter_app/pubspec.yaml` (for example `1.0.0+1` -> `1.0.1+2`), ensuring **both** the semantic version and Android build number (`+N`) increase strictly.
2. Run pre-release local checks (`flutter analyze`, `flutter test`, and Node verification suites).
3. Commit and push to `main`.
4. Create and push an annotated matching version tag:
   ```bash
   git tag -a v1.0.1 -m "CampusStay v1.0.1"
   git push origin v1.0.1
   ```
5. GitHub Actions `.github/workflows/android-release.yml` automatically:
   - Verifies all four signing secrets are present and decodes the keystore into a temporary runner directory (`if: always()` shredded after build).
   - Validates semantic version parity with the `v*` tag and rejects non-monotonic Android build numbers compared against prior releases.
   - Runs `flutter analyze --no-fatal-warnings --no-fatal-infos`, records exact `Errors`, `Warnings`, and `Infos` counts to `$GITHUB_STEP_SUMMARY` with full diagnostic logs intact, and fails strictly if any analyzer error occurs.
   - Runs `flutter test`.
   - Builds the signed universal release APK (`CampusStay-v<version>.apk`), verifies `apksigner` v2 signing + exact release certificate SHA-256 fingerprint (`d74224b8603a8f0316055beeeda951f342981a0209cc605b407e6dbc0020524e`), generates `SHA256SUMS.txt`, and generates validated `release-metadata.json` (`applicationId`, `versionName`, `versionCode`, `tagName`, `apkFileName`, `checksumFileName`).
   - Publishes the GitHub Release (attaching the `.apk`, `SHA256SUMS.txt`, and `release-metadata.json`) via commit-SHA-pinned `softprops/action-gh-release` (`v2`).

> For dry-run testing without publishing a public release, run `.github/workflows/android-release.yml` via **workflow_dispatch** (note: `softprops/action-gh-release` still requires signing secrets; adjust `prerelease` or tag inputs according to the workflow configuration).

---

## 6. Versioning Rules

- `flutter_app/pubspec.yaml` follows `MAJOR.MINOR.PATCH+BUILD_NUMBER` (currently `1.0.0+1`).
- Every production release tag must match `vMAJOR.MINOR.PATCH` (e.g., `v1.0.0`).
- Android requires `versionCode` (`BUILD_NUMBER`) to be strictly greater than the previously installed release build number (`remoteBuild > installedBuild`); otherwise Android Package Installer rejects the upgrade.
- Do **not** bump `pubspec.yaml` versions on ordinary feature/fix commits; bump only when cutting a release.

---

## 7. APK Download, Checksum Transparency & Safe Android Installation

Users download releases from:
- Latest Release: `https://github.com/bharath0990/Campus_Stay/releases/latest`
- Release History: `https://github.com/bharath0990/Campus_Stay/releases`

**Browser Download & Manual Checksum Verification:**
- Tapping **Download Update** opens the verified official GitHub Release page in the device browser (`LaunchMode.externalApplication`).
- The app does **not** intercept or automatically hash browser-downloaded `.apk` files before handing off to Android's Package Installer (no automatic pre-install byte verification is claimed).
- Instead, the in-app card displays the published SHA-256 digest from `SHA256SUMS.txt` when present and instructs users to verify the downloaded APK manually against `SHA256SUMS.txt` before installing (`AppUpdateService.verifyApkBytesSha256(...)` is tested for byte verification logic).
- Opening the downloaded `.apk` triggers Android's normal **Package Installer**, which enforces:
  - Explicit user permission ("Install unknown apps" for the browser/file manager).
  - Application ID match (`com.campusstay.app`).
  - Release signing certificate continuity.
  - Monotonic `versionCode` upgrade protection.
  - Local app data preservation on valid upgrades.
- No `REQUEST_INSTALL_PACKAGES`, silent installation, or storage-write bypass permissions are requested.

---

## 8. In-App Update Architecture

- **Installed Version Lookup (`MainActivity.kt` & `AppUpdateService`):** Calls `MethodChannel("com.campusstay.app/app_info")` -> `getAppVersionInfo` using Android `PackageManager` (`packageName`, `versionName`, `longVersionCode`), falling back safely to `1.0.0+1` on test runners.
- **GitHub Releases API Client & `release-metadata.json` (`AppUpdateService`):**
  - Queries `https://api.github.com/repos/bharath0990/Campus_Stay/releases/latest` over HTTPS with a 10-second timeout.
  - Ignores `draft: true` and `prerelease: true` releases.
  - Validates that `html_url` and `.apk` / `SHA256SUMS.txt` / `release-metadata.json` asset URLs belong exclusively to `https://github.com/bharath0990/Campus_Stay/releases/...`.
  - When `release-metadata.json` is attached, downloads and validates `applicationId` (`com.campusstay.app`), `versionName` (matching tag), authoritative integer `versionCode > 0`, `tagName`, and `apkFileName`, rejecting malformed or inconsistent metadata with `UpdateCheckStatus.invalidMetadata` and preventing semantic bumps whose `versionCode` did not advance over the installed `buildNumber`.
  - Fetches `SHA256SUMS.txt` when attached to surface the published APK SHA-256 digest and exposes `AppUpdateService.verifyApkBytesSha256(...)` for local byte checking.
  - Handles HTTP `404` (no releases yet), HTTP `403`/`429` GitHub rate limits, offline `SocketException`, `TimeoutException`, malformed JSON, and missing `.apk` assets without throwing unhandled exceptions.
- **Profile UI & Startup Check (`AppUpdatesSection`):**
  - Integrated into both Student Profile (`student_home_screen.dart`) and Owner Profile (`owner_dashboard_screen.dart`).
  - Displays Installed Version, Latest Available Version, Published Date, Last Checked timestamp, status banner (loading, update available, up-to-date, or error), Release Notes, published SHA-256 digest + manual verification notice, **Check for Updates**, and **Download Update**.
  - Runs an optional non-blocking startup check once per session (`runOptionalStartupUpdateCheck`) that shows an update dialog only if a newer stable release exists.

---

## 9. Android Emulator & Physical-Device Integration Test Procedure

### Headless `file_selector_windows` Investigation
During local verification on Windows headless `flutter-tester`, `integration_test/app_test.dart` initially failed at `Tap Pick Room Image` with:
`PlatformException(channel-error, Unable to establish connection on channel: "dev.flutter.pigeon.file_selector_windows.FileSelectorApi.showOpenDialog".)`

**Root Cause:** Strictly a headless desktop test environment mock mismatch — `owner_dashboard_screen.dart` invokes `ImagePicker.pickImage(...)` normally, which delegates on Windows to `file_selector_windows` (`0.9.3+5`) using Pigeon channel `showOpenDialog` (`FileDialogResult` type tag `131`), while `app_test.dart` had only registered the older `showFileChooser` mock channel. Adding the `showOpenDialog` Pigeon mock handler resolved headless execution cleanly without altering production code.

### Real-Device / Emulator Verification Procedure
Before cutting a public release, execute verification directly against an Android emulator or physical Android device (USB debugging enabled):

1. **List connected Android targets:**
   ```bash
   flutter devices
   ```
2. **Run E2E UI workflow on Android device/emulator:**
   ```bash
   cd flutter_app
   flutter test integration_test/app_test.dart -d <device_id>
   ```
3. **Manual In-App Update & Upgrade Test (Signed Builds):**
   - Install a lower `versionCode` signed test APK (e.g., `1.0.0+1`) on the device/emulator:
     ```bash
     adb install -r path/to/CampusStay-v1.0.0.apk
     ```
   - Open CampusStay, sign in cleanly so local/session state exists, open **Profile -> App Updates -> Check for Updates** (against a test repository release or pre-release test fixture), verify version/notes/SHA-256 display, and tap **Download Update**.
   - Verify the browser opens the official release page, download the higher-`versionCode` signed APK, verify SHA-256 against `SHA256SUMS.txt`, open the `.apk` via Android Package Installer, grant **Install unknown apps** prompt, confirm upgrade succeeds, and verify local session/data persists after relaunch.

---

## 10. Testing Results (Observed After Final Code Edits)

| Suite / Check | Command | Result | Notes |
|---|---|---|---|
| Flutter Unit & Widget Tests | `flutter test` (inside `flutter_app/`) | **17 / 17 PASSED** | `test/app_update_service_test.dart` (15 tests incl. `release-metadata.json` suite) + `test/widget_test.dart` (2 tests) |
| Flutter Static Analysis (Strict) | `flutter analyze --no-pub` (inside `flutter_app/`) | **0 errors**, 4 warnings, 71 infos | Pre-existing warnings/infos only; 0 issues in all new/edited update service, UI, `main.dart`, and test files |
| Flutter Static Analysis (CI Gate) | `flutter analyze --no-fatal-warnings --no-fatal-infos --no-pub` | **PASSED (`Exit 0`)** | Prints all 75 pre-existing diagnostics transparently while failing strictly on errors |
| Flutter Debug APK Build | `flutter build apk --debug` (inside `flutter_app/`) | **PASSED** (`39.4s`) | Built `build\app\outputs\flutter-apk\app-debug.apk` including Kotlin `MainActivity.kt` MethodChannel |
| Release Workflow YAML Check | `js-yaml` parse of `.github/workflows/android-release.yml` | **PASSED** | Valid YAML, `12` steps |
| Website Path Traversal Suite | `node website/test/security_path_traversal.test.js` | **16 / 16 PASSED** | All traversal and encoding attacks blocked |
| Phase 1–4.2 Verification Suites | `node tests/test_phase1_verification.js`, `test_phase2_fintech_verification.js`, `test_phase3_full_application_verification.js`, `test_phase4_system_integration.js`, `test_phase4_2_safety_verification.js`, `run_local_security_verification.js` | **143 / 143 PASSED** | 25 + 25 + 25 + 18 + 25 + 25 across all 6 suites |
| Flutter Headless E2E Integration | `flutter test -d flutter-tester integration_test\app_test.dart` | **1 / 1 PASSED** | Ran cleanly through Student & Owner flows including `Tap Pick Room Image` after adding Windows Pigeon `showOpenDialog` mock |

---

## 11. Remaining Limitations

1. **Release Signing Keystore & GitHub Secrets Not Yet Created:** No `.jks` keystore or GitHub Actions signing secrets exist yet by instruction; therefore release APK signing (`flutter build apk --release`) and GitHub Release publication (`v*` tag push) have **not** been executed.
2. **No Published Live GitHub Release Yet:** Until the first signed release tag is pushed, live calls to `releases/latest` return HTTP `404` (`No published Android releases are available yet.`).
3. **Real Android Device / Emulator Install Upgrade Not Executed:** In-app update handoff to Android Package Installer, "Install unknown apps" permission flow, certificate match verification, image-picker camera/gallery native Android sheets, and local data retention across APK upgrades were **not** executed on a physical Android device or emulator.
4. **Browser Downloads Do Not Auto-Verify APK Checksum Bytes:** Because downloads use the device browser rather than an app-managed downloader + `REQUEST_INSTALL_PACKAGES`, SHA-256 verification before install is manual via `SHA256SUMS.txt`.
5. **Razorpay Mobile Payments Remain Unimplemented / Non-Operational:** Mobile checkout SDK integration (`triggerRazorpayPayment` in `services.dart`) remains fail-closed pending full Razorpay mobile SDK integration; web/Edge Function financial architecture is separate.
