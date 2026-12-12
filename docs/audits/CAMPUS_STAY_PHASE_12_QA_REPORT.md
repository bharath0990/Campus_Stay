# CampusStay — Phase 12: Authenticated QA & Production Readiness Audit Report

- **Project:** CampusStay (`com.campusstay.app`, current version `1.0.0+1`)
- **Repository:** https://github.com/bharath0990/Campus_Stay (Verified CI commit: `0d887dc`, Run `48861137535`)
- **Audit Scope:** Strictly read-only inspection and non-destructive local/offline automated testing across `flutter_app/`, `website/`, `admin_dashboard/`, `supabase/`, and release APKs.
- **Final Production Readiness Verdict:** **NOT READY FOR RELEASE**

---

## 1. Executive Summary

While the **Android release build pipeline, permanent PKCS12 signing (`d74224b8...`), GitHub Releases update parser, and server-side FinTech Edge Functions** are engineered cleanly and verified by automated CI (`0d887dc`) and 177 local checks (`17` Flutter unit/widget tests + `1` headless E2E workflow + `159` Node security/phase checks), CampusStay Android is **NOT READY FOR PUBLIC PRODUCTION RELEASE** due to three blocking gaps observed during Phase 12:

1. **Non-Operational & Broken Mobile Payment UI (`NEEDS FIX` / Critical):** No native Razorpay mobile SDK (`razorpay_flutter`) exists in `flutter_app/pubspec.yaml`. `RazorpayCheckoutSheet` collects simulated card/UPI inputs and submits forged `'sig_...'` timestamps to `verify-razorpay-payment` (which the Edge Function rejects), while `StudentHomeScreen` invokes `triggerRazorpayPayment` without gateway payment IDs/signatures—leaving orphaned checkout reservations before failing closed.
2. **Absence of Isolated QA/Staging Environment (`BLOCKED`):** `flutter_app/lib/main.dart`, `website/app.js`, and `admin_dashboard/src/App.jsx` fallback directly to the production Supabase project (`https://qynghqgbitcbczvfervg.supabase.co`). Because no isolated QA Supabase instance or approved non-production QA credentials exist, **all live authenticated mobile user flows** (login, Profile -> App Updates runtime check on Android, gallery upload, booking, chat, and exit flows) could not be safely executed without touching production.
3. **Unresolved Runtime & Security Hardening Gaps (`NEEDS FIX`):** Placeholder `YOUR_GOOGLE_MAPS_API_KEY` in `GoogleMapsService`, synthetic `pay_mock_...` fallback rows in `BankPaymentService.fetchPaymentHistory`, implicit `ALLOW_BACKUP` in `AndroidManifest.xml`, AAL1 login tolerance when admin MFA is unenrolled in `admin_dashboard/src/views/LoginView.jsx`, and `High` severity `xlsx` advisories in `website/`.

---

## 2. Project Architecture Reviewed

- **Mobile Client (`flutter_app/`, `22` Dart files under `lib/`):**
  - **Entry & DI:** `lib/main.dart` initializes `Supabase.initialize` and wraps `MultiProvider` (`AuthService`, `SupabaseService`, `ChatService`, `PaymentService`, `GoogleMapsService`, `AadhaarVerificationService`, `BankPaymentService`, `EmailService`, `AppUpdateService`).
  - **Views (`18` screens/widgets):** `splash_screen.dart`, `onboarding_screen.dart`, `login_selection_screen.dart`, `login_screen.dart`, `student_home_screen.dart`, `owner_dashboard_screen.dart`, `room_detail_screen.dart`, `roommate_match_screen.dart`, `chats_list_screen.dart`, `chat_room_screen.dart`, `lease_agreement_screen.dart`, `room_expenses_screen.dart`, `razorpay_checkout_sheet.dart`, `payment_success_screen.dart`, `ticket_system_screen.dart`, `camera_scan_overlay.dart`, `blocked_screen.dart`, and `app_updates_section.dart`.
  - **Native Android Shell:** `MainActivity.kt` exposes `MethodChannel("com.campusstay.app/app_info")` (`getAppVersionInfo`) querying `PackageManager` for `packageName`, `versionName`, and `longVersionCode`. `build.gradle.kts` loads signing from gitignored `key.properties` or CI env vars (`KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`) with fail-closed `GradleException` for release tasks.
- **Website (`website/`):** Static/JS portal (`serve.js`, `app.js`, `index.html`, `styles.css`).
- **Admin Dashboard (`admin_dashboard/`):** React/Vite SPA (`src/App.jsx`, `LoginView.jsx`, `DashboardOverview.jsx`, `RoomApprovals.jsx`, `UserManagement.jsx`, `ComplaintsList.jsx`, `PaymentManagementView.jsx`, `GoToMarketStrategy.jsx`).
- **Supabase Backend (`supabase/`):**
  - `5` canonical migrations (`20261103000000`–`20261103000004`).
  - `8` Edge Functions (`create-razorpay-order`, `verify-razorpay-payment`, `payment-webhook-receiver`, `process-refund`, `owner-bank-onboarding`, `match-roommates`, `suggest-optimal-price`, `send-email`).
- **Release CI (`github/workflows/android-release.yml` & `GITHUB_ANDROID_RELEASE_AND_UPDATE_GUIDE.md`):** Automated tag (`v*`) & non-releasing `workflow_dispatch` pipeline generating `CampusStay-v<ver>.apk`, `SHA256SUMS.txt`, and `release-metadata.json`.

---

## 3. QA Environment Status

| Component | Configuration Source | Target Observed | Isolation Verdict |
|---|---|---|---|
| Flutter Mobile App | `flutter_app/lib/main.dart:12–15` | Hardcoded `https://qynghqgbitcbczvfervg.supabase.co` + anon key; **no `.env` and no `--dart-define` / flavor switching** | **NOT ISOLATED (Production-only)** |
| Website Portal | `website/app.js:477` | Hardcoded `https://qynghqgbitcbczvfervg.supabase.co` | **NOT ISOLATED (Production-only)** |
| Admin Dashboard | `admin_dashboard/src/App.jsx:12–13` + `admin_dashboard/.env` | Reads `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY`, falling back to `qynghqgbitcbczvfervg.supabase.co` | **UNVERIFIED SECRETS / NO QA TENANT PROVIDED** |
| Local Supabase CLI | `supabase/config.toml` | Local dev config (`project_id = "campus_stay"`, ports `54321`/`54322`) | **NOT RUNNING / NO QA ACCOUNT SEEDED FOR ANDROID** |

**Required Setup to Unblock Live QA:**
1. Provision a dedicated non-production Supabase staging/QA project (or isolated local Docker Supabase stack exposed safely to the emulator) with schema migrations applied (`20261103000000`–`20261103000004`) and Edge Functions deployed.
2. Parameterize `flutter_app/lib/main.dart` via `--dart-define=SUPABASE_URL=...` and `--dart-define=SUPABASE_ANON_KEY=...` (defaulting safely) so QA builds never target production `qynghqgbitcbczvfervg`.
3. Provision dedicated non-production Student and Owner test accounts in the QA Supabase instance.

---

## 4. Authentication Testing Results (Stage 3)

| Test Case | Status | Evidence / Reason |
|---|---|---|
| 1. Student login (live backend) | **BLOCKED** | No isolated QA Supabase instance or approved non-production student credentials exist; `LoginScreen` UI navigation verified unauthenticated on emulator in Phase 4 (`screen_login.png`) |
| 2. Owner login (live backend) | **BLOCKED** | Same as #1 |
| 3. Invalid credentials rejection | **BLOCKED** | Untested live against Supabase Auth to avoid hitting production auth logs/rate limits; static error handling inspected (`login_screen.dart:219–234`) |
| 4. Empty form validation | **NOT TESTED** | Form validator callbacks exist (`login_screen.dart:129`), not exercised manually in live QA session |
| 5. Session persistence | **BLOCKED** | `SplashScreen` routes via `authService.currentUser` (`splash_screen.dart:29`), Android `dataDir` persistence confirmed in Phase 4, live token persistence blocked by #1 |
| 6. Logout | **BLOCKED** | Verified only under `MockAuthService` in headless `integration_test/app_test.dart`; untested live |
| 7. Session expiration | **BLOCKED** | Requires live/QA Supabase JWT expiry testing |
| 8. Unauthorized screen access | **BLOCKED** | Blocked by #1 (note `Admin` role login explicitly blocked in mobile `login_screen.dart:139–145`) |
| 9. Role-based access (`student`/`owner`/`admin`) | **BLOCKED** | Live RLS/role tests blocked by #1; backend RLS verified statically by Phase 1–4.2 Node suites |
| 10. Network failure during auth | **BLOCKED** | Static `catch` handling verified (`login_screen.dart:219–234`); live runtime blocked by #1 |

---

## 5. App Update Service Testing Results (Stage 4)

Automated test execution (`flutter test` -> `15` tests in `test/app_update_service_test.dart`) **PASSED** using mocked `http.Client`, injected `InstalledAppInfoLoader`, and injected `ExternalUrlOpener`:

| Stage 4 Scenario | Status | Verified Coverage & Remaining Gaps |
|---|---|---|
| GitHub latest release available | **PASS** | `test/app_update_service_test.dart` verifies tag, notes, `publishedAt`, `SHA256SUMS.txt` digest, `release-metadata.json`, and external launch |
| No release exists (404) | **PASS** | Tested HTTP `404` -> `UpdateCheckStatus.noReleaseFound` (`No published Android releases are available yet.`) |
| Draft release | **PASS** | Tested `draft: true` -> ignored (`UpdateCheckStatus.upToDate`, `hasUpdate == false`) |
| Prerelease | **PASS** | Tested `prerelease: true` -> ignored (`UpdateCheckStatus.upToDate`, `hasUpdate == false`) |
| Installed version is latest | **PASS** | Tested `1.0.0+1` vs `v1.0.0` (`+1`) -> `UpdateCheckStatus.upToDate` |
| Newer version available | **PASS** | Tested semver bump (`1.1.0+2` over `1.0.0+1`) and `release-metadata.json` `versionCode` bump (`1.0.0+3` over `1.0.0+1`) |
| Lower version published | **NEEDS FIX (Partial)** | Numerical comparisons (`1.2.0` vs `1.10.0`, `1.0.0+0` vs `1.0.0+1`) pass in `compareVersions` unit test, and semver-bump without `versionCode` increment is rejected (`invalidMetadata`), **but no HTTP `checkForUpdates` mock test specifically injects `v0.9.0`** |
| Incorrect `applicationId` | **PASS** | `release-metadata.json` with `com.attacker.other` rejected (`UpdateCheckStatus.invalidMetadata`) |
| Invalid version metadata | **PASS** | Tested malformed JSON, non-object JSON, mismatched `versionName`, `versionCode <= 0`, body mismatch, and `apkFileName` mismatch |
| Missing APK asset | **PASS** | Tested `includeApkAsset: false` -> `UpdateCheckStatus.invalidMetadata` (`hasUpdate == false`) |
| Missing checksum asset | **PASS (Behavioral Note)** | `includeChecksumsAsset: false` handled gracefully without throwing (`expectedSha256 == null`), **note:** allows update banner without `SHA256SUMS.txt` |
| GitHub API 404 | **PASS** | Verified cleanly |
| GitHub API 403 / 429 | **PASS** | Both `403` (`x-ratelimit-remaining: 0`) and `429` return `UpdateCheckStatus.rateLimited` cleanly |
| Network timeout | **PASS** | `TimeoutException` returns `UpdateCheckStatus.networkError` |
| Offline device | **PASS** | `SocketException` returns `UpdateCheckStatus.networkError` |
| Invalid checksum format | **PASS (Partial)** | `verifyApkBytesSha256(bytes, 'invalid-hash')` returns `false`, **and** wrong-hash byte mismatch returns `false`; `parseSha256Sums` returns `null` if `SHA256SUMS.txt` lines fail regex |
| Startup update check (`no repeated dialog`) | **NOT TESTED (Coverage Gap)** | Code enforces `_startupCheckAttempted` and `_startupDialogShown` (`app_update_service.dart:164–184`), **but no widget test exercises `runOptionalStartupUpdateCheck` or `showUpdateAvailableDialog`** |
| Profile update screen (`correct information`) | **PASS (Widget) / BLOCKED (Live)** | `AppUpdatesSection` widget tests pass loading -> update/no-update transitions; live authenticated Student/Owner Profile runtime **BLOCKED** by Stage 3 |
| Logout + re-login check behavior | **NOT TESTED (Coverage Gap)** | Because `AppUpdateService` lives in root `MultiProvider`, `_startupCheckAttempted` / `_startupDialogShown` are not reset on logout; no test verifies post-logout behavior |
| Security & install invariants | **PASS** | HTTPS-only check, `https://github.com/bharath0990/Campus_Stay/releases/...` pinning, no `REQUEST_INSTALL_PACKAGES`, `LaunchMode.externalApplication` handoff with explicit manual SHA-256 guidance |

---

## 6. Android Release APK Verification (Stage 5)

Verified locally on existing build artifacts in `flutter_app/build/app/outputs/flutter-apk/` using Android SDK `build-tools/37.0.0` (`apksigner.bat` and `aapt2.exe`) and `Get-FileHash`:

| Artifact / Check | Result | Observed Evidence |
|---|---|---|
| `CampusStay-v1.0.0.apk` Package & Identity | **PASS** | `package: name='com.campusstay.app' versionCode='1' versionName='1.0.0'`, `targetSdkVersion:'36'`, `application-label:'CampusStay'` |
| `CampusStay-v1.0.0.apk` Signature & Release Hardening | **PASS** | `Verifies`, `Verified using v2 scheme (APK Signature Scheme v2): true`, `Number of signers: 1`, DN `CN=Bharath Kumar Reddy Padakanti...`, SHA-256 `d74224b8603a8f0316055beeeda951f342981a0209cc605b407e6dbc0020524e` |
| `SHA256SUMS.txt` Integrity | **PASS** | `e87a4817e9e5f474303766e400e65827dcabaac00d1a687def9a55077c06f339  CampusStay-v1.0.0.apk` matches `Get-FileHash` (`FILE_SHA256`) |
| `CampusStay-v1.0.1-build2-qa.apk` Upgrade Artifact | **PASS** | `versionCode='2' versionName='1.0.1'`, identical v2 single-signer cert SHA-256 `d74224b8...` (`FILE_SHA256=32d38c53ccad38126b74cc7862dd1cc44909ac465d951e7b5159e45036d97e41`) |
| Android Manifest Permissions (`aapt2`) | **PASS** | `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `INTERNET`, `com.campusstay.app.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` |
| Connected Android Devices (`adb devices -l`) | **NOT EXECUTED NOW** | `0` devices currently connected (`List of devices attached` empty); prior Phase 4 `medium_phone` (Android 16) QA verified fresh install, unauthenticated Onboarding -> Login navigation, Build 2 upgrade, debug-cert rejection, and downgrade rejection, while authenticated flows remained **BLOCKED** |

---

## 7. Core Application Functionality Audit (Stage 6)

| Feature | Classification | Notes & Evidence |
|---|---|---|
| Splash -> Onboarding -> Login Selection | **PASS** | Verified on Android 16 emulator (Phase 4) and headless E2E integration test (`integration_test/app_test.dart`) |
| Student / Owner Dashboard | **BLOCKED** | Verified only with `MockAuthService` / `MockSupabaseService` in `integration_test/app_test.dart`; blocked live by missing QA environment |
| Accommodation Discovery, Search & Filtering | **BLOCKED** | Live query execution against non-production data blocked; mocked flow passes in `integration_test/app_test.dart` |
| GPS-Based Sorting & Map / Location Permissions | **NEEDS FIX / BLOCKED** | Permission logic (`Geolocator`) & Haversine sorting exist (`student_home_screen.dart:162–218`), `flutter_map` used, **but** `GoogleMapsService` (`services.dart:1554`) contains placeholder `'YOUR_GOOGLE_MAPS_API_KEY'` (relies on Nominatim fallback); live Android device location test **BLOCKED** |
| Roommate Matching | **PASS (Static) / BLOCKED (Live)** | `match-roommates/index.ts` queries `user_public_profiles`, excludes PII (`email`/`phone`), derives caller strictly from JWT (`L30–53`); local fallback (`services.dart:476–542`) also reads `user_public_profiles`; untested live |
| Chat & Messaging | **BLOCKED** | Verified only with `MockChatService` in `integration_test/app_test.dart`; live Supabase Realtime chat untested |
| Owner Property Management & Gallery Picker | **BLOCKED** | Headless E2E passes with Pigeon mocks; live Android `ImagePicker` & Supabase Storage upload blocked without QA owner login |
| Admin Approval Workflow | **NOT TESTED** | Reviewed `admin_dashboard/src/views/LoginView.jsx` (`admin_user_roles` check); runtime admin dashboard E2E not executed |
| Profile & App Updates Section | **PASS (Widget) / BLOCKED (Live)** | Widget states verified (`app_update_service_test.dart`); live Android runtime blocked by Stage 3 auth |
| Logout | **BLOCKED** | Mocked logout passes in `integration_test/app_test.dart`; live logout & token invalidation untested |
| Payment History Fallback | **NEEDS FIX** | `BankPaymentService.fetchPaymentHistory` (`services.dart:1974–1985`) returns fake `pay_mock_...` entries on error instead of propagating or returning empty error state |

---

## 8. Razorpay Payment Readiness (Stage 7)

**Mobile Verdict: `NEEDS FIX` — NOT OPERATIONAL.**

| Layer | Implementation Status | Verified Findings |
|---|---|---|
| **Server Order Creation (`create-razorpay-order/index.ts`)** | Implemented | Authenticates JWT (`L27–36`), checks `invoice.student_id === user.id` (`L129`), computes authoritative payable paise from DB (`L136`), calls `create_payment_checkout_reservation` RPC (`900s` TTL), creates Razorpay order, attaches order via `attach_order_to_checkout_reservation`. **Minor edge flaw (`L65–95`):** If `bookingId` is passed without `invoiceId` and auto-creates an invoice (`L73`), `bookings` ownership check (`student_id === user.id`) happens *after* invoice read (`L129`) rather than before auto-creating an invoice! |
| **Server Verification (`verify-razorpay-payment/index.ts`)** | Implemented | Verifies JWT (`L46–55`), verifies constant-time HMAC-SHA256 (`order_id|payment_id`) (`L80–84`), fetches authoritative status from `api.razorpay.com/v1/payments/{id}` (`captured`, `order_id`, `INR`), and executes atomic `record_verified_rent_payment` RPC (`L130–144`). |
| **Webhook Handler (`payment-webhook-receiver/index.ts`)** | Implemented | Validates `x-razorpay-signature` over raw request body with constant-time HMAC (`L35–53`), claims durable lease token via `claim_webhook_event_lease` (`L64–82`), and dispatches `record_verified_rent_payment`. |
| **Refunds (`process-refund/index.ts`)** | Implemented | Requires `super_admin` or `finance_admin` (`L40–51`), reserves amount (`request_payment_refund`), enforces dispatch lease (`claim_refund_for_provider_dispatch`) with uncertain-dispatch reconciliation gating (`L93–101`). |
| **Owner Bank Onboarding (`owner-bank-onboarding/index.ts`)** | Implemented (Minor null-header edge) | Validates RBI IFSC regex + 9–18 digit account number, masks digits, hashes account SHA-256, and integrates Razorpay Route when credentials exist (`L54–90`). `L27` passes `req.headers.get('Authorization')!` without pre-checking missing header. |
| **Mobile Checkout UI (`razorpay_checkout_sheet.dart`)** | **BROKEN / DEFECTIVE** | Lacks `razorpay_flutter` SDK. Renders a simulated card/UPI/OTP form (`L5–65`) and calls `verify-razorpay-payment` with fabricated `'pay_...'` + `'sig_...'` values (`L134–143`), which the backend always rejects. |
| **Mobile Deposit Trigger (`student_home_screen.dart:1057`)** | **BROKEN / INCOMPLETE** | Calls `triggerRazorpayPayment(...)` with `null` `razorpayPaymentId`/`razorpaySignature`, creating a checkout reservation via `createRazorpayOrder` (`services.dart:1490`) every tap before failing closed (`L1515–1521`). |
| **Mobile Payment History Fallback (`services.dart:1976–1985`)** | **DEFECTIVE** | Returns hardcoded fake `pay_mock_...` transactions on DB fetch exceptions. |

**Required for Production Mobile Payments:**
1. Add official Razorpay mobile SDK (`razorpay_flutter`), wire `EVENT_PAYMENT_SUCCESS` -> `verifyPaymentSignature`, handle `EVENT_PAYMENT_ERROR` / `EVENT_EXTERNAL_WALLET`, and remove simulated card/OTP/UPI PIN forms in `razorpay_checkout_sheet.dart`.
2. Stop invoking `createRazorpayOrder` when no gateway SDK is bound in `student_home_screen.dart` / `room_expenses_screen.dart`.
3. Fix `create-razorpay-order` invoice auto-creation ownership pre-check (`L63–98`) and replace `fetchPaymentHistory` fake fallback (`services.dart:1976`).

---

## 9. Security Findings (Stage 8)

- **Hardcoded Secrets:** No `service_role`, `RAZORPAY_KEY_SECRET`, or private signing keys found in `flutter_app/lib/`, `website/`, or `admin_dashboard/`. Only public Supabase `anon` keys/URLs and placeholder `'YOUR_GOOGLE_MAPS_API_KEY'` (`services.dart:1554`) exist.
- **Android Configuration & Permissions:**
  - `AndroidManifest.xml` requests only minimal permissions (`ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `INTERNET`) and zero `REQUEST_INSTALL_PACKAGES` / WebView JS bridges.
  - **Finding (`LOW/MEDIUM`):** `android:allowBackup` is omitted in `AndroidManifest.xml`, leaving Android Auto Backup enabled (`ALLOW_BACKUP` observed via `aapt2`/`dumpsys`), which can back up local `SharedPreferences` auth state to cloud backup.
- **Admin Authentication & MFA (`admin_dashboard/src/views/LoginView.jsx`):**
  - Verifies active `admin_user_roles` (`L92–104`) and `users.blocked` (`L84–89`), **but** allows AAL1 login completion when no verified TOTP MFA factor is enrolled (`L120–121`: `"If no MFA enrolled, authenticated admin session is ready"`).
- **Logging:** `flutter_app/lib/services/services.dart` logs caught exceptions via `debugPrint` across 42 call sites, including user IDs / emails in `L1880` (`Aadhaar verification docs submitted for user $userId`) and `L2054` (`Email dispatched successfully to $toEmail`). Zero passwords or JWTs logged directly.
- **Dependency Vulnerabilities (`npm audit --omit=dev`):**
  - `admin_dashboard/`: **`0` vulnerabilities** (Exit `0`).
  - `website/`: **`1` High vulnerability** (`xlsx *` — `GHSA-4r6h-8v6p-xvw6` Prototype Pollution & `GHSA-5pgg-2g8v-p4x9` ReDoS; no upstream fix available; Exit `1`).

---

## 10. Automated Verification Results (Stage 9)

All local non-destructive automated checks were executed cleanly during Phase 12 without altering source code:

| # | Check / Suite | Exact Command | Exit Code | Result & Details |
|---:|---|---|---:|---|
| 1 | **Flutter Unit & Widget Tests** | `C:\src\flutter\bin\flutter.bat test` (in `flutter_app/`) | `0` | **17 / 17 PASSED** (`15` tests in `test/app_update_service_test.dart` + `2` tests in `test/widget_test.dart`) |
| 2 | **Flutter Static Analysis** | `C:\src\flutter\bin\flutter.bat analyze --no-fatal-warnings --no-fatal-infos --no-pub` (in `flutter_app/`) | `0` | **0 errors**, **4 warnings**, **71 infos** (`75 issues found`; `0` issues in `app_update_service.dart`, `app_updates_section.dart`, `app_update_service_test.dart`) |
| 3 | **Flutter Headless E2E Integration** | `C:\src\flutter\bin\flutter.bat test -d flutter-tester integration_test\app_test.dart` (in `flutter_app/`) | `0` | **1 / 1 PASSED** (`CampusStay App Complete E2E Workflow` with mocked Supabase/Chat services and Pigeon desktop file selector mocks) |
| 4 | **Website Path Traversal Suite** | `node website/test/security_path_traversal.test.js` | `0` | **16 / 16 PASSED** |
| 5 | **Phase 1–4.2 Node Security & Integration Suites** | `node tests/test_phase1_verification.js` .. `run_local_security_verification.js` (`6` scripts) | `0` | **143 / 143 PASSED** (`25 + 25 + 25 + 18 + 25 + 25`) |
| 6 | **Admin Dashboard Dependency Audit** | `npm audit --omit=dev` (in `admin_dashboard/`) | `0` | **`0` vulnerabilities** |
| 7 | **Website Dependency Audit** | `npm audit --omit=dev` (in `website/`) | `1` | **`1` high severity vulnerability** (`xlsx` Prototype Pollution / ReDoS, no patch) |
| 8 | **Signed APK Inspection (`apksigner` / `aapt2` / SHA-256)** | `apksigner verify -v --print-certs` + `aapt2 dump badging` + `Get-FileHash` | `0` | `CampusStay-v1.0.0.apk` (`1.0.0+1`) and `CampusStay-v1.0.1-build2-qa.apk` (`1.0.1+2`) verified (`com.campusstay.app`, v2 signed, single signer, cert `d74224b8...`); `SHA256SUMS.txt` matched |

---

## 11. Confirmed Defects

| ID | Severity | Location | Description |
|---|---|---|---|
| **DEF-12-01** | **CRITICAL** | `flutter_app/lib/views/razorpay_checkout_sheet.dart:102–143`, `flutter_app/pubspec.yaml` | Simulated checkout UI generates fake `'pay_...'` and `'sig_...'` tokens and sends them to `verify-razorpay-payment` without integrating `razorpay_flutter`, guaranteeing payment failure for every rent/bill checkout attempt. |
| **DEF-12-02** | **HIGH** | `flutter_app/lib/views/student_home_screen.dart:1057`, `flutter_app/lib/services/services.dart:1490–1521` | Deposit button calls `createRazorpayOrder` (reserving a DB checkout attempt with 900s TTL) and then always fails closed due to missing gateway payment ID/signature, creating unnecessary reservation lockups/chatter. |
| **DEF-12-03** | **MEDIUM** | `flutter_app/lib/services/services.dart:1974–1985` | `BankPaymentService.fetchPaymentHistory` catches query failures and returns fabricated `pay_mock_...` payment rows showing `'Successful'` / `'Failed'` statuses to users. |
| **DEF-12-04** | **HIGH** | `flutter_app/lib/main.dart:12–15`, `website/app.js:477`, `admin_dashboard/src/App.jsx:12–13` | No isolated QA/staging environment switch exists (`--dart-define` / Android productFlavors); mobile app defaults directly to production Supabase `qynghqgbitcbczvfervg`, blocking safe live QA. |
| **DEF-12-05** | **LOW** | `flutter_app/lib/main.dart:63` | `MaterialApp.title` still says `'RoomMate'` instead of `'CampusStay'`. |

---

## 12. Potential Risks

1. **Android Auto Backup Enabled (`MEDIUM`):** `AndroidManifest.xml` omits `android:allowBackup="false"`, allowing Android OS backups (`ALLOW_BACKUP` flag confirmed) to copy local `SharedPreferences` auth/session data.
2. **Placeholder Maps API Key (`MEDIUM`):** `GoogleMapsService._apiKey = 'YOUR_GOOGLE_MAPS_API_KEY'` causes Google Geocoding/DistanceMatrix requests to fail and fall back to rate-limited OpenStreetMap Nominatim.
3. **Admin MFA Optional When Unenrolled (`MEDIUM`):** `admin_dashboard/src/views/LoginView.jsx:120–121` allows admin access at AAL1 if TOTP MFA has not been enrolled yet.
4. **High-Severity Dependency in `website/` (`MEDIUM`):** `xlsx` has unpatched Prototype Pollution & ReDoS advisories (`GHSA-4r6h-8v6p-xvw6`, `GHSA-5pgg-2g8v-p4x9`).
5. **Authorization Check Order on Auto-Created Invoices (`MEDIUM`):** `supabase/functions/create-razorpay-order/index.ts:63–98` creates a missing `rent_invoices` row for a `bookingId` before verifying `invoice.student_id === user.id` at `L129`.
6. **Missing Header Guard (`LOW`):** `supabase/functions/owner-bank-onboarding/index.ts:27` dereferences `req.headers.get('Authorization')!` directly.
7. **Startup Update Dialog & Logout Reset Coverage (`LOW`):** `runOptionalStartupUpdateCheck`, `showUpdateAvailableDialog`, post-logout state, and end-to-end HTTP `v0.9.0` lower-version mock responses are not yet covered by widget/unit tests.

---

## 13. Blocked Tests & Reasons

- **Stage 3 (All 10 Live Auth Tests), Stage 4 (Live Authenticated Profile Check), & Stage 6 (Live Student/Owner Core Workflows & Device Gallery Picker):** All **BLOCKED** because `flutter_app/lib/main.dart` connects exclusively to production Supabase (`qynghqgbitcbczvfervg.supabase.co`), no isolated QA/staging Supabase project or approved non-production QA login credentials were available, and touching production user/booking/auth data is strictly prohibited.
- **Live Physical Android Device Testing:** External USB device `63241XEBF6I148` remained untouched per safety rules (`adb devices` currently shows zero connected devices).

---

## 14. Production Readiness Verdict

### **NOT READY FOR RELEASE**

While release signing, CI build reproducibility (`48861137535`), and update metadata security are verified ready, **do not tag or publish `v1.0.0` to end users** until mobile Razorpay integration is fixed cleanly (or payment UI disabled fail-safely), QA environment isolation (`--dart-define` / staging Supabase) enables full authenticated Android device QA, and high/medium security risks (`create-razorpay-order` pre-check, `allowBackup="false"`, fake payment history fallback) are resolved.

---

## 15. Recommended Next Implementation Stages (Priority Order — Awaiting Approval)

1. **Priority 1 — QA Environment Isolation (`--dart-define` / Staging Project):** Refactor `main.dart` to accept `SUPABASE_URL` & `SUPABASE_ANON_KEY` via `String.fromEnvironment`, configure an isolated staging Supabase project with test Student & Owner accounts, and run complete Stage 3 & Stage 6 live Android QA on emulator / authorized device.
2. **Priority 2 — Mobile Razorpay Resolution:** Either integrate real `razorpay_flutter` SDK end-to-end against `create-razorpay-order` + `verify-razorpay-payment` using Razorpay Test Mode credentials **or** cleanly disable broken in-app card/UPI simulation and direct users safely without creating dangling `payment_checkout_attempts` reservations; remove `BankPaymentService.fetchPaymentHistory` fake `pay_mock_...` fallback (`DEF-12-01`, `DEF-12-02`, `DEF-12-03`).
3. **Priority 3 — Backend & Security Hardening:** Move student ownership verification before invoice auto-creation in `create-razorpay-order`, add null-auth guard in `owner-bank-onboarding`, set `android:allowBackup="false"` in `AndroidManifest.xml`, update `MaterialApp.title` to `'CampusStay'`, enforce MFA enrollment check for admins, and replace/mitigate `xlsx` in `website/`.
4. **Priority 4 — Close `AppUpdateService` Test Coverage Gaps:** Add widget/unit tests for `runOptionalStartupUpdateCheck` (once-per-session guarantee, post-logout behavior) and `checkForUpdates` with lower remote semver (`v0.9.0`).
5. **Priority 5 — Re-run Device QA & Release Readiness Gate:** Execute full authenticated QA + Razorpay test-mode flow on real/emulated Android device, bump build (`1.0.1+2` or validated `1.0.0+1`), verify CI, and then cut the tagged GitHub Release.
