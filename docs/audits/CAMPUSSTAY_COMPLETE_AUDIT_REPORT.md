# CAMPUSSTAY — COMPLETE PROJECT HEALTH, FUNCTIONALITY & SECURITY AUDIT

**Audit Date:** December 10, 2026  
**Workspace:** `C:\Users\padak\.gemini\antigravity\scratch\campus_stay`  
**Target Supabase Project:** `qynghqgbitcbczvfervg` (`https://qynghqgbitcbczvfervg.supabase.co`, region `ap-south-1`, PostgreSQL `17.11.0.003`)  
**Audit Type:** Non-Destructive Read-Only Technical Audit (Zero project source/config files modified)

---

## 1. Executive Summary

### Overall Project Health & Security Verdict: **NOT PRODUCTION READY (CRITICAL DEFECTS REMAIN)**

CampusStay has a comprehensive architecture spanning a Flutter mobile app (`flutter_app/`), a vanilla JavaScript student/owner portal (`website/`), a React/Vite admin dashboard (`admin_dashboard/`), 38 PostgreSQL tables with RLS enabled on Supabase, and 8 deployed Deno Edge Functions. However, direct inspection of the actual source code and live read-only queries against the production Supabase database revealed **severe compile bugs, broken payment flows, authentication/MFA bypasses, XSS vulnerabilities, live duplicate RLS policies overriding security controls, and unconfigured Edge Function secrets**.

### Key Headline Findings
1. **Flutter App Has Compile-Breaking Errors (`flutter_app/`):** `PaymentService.getOrCreateDueInvoice` (`services.dart:1342`) uses JavaScript object syntax `{ascending: false}` in Dart; `PaymentService.triggerRazorpayPayment` (`services.dart:1492-1499`) calls `verifyPaymentSignature` without required `attemptId`/`reservationToken` and passes an undefined `amount` argument; `OwnerDashboardScreen._showAddRoomDialog` (`owner_dashboard_screen.dart:181-182`) references non-existent `widget.currentUser.uid`.
2. **Client-Side Payments Are Simulated or Broken in Frontends:** `RazorpayCheckoutSheet` (`flutter_app/`) is a simulated UI generating client-side `pay_<ts>`/`sig_<ts>` values with no Razorpay SDK; `website/app.js` passes arguments in the wrong order in two checkout callers (`lines 2079, 2289`) and uses mock/direct-DB payments in Room Expenses (`lines 438, 2980`). Moreover, `supabase secrets list` shows **`RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`, and `SENDGRID_API_KEY` are NOT set** in remote Supabase secrets.
3. **Critical Payment Authorization Flaws in Edge Functions & RPCs:**
   - `verify-razorpay-payment` + Phase 2 `record_verified_rent_payment` omit ownership and amount binding checks (`v_booking.student_id = user.id`, `v_attempt.razorpay_order_id`, `paymentEntity.amount`), enabling cross-booking payment substitution.
   - `payment-webhook-receiver` extracts `payload.id` instead of header `x-razorpay-event-id` (`Math.random()` fallback breaks webhook deduplication) and records `refund.failed` events as `Completed` refunds.
   - `process-refund` queries `admin_user_roles` without `.eq('is_active', true)`, allowing **revoked admins** to trigger refunds.
   - `owner-bank-onboarding` performs `.upsert()` using the caller's JWT context instead of `service_role`, skips `owner` role validation, and marks accounts `'Verified'` / `payout_eligibility = true` without verifying bank details.
4. **Live Database Policy Drift & Security Gaps:**
   - Live `public.owner_payment_accounts` still has permissive `INSERT`/`UPDATE` policies allowing owners to self-verify bank accounts (`payout_eligibility = true`).
   - Live `public.room_reviews` still has legacy `"Students can insert reviews"` (`auth.uid() = student_id`), bypassing booking eligibility enforcement.
   - Live `public.bookings` `INSERT` allows any student to insert `status = 'Active'` directly (trigger `trg_booking_activation_invariant` only runs `BEFORE UPDATE`) and gain access to arbitrary rooms via `get_user_room_ids()`.
   - Legacy public buckets `profile-images` and `documents` still exist in production with `public = true`, and `room-images` (`public = true`) stores `chat/` attachments publicly.
   - Both views `public.user_public_profiles` and `public.booking_counterpart_contacts` run as `SECURITY DEFINER` (`ERROR` flagged by `supabase db advisors --remote`), and 5 `SECURITY DEFINER` trigger functions lack `SET search_path`.
5. **Admin Auth & MFA Bypass (`admin_dashboard/`):** Logout never calls `supabase.auth.signOut()`; MFA step 2 is skipped if no TOTP factor is enrolled or if `listFactors()` throws (fail-open AAL1); `admin_user_roles` has 0 RLS policies (client queries return `null` and fall back to `users.role === 'admin'`); invite-only registration is not wired in UI (`LoginView.jsx` renders open signup).

---

## 2. Technology Stack (Verified)

| Layer | Framework / Service | Exact Versions / Config Discovered | Evidence Source |
|---|---|---|---|
| **Mobile App** | Flutter / Dart | SDK constraint `>=3.0.0 <4.0.0`; `supabase_flutter` `2.14.1`, `supabase` `2.12.1`, `provider` `6.1.5+1`, `flutter_map` `6.2.1`, `geolocator` `10.1.1`, `image_picker` `1.2.2`, `url_launcher` `6.3.2`, `http` `1.6.0`, `intl` `0.18.1`, `flutter_lints` `2.0.3`, `flutter_launcher_icons` `0.13.1` | `flutter_app/pubspec.yaml`, `flutter_app/pubspec.lock` |
| **Student/Owner Web** | Vanilla HTML5 / CSS3 / JS + Node.js HTTP server | Static server `website/serve.js` (Node built-in `http`); CDN `@supabase/supabase-js@2` (unpinned, duplicated in `index.html:23,551`), Leaflet `1.9.4`, FontAwesome `6.4.0`, Razorpay Web Checkout JS; test devDeps `mocha` `^8.1.3`, `selenium-webdriver` `^4.16.0`, `xlsx` `^0.18.5` | `website/index.html`, `website/package.json`, `website/serve.js` |
| **Admin Dashboard** | React + Vite (SPA) | `react` `^18.2.0`, `react-dom` `^18.2.0`, `@supabase/supabase-js` `^2.39.0`, `vite` `^5.2.0`, `@vitejs/plugin-react` `^4.2.1` | `admin_dashboard/package.json`, `admin_dashboard/vite.config.js` |
| **Database & BaaS** | Supabase (PostgreSQL 17, Auth, Storage, Realtime) | Postgres `17.11.0.003` (`qynghqgbitcbczvfervg`), 38 `public` tables, 2 views, 26 `public` functions, 5 Storage buckets | Live `supabase db query --remote`, `supabase/migrations/` |
| **Backend Serverless** | Supabase Edge Functions (Deno v2) | 8 active Edge Functions deployed in `ap-south-1` (`deno.land/std@0.168.0`, `@supabase/supabase-js@2`) | `supabase/functions/*/index.ts`, `supabase functions list` |
| **Payments** | Razorpay (Orders, Checkout, Webhook, Route, Refunds) | Server calls `api.razorpay.com/v1/{orders,payments,accounts}`; client Razorpay Web JS in `website/`, simulated modal in `flutter_app/` | `supabase/functions/`, `website/app.js`, `flutter_app/` |
| **Hosting & CI/CD** | Vercel + GitHub Actions | `website/.vercel/project.json` (`campusstay-website`), `admin_dashboard/.vercel/project.json` (`admin-dashboard`); `.github/workflows/e2e.yml` | `.vercel/project.json`, `.github/workflows/e2e.yml` |
| **Legacy / Deprecated** | Firebase / Old SQL Prototypes | `firebase_backend/` (marked deprecated in `DEPRECATED.md`), `supabase_backend/`, root `.sql` scripts | Workspace root, `firebase_backend/` |

---

## 3. Project Architecture

### 3.1 Entry Points, Routing & Client-Backend Flows
- **Flutter Mobile (`flutter_app/lib/main.dart`):**
  - Entry point `main()` initializes Supabase (`url: https://qynghqgbitcbczvfervg.supabase.co`, hardcoded `anon` key) and mounts `CampusStayApp` with `MultiProvider` (`AuthService`, `SupabaseService`, `ChatService`, `PaymentService`, `GoogleMapsService`, `AadhaarVerificationService`, `BankPaymentService`, `EmailService`).
  - Navigation uses `Navigator.push` / `BottomNavigationBar` from `SplashScreen` -> `OnboardingScreen` / `LoginSelectionScreen` -> `LoginScreen` -> `StudentHomeScreen` (also embeds `_buildAdminPanelView`) / `OwnerDashboardScreen` / `BlockedScreen`.
  - Deep link callback registered in `android/app/src/main/AndroidManifest.xml:32-37`: `campusstay://login-callback`.
- **Website (`website/index.html`, `website/app.js`, `website/serve.js`):**
  - Single-page DOM router toggled via `#landing-view` / `#dashboard-view` and sidebar buttons rendering dynamic HTML templates into `#content-container`.
  - Connects directly to Supabase JS client (`window.sessionStorage` persistence) plus `functions.invoke('create-razorpay-order' | 'verify-razorpay-payment' | 'owner-bank-onboarding')`.
  - Served locally/CI by `website/serve.js` (`PUBLIC_DIR = __dirname` on port `8080`).
- **Admin Dashboard (`admin_dashboard/src/main.jsx`, `admin_dashboard/src/App.jsx`):**
  - Single-page React state router (`activeTab`: `overview`, `payments`, `approvals`, `complaints`, `gtm`, `users`) behind `LoginView` and an `EmailVerificationCallback` hash redirector.
  - Reads `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY` from `admin_dashboard/.env` (with hardcoded fallback in `App.jsx:12-13`).
- **Supabase Backend (`supabase/`):**
  - **Migrations (`supabase/migrations/20261103000000..4`):** All 5 migrations recorded as applied remotely (`supabase migration list --remote` earlier confirmed all 5 versions).
  - **Edge Functions (`supabase/functions/`):** `create-razorpay-order`, `verify-razorpay-payment`, `payment-webhook-receiver`, `process-refund`, `owner-bank-onboarding`, `match-roommates`, `suggest-optimal-price`, `send-email`.

---

## 4. Feature Completion Report

**Classification Key:** `Implemented and verified` | `Implemented but not tested` | `Partially implemented` | `Not implemented` | `Broken` | `Vulnerable` | `Not verified`

### A. Student Module

| Feature | Flutter (`flutter_app/`) | Website (`website/`) | Overall Status & Technical Notes |
|---|---|---|---|
| **Student Registration** | UI + `signUp` + fallback `users.upsert` (`login_screen.dart:707`, `services.dart:26`). No phone input in UI; ignores `EmailService`. | UI + `signUp` + fallback `users.upsert` (`app.js:875-944`). Always alerts success even if email confirmation pending. | **Implemented but not tested** (End-to-end live signup not executed). |
| **Login & Logout** | Email/Password + Google OAuth + Logout (`services.dart:21-79`). Falls back to synthesized `CSUser` on DB failure, masking `blocked` state. | Email/Password + Google OAuth + Magic Link + Logout (`app.js:946-1063`). | **Implemented but not tested / Partially vulnerable** (DB error fallback skips blocked check in Flutter `services.dart:120-149`). |
| **Email Verification** | "I Clicked the Mail Link" calls `_checkVerificationStatus` (`login_screen.dart:237-267`); `_otpController` UI never rendered on signup confirm screen. | Relies on Supabase email confirmation link; no resend verification button. | **Partially implemented** |
| **Password Reset** | `sendPasswordResetEmail` -> 6-digit OTP -> `updateUserPassword` (`login_screen.dart:649-704`). New password rule (`<6`) weaker than signup (`>=8`). | `resetPasswordForEmail` exists (`app.js:1200-1224`), but **NO** `PASSWORD_RECOVERY` handler or `updateUser` form in `app.js`. | **Flutter: Implemented but not tested / Website: Broken (incomplete)** |
| **Profile Management** | Edit name, username, phone, avatar (`student_home_screen.dart:1169`). Roommate preferences (`_budgetMin`, `_sleepHabit`, etc.) have **no UI inputs**. | Edit name, phone, roommate preferences (`app.js:3022-3243`). Raw `verification_docs` path rendered as broken `<a href>` link. | **Partially implemented** |
| **Property Search** | `streamRooms` + city SearchBar + map/list toggle + proximity sort (`student_home_screen.dart:323-763`). No price/amenity filter UI; wishlist UI missing. | Queries all `available=true` rooms sorted from hardcoded BITS Goa coords (`app.js:1452-1540`). **No search bar or filters** in student dashboard. | **Partially implemented** |
| **Property Details & Images** | `RoomDetailScreen` (`room_detail_screen.dart`). Unhandled `images.first` crash risk if empty (`line 504`); 360° tour uses hardcoded Unsplash URL (`line 476`). | `showRoomDetail` (`app.js:1542-1787`). Displays only `images[0]` (no gallery) + mock 3-point map polyline. | **Partially implemented** |
| **Room Availability** | Client-side `streamActiveBookingsForRoom` count vs `capacity` (`room_detail_screen.dart:752`). No server lock. | **Broken (`app.js:1665-1666`):** queries `bookings.select('id')` without `status`, so `b.status` is `undefined` and `currentOccupants` is always `0`. | **Flutter: Vulnerable (race) / Website: Broken** |
| **Booking Creation & Status** | Inserts `status='Requested'` with hardcoded `'https://sample.pdf'` & `+7 days` move-in (`services.dart:624`). `My Room` fallback shows cancelled bookings (`line 985`). | Inserts `status='Requested'` (`app.js:1675`). Broken empty-state button (`line 1930`, missing `data-id` attribute). | **Partially implemented / Broken edge cases** |
| **Booking Cancellation & Exit** | **No cancel booking button** for `Requested`/`Confirmed`. Room exit request (`room_expenses_screen.dart:755`) works, but cancel sets `'Rejected'` & mutates `bookings` directly. | **No cancel booking or room exit request UI** for students despite UI text telling students to cancel first (`app.js:1485, 1599`). | **Broken / Partially implemented** |
| **Payment History** | `streamPayments` (`room_expenses_screen.dart:1163`). "Get Receipt" button (`line 1598`) is a fake SnackBar stub. Unused `BankPaymentService` returns mock data. | Queries `payments` + printable receipt modal (`app.js:4117, 4478`). | **Flutter: Partially implemented / Website: Implemented but not tested** |
| **Rent Management & Checkout** | **Broken & Simulated:** Deposit button calls uncompilable `triggerRazorpayPayment` (`services.dart:1492`); `RazorpayCheckoutSheet` fakes `pay_`/`sig_` without SDK; `RentInvoice` unused. | **Partially broken / Mocked:** `loadStudentRentPaymentsView` calls Edge Functions, but shows `"RENT PAID ✓"` if 0 invoices exist (`line 4031`); `loadBookingsView` & `loadStudentBillsView` pass wrong arg order (`lines 2079, 2289`); `loadMyRoomView` uses `rzp_test_placeholder` (`line 2980`). Live Razorpay secrets unset. | **Broken / Mocked / Not verified** |
| **Reviews & Complaints** | Reviews (`room_detail_screen.dart:211`). Maintenance tickets (`ticket_system_screen.dart`) mock photo capture with hardcoded Unsplash image (`services.dart:663`). | Reviews via `window.prompt()` (`app.js:1719`). Maintenance tickets (`app.js:2310`). **No `complaints` UI** in either client (`complaints` only queried in Admin). | **Partially implemented** |
| **Roommate Match & Chat** | Edge Function + client scoring + friend requests (`roommate_match_screen.dart`). Chat (`chat_room_screen.dart`) falls back to fake `'owner_ramesh'` auto-reply on error & never calls `markMessagesAsRead`. | `loadMatcherView` (`app.js:1792`), `loadChatView` (`app.js:2412` fetches whole `chats` table). | **Partially implemented / Vulnerable (XSS + public chat images)** |

### B. Property Owner Module

| Feature | Flutter (`flutter_app/`) | Website (`website/`) | Overall Status & Technical Notes |
|---|---|---|---|
| **Owner Auth & Profile** | Registration/login/KYC (`owner_dashboard_screen.dart:1940`). `CameraScanOverlay` is a 3s animation timer (no OCR). | Registration/login/KYC (`app.js:3246`). Duplicate `uploadDocumentFile` (`lines 3007, 3355`); private paths broken in `<a href>`. | **Implemented but not tested / Mocked KYC scan** |
| **Property Create / Edit / Delete** | **Compile Error (`owner_dashboard_screen.dart:181-182`)**: `widget.currentUser.uid` undefined on class. Edit dialog (`line 2794`) only updates `rent/deposit/capacity` (cannot edit title, city, amenities, images, or `available`). Delete submits `deletion_requests`. | Lists/creates/deletes (`app.js:3381`). Client hardcodes `verified: true` on `rooms.insert` (`app.js:3508` — blocked by trigger if update, **allowed on insert**!). | **Flutter: Broken (compile error) / Website: Vulnerable** |
| **Image Uploads** | Single image upload to `room-images`; falls back to storing Base64 in `rooms.images` (`owner_dashboard_screen.dart:187-202`). | Room image URL input/upload in `loadOwnerListings`. | **Partially implemented** |
| **Room & Rent / Bills Config** | Utility bills (`room_bills`) + `suggestOptimalPrice` (`services.dart:546` falls back to `{8500, 10500}` on error). No UI toggle for `rooms.available`. | `loadOwnerBills` (`app.js:3687`) writes `room_bills` with N+1 duplicate check. | **Partially implemented** |
| **Booking Request Management** | Approve (`Confirmed`) / Decline (`Cancelled`) + room exit approval (`owner_dashboard_screen.dart:1160, 3481`). Missing `try/catch` on approve/decline. | Approve (`Confirmed`) / Decline (`Cancelled`) / Exit (`Completed`) (`app.js:3582`). | **Implemented but not tested** |
| **Payment & Earnings Dashboard** | Streams `owner_payment_accounts` & `owner_settlements`, **but** active tenant cards hardcode static `'RENT ACTIVE'` (`line 3188`), ignoring `rent_invoices`; `totalCollected` sums `booking.rent` once (`line 2953`); bank update submits masked string (`line 3402`). | `loadOwnerSettlementsView` (`app.js:4172`) + `openOwnerBankModal` (`app.js:4382` invokes `owner-bank-onboarding`, which fails at runtime due to RLS/auth bug). | **Partially implemented / Broken bank onboarding** |
| **Lease Access** | **Not implemented** for owners (`LeaseAgreementScreen` is student-only). | **Not implemented** for owners. | **Not implemented** |

### C. Admin Module (`admin_dashboard/` + Embedded Flutter Admin Tab)

| Feature | Admin Dashboard (`admin_dashboard/`) & Backend | Overall Status & Technical Notes |
|---|---|---|
| **Admin Authentication & Role Levels** | `LoginView.jsx` allows open `"Sign Up"` (`role: 'admin'` downgraded by `handle_new_user`), falls back to `users.role === 'admin'` (`line 99`) because `admin_user_roles` has 0 RLS policies, never enforces `super_admin` vs `admin` vs `support_admin` in UI (`App.jsx`), and Logout (`App.jsx:159`) doesn't call `signOut()`. Role enum mismatch across DB (`support_admin` in `admin_user_roles` vs `support_agent`/`verification_admin` in `admin_invitations`). | **Broken / Vulnerable** |
| **Invite-Only & MFA/AAL2** | `admin_invitations` table exists (`M4:17`) **without any UI or Edge Function/RPC to accept invites**. `VITE_ADMIN_INVITE_DOMAIN` is unset in `.env`. `LoginView.jsx:108-121` **skips 2FA** if no factor enrolled or if `listFactors()` throws; zero `auth.jwt()->>'aal' = 'aal2'` checks in RLS or Edge Functions. | **Not implemented (Invite UI) / Vulnerable (MFA bypass)** |
| **Student & Owner Management** | `UserManagement.jsx` queries `users`, verifies/blocks users, creates 300s signed URLs for `verification-documents` (`SecureDocThumbnail`). **Defect:** injects Unsplash stock images (`lines 74-90`) into real users with empty `verification_docs`, and falls back to mock users on error. *(Also: `student_home_screen.dart:2121` embeds an unintended admin panel passing raw paths to `Image.network`.)* | **Partially implemented / Misleading mock fallback** |
| **Property Management** | `RoomApprovals.jsx` approves/unverifies/deletes `rooms`, falls back to 2 mock rooms on error. Does **not** view `deletion_requests`. | **Implemented but not tested** |
| **Booking Management** | **No dedicated Booking Management view** in `admin_dashboard/` (only count + latest 5 rows in `DashboardOverview.jsx`). | **Partially implemented (no full view)** |
| **Payment, Refunds, Commissions, Ledger** | `PaymentManagementView.jsx` views `payments`, `owner_settlements`, `platform_commission_rules`, `financial_ledger_entries`, and invokes `process-refund`. **Defects:** Dispute Resolution tab (`line 354`) has no render block; Settlement UTR update writes invalid enum `'Completed'` (`line 282`, constraint forbids it); Commission rule insert/update fails RLS (no admin write policy). | **Partially implemented / Broken writes** |
| **Complaints & SLA** | `ComplaintsList.jsx` resolves complaints, **but discards `resolutionNotes`** (`lines 86-93`). Falls back to mock data on error. | **Partially implemented / Buggy** |
| **Reports & Analytics** | `DashboardOverview.jsx` loads live summary counts, **but both SVG charts (`lines 339-411`) are 100% hardcoded static visuals** with fallback KPIs (`1,842`, `394`, `₹28.4L`). | **Partially implemented (mocked charts)** |
| **Admin Activity Logs** | `admin_audit_logs` table exists (`M4:66`), but **has no UI view** in `admin_dashboard/`. Admins can also forge log inserts under current RLS (`M4:86`). | **Not implemented in UI** |

---

## 5. Database Audit (Live Supabase `qynghqgbitcbczvfervg` + Migrations M0–M4)

Live read-only queries confirmed **38 base tables** in `public`, all **38/38** with `rowsecurity = true`, **2 views**, **26 active `public` functions**, **11 active triggers**, and **97 active RLS policies** (`public` + `storage`). However, critical mismatches and live policy drift exist:

### 5.1 Critical Schema & Policy Defects Verified on Live Production
1. **`bookings` Direct `'Active'` Insertion & Cross-Room Takeover (`M0:368-375`, `M1:154-224`):**
   - `INSERT` policy `"Students can request bookings"` only checks `WITH CHECK (auth.uid() = student_id)`. Trigger `trg_booking_activation_invariant` fires **`BEFORE UPDATE` ONLY** (not `BEFORE INSERT`). Any student can `INSERT` a booking with `status = 'Active'` for any `room_id` without owner approval or payment, then gain read/write access to that room's `bookings`, `room_expenses`, and `room_bills` via `get_user_room_ids(auth.uid())`.
   - `UPDATE` policy `"Parties can modify booking status"` has **no `WITH CHECK`** and `check_booking_activation_invariant` doesn't check caller role (`owner` vs `student`) for `'Requested' -> 'Confirmed'` or `'Exit Requested' -> 'Completed'`.
2. **Concurrent Room Booking / Double-Booking Unprotected:**
   - **Zero** database exclusion constraints, unique partial indexes, `FOR UPDATE` locks on `rooms`, or capacity triggers exist. Unlimited students can concurrently book/activate the same room beyond `rooms.capacity` (which also lacks `CHECK (capacity > 0)`).
3. **Live Legacy Policies Overriding Phase 1–3 Security Controls (`pg_policies`):**
   - `public.owner_payment_accounts`: Live DB still has `"Owners can insert own payment account"` (`INSERT`) and `"Owners can update own payment account details"` (`UPDATE`) from legacy scripts because `M2` never dropped them. Any user can directly write `onboarding_status = 'Verified'` and `payout_eligibility = true`!
   - `public.room_reviews`: Live DB still has `"Students can insert reviews"` (`WITH CHECK (auth.uid() = student_id)`), OR'ed with `"Eligible students can submit reviews"` — any student can review any room without staying there.
   - `public.notifications`: Live DB `"Notifications insertable only by admin or service_role"` (AND legacy policy) both allow `auth.uid() = user_id` on `INSERT`, and `UPDATE` lacks `WITH CHECK`.
4. **4 Tables Have RLS Enabled with Zero Policies:**
   - `admin_user_roles`, `owner_settlement_adjustments`, `refund_reconciliation_jobs`, `payment_audit_logs` have `policy_count = 0`. Default-deny protects them from normal clients, **but breaks `admin_dashboard` client lookups on `admin_user_roles`**.
5. **Status & Financial Constraint Bugs:**
   - `payments_status_check` (`M0:85`) permits `('Pending', 'Successful', 'Failed', 'Refunded')`, whereas `M2:1132` (`record_confirmed_payment_refund`) updates `payments.status = 'Partially_Refunded'`, which **fails with SQLSTATE 23514** on partial refunds!
   - `financial_ledger_entries` (`M2:286`) has **no `BEFORE UPDATE OR DELETE` immutability trigger** (`trg_prevent_ledger_tampering` referenced in `scripts/03_production_verification_queries.sql:81-89` does not exist in migrations or live `pg_trigger`!).
6. **`SECURITY DEFINER` Views & Unhardened Functions (`supabase db advisors --remote`):**
   - Views `public.user_public_profiles` and `public.booking_counterpart_contacts` run without `security_invoker = true` (`ERROR: security_definer_view`).
   - 5 live `SECURITY DEFINER` trigger functions have `proconfig = null` (mutable `search_path`): `handle_new_user`, `escalate_ticket_sla`, `update_room_average_rating`, `notify_admin_on_deletion_request`, `notify_students_maintenance_resolved`.
   - `public.get_user_room_ids(uuid)` (`SECURITY DEFINER`) is executable by `anon` and `authenticated` via `/rest/v1/rpc/get_user_room_ids`, exposing any target `user_id`'s active `room_id`s!
7. **Other Over-Permissive Table Policies:**
   - `public.payouts` (`ALL`): `auth.uid() = owner_id` allows owners to forge/mark their own `payouts` as `'Completed'`.
   - `public.chats` & `public.messages` (`UPDATE`): Missing `WITH CHECK`; any participant can rewrite other users' messages or alter `chats.participants`.
   - `public.maintenance`: Students can file tickets for arbitrary `owner_id` and update `status = 'Escalated'` to deduct 5 owner `trust_score` points (`escalate_ticket_sla`).
   - `public.admin_bootstrap_state` (`SELECT`): `USING (true)` exposes `super_admin_id` and bootstrap status to every authenticated user.
   - `public.rooms` (`INSERT`): Allows setting `verified = true` directly on insert (`trg_room_verification_guard` is `BEFORE UPDATE` only).

---

## 6. Authentication & Authorization Audit

1. **Session & Token Handling:**
   - Supabase JWT expiry configured at `3600` seconds with refresh token rotation (`supabase/config.toml:157-166`).
   - Browser frontends store JWTs in `sessionStorage` (`website/app.js:488`) and `localStorage` (`admin_dashboard/src/App.jsx:14`), exposing sessions to XSS. Flutter relies on `supabase_flutter`'s unencrypted `SharedPreferences`.
   - `admin_dashboard` Logout (`App.jsx:159`) only flips React state (`setIsAuthenticated(false)`) and **never terminates the Supabase session**.
2. **Signup & Role Assignment:**
   - `supabase/config.toml:168,218`: `enable_signup = true`, `enable_confirmations = false` (users can sign up and obtain active JWTs without email confirmation if remote Auth matches config; remote dashboard Auth settings itself is **NOT VERIFIED** via CLI).
   - Live `handle_new_user()` checks `IF default_role = 'admin' THEN default_role := 'student'` and `check_user_role_update()` blocks `UPDATE` to `role`, `verified`, `trust_score`, `blocked` by non-admins. However, `authenticated` was not revoked `INSERT` on `public.users` (`M1:337`) and `users` has no `BEFORE INSERT` role-guard trigger.
3. **Admin Authorization & Role Consistency:**
   - `public.is_admin()` (`M1:33-75`) checks `admin_user_roles` (`super_admin`, `finance_admin`, `operations_admin`) AND falls back to `users.role = 'admin' AND blocked = false`, **omitting `blocked = false` when matching via `admin_user_roles`** and excluding `support_admin`/`support_agent`/`verification_admin`.
   - Role mismatch: `admin_user_roles` allows `'support_admin'`, whereas `admin_invitations` allows `'support_agent'` & `'verification_admin'` — invited users with those roles fail `admin_user_roles` CHECK constraints.
   - Currently on live production, `admin_user_roles` has **0 rows**, `admin_bootstrap_state.is_bootstrapped` is `false`, and `users` has **0 `role='admin'` rows** (verified via earlier SQL queries).
4. **MFA / AAL2 Enforcement:**
   - **Broken in UI & Missing in Backend:** `LoginView.jsx:108-121` only challenges TOTP if already verified and **fails open to `onLoginSuccess()`** if un-enrolled or on error. Zero backend RLS policies or Edge Functions check `auth.jwt()->>'aal' = 'aal2'`.

---

## 7. Payment Security Audit (Razorpay, Webhooks, Refunds, Ledger)

### 7.1 Server-Side Order Creation & Payment Verification
- **Secrets Unconfigured in Production:** Live `supabase secrets list` contains only default `SUPABASE_*` secrets — `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`, and `SENDGRID_API_KEY` are **missing**, so all live Razorpay Edge Functions fail or cannot authenticate.
- **`create-razorpay-order/index.ts` Defects:**
  - Queries/inserts `rent_invoices` for `bookingId` (`L49-98`) **before** verifying `invoice.student_id === user.id` (`L129`), allowing an attacker to generate invoice rows on another student's booking and regardless of booking status (`Cancelled`/`Requested`).
  - Passes raw request `bookingId`/`invoiceId` (`L146-147, L182-183`) instead of `effectiveBookingId`/`targetInvoiceId`, breaking requests that omit either parameter.
  - Correctly ignores client-supplied `amount` and computes payable paise from DB (`L73, L136`).
- **`verify-razorpay-payment/index.ts` & `record_verified_rent_payment` Defects:**
  - Edge Function checks constant-time HMAC SHA-256 (`L10-27`) and queries Razorpay REST `GET /v1/payments/{id}` enforcing `status === 'captured'`, `order_id === razorpayOrderId`, and `currency === 'INR'`.
  - **CRITICAL Bypass:** Neither Edge Function nor Phase 2 `record_verified_rent_payment` (`M2:510-771`) validates that `(bookingId, invoiceId, studentId, razorpayOrderId, paymentEntity.amount)` match the authenticated `user.id` and `payment_checkout_attempts` record (Phase 1's student ownership check was dropped when Phase 2 overwrote the function!). A user can pay a small order on Booking A and pass Booking B's IDs to credit Booking B.
  - `record_verified_rent_payment` deduplicates by `payments.razorpay_id` (`M2:561`), and `REVOKE ALL` restricts execution to `service_role`, **yet** line `M2:547` allows `public.is_admin()`.

### 7.2 Webhooks, Refunds, Settlements & Commission Logic
- **`payment-webhook-receiver/index.ts`:**
  - Deployed with `--no-verify-jwt`, verifies `x-razorpay-signature` HMAC over raw body (`L35-53`).
  - **CRITICAL Bug (`L57`):** Uses `payload.id || evt_..._${Math.random()}` instead of `x-razorpay-event-id` header (`payload.id` is absent in Razorpay webhooks), making idempotency/lease deduplication completely ineffective on retries!
  - **CRITICAL Bug (`L128-139`):** Dispatches `refund.failed` events to `record_confirmed_payment_refund`, which unconditionally marks refunds `'Completed'`, deducts `rent_invoices.amount_paid_paise`, posts a refund ledger entry, and deducts/claws back `owner_settlements`!
- **`process-refund/index.ts` & Refund RPCs:**
  - **Revoked Admin Bug (`L40-44`):** Checks `admin_user_roles` without `.eq('is_active', true)` and uses `.single()` (fails for multi-role admins).
  - `mark_refund_submitted_to_provider` & `mark_refund_dispatch_uncertain` (`M2:1001-1055`) omit `AND dispatch_lease_token = p_lease_token` in their `WHERE` clause, breaking lease fencing.
  - `record_confirmed_payment_refund` (`M2:1132`) writes `'Partially_Refunded'` on partial refund, violating `payments_status_check`.
- **`owner-bank-onboarding/index.ts`:**
  - Reuses user JWT client for `.upsert()` on `owner_payment_accounts` (fails under RLS grants) — meanwhile live DB still has legacy permissive policies on `owner_payment_accounts` allowing direct client spoofing!
  - Never checks `owner` role, omits bank account details from Razorpay Route payload, sets `payout_eligibility = true` with zero penny-drop verification, and uses unsalted SHA-256 on numeric account numbers.
- **Unapplied Fix File Exists Locally:** `proposed_fixes/corrected_supabase_final_hardened_financial_migration.sql` addresses several of these RPC/lease/activation issues, **but has NOT been applied to migrations or production**.

---

## 8. Security Vulnerability Register

*(Findings are `Verified` via direct source inspection and/or read-only live DB queries unless marked `Suspected` / `Not Executed`.)*

| ID | Title | Severity | Affected File / Component | Code / DB Location | Technical Explanation & Evidence | Impact | Recommended Remediation | Status |
|---|---|---|---|---|---|---|---|---|
| **VULN-01** | Direct `Active` Booking Forgery & Cross-Room Data Takeover | **CRITICAL** | `public.bookings` RLS & Trigger | `M0:368-375`, `M1:154-224` | `INSERT` policy only checks `auth.uid() = student_id`. `trg_booking_activation_invariant` only runs `BEFORE UPDATE`. `UPDATE` lacks `WITH CHECK` and caller-role checks (`owner` vs `student`). | Student inserts `status='Active'` for any room, bypassing payment & owner approval, gaining access to room's bookings/expenses/bills via `get_user_room_ids()`. | Add `BEFORE INSERT` trigger enforcing `status='Requested'`, valid `rooms.owner_id`, `rent=rooms.rent`; enforce caller identity per state transition and add `WITH CHECK`. | **Verified** |
| **VULN-02** | Cross-Booking Payment Substitution & Unbound Verification | **CRITICAL** | `verify-razorpay-payment`, `record_verified_rent_payment` | `verify-razorpay-payment/index.ts:59-144`, `M2:510-771` | Neither Edge Function nor Phase 2 RPC verifies `booking.student_id == user.id`, `invoice.booking_id == bookingId`, `attempt.razorpay_order_id == orderId`, or `paymentEntity.amount >= attempt.amount_paise`. | Student pays ₹1/₹100 on their own booking and applies that payment to another student's or higher-rent booking. | Enforce strict ownership, order-attempt binding, and amount equality checks inside `verify-razorpay-payment` and `record_verified_rent_payment` (apply `proposed_fixes/`). | **Verified** |
| **VULN-03** | Pre-Check Invoice Creation IDOR & Broken `invoiceId` Binding | **CRITICAL** | `create-razorpay-order` | `create-razorpay-order/index.ts:49-98,145-151,182-183` | Inserts `rent_invoices` row for `bookingId` before verifying `student_id === user.id`; passes raw `invoiceId`/`bookingId` (`undefined`) instead of resolved `targetInvoiceId`/`effectiveBookingId`. | Any authenticated user can create invoices on another student's booking regardless of booking status; auto-lookup flow fails at runtime. | Authorize `booking.student_id === user.id` and `status IN ('Confirmed','Active')` before invoice insert; pass resolved `targetInvoiceId` & `effectiveBookingId`. | **Verified** |
| **VULN-04** | Direct Client Bank Account Self-Verification via Legacy Live RLS | **CRITICAL** | Live `public.owner_payment_accounts` RLS | Live `pg_policies` (step 2495), `M2:1214-1217` | Migration 2 omitted `DROP POLICY` for legacy `INSERT` (`auth.uid() = owner_id`) and `UPDATE` (`auth.uid() = owner_id OR is_admin()`) policies present in live DB. | Any user can directly write `onboarding_status='Verified'`, `payout_eligibility=true`, and fake `razorpay_account_id` into `owner_payment_accounts`. | Drop legacy `INSERT`/`UPDATE` policies on `owner_payment_accounts` immediately; restrict writes to `service_role` only. | **Verified (Live DB)** |
| **VULN-05** | Revoked Admin Still Authorized for Refunds + Multi-Role Admin Breakage | **CRITICAL** | `process-refund` Edge Function | `process-refund/index.ts:40-51` | Queries `admin_user_roles` without `.eq('is_active', true)` and uses `.single()` without checking `users.blocked`. | Deactivated/revoked `super_admin` or `finance_admin` retains ability to issue monetary refunds. | Filter `.eq('is_active', true)`, check `users.blocked = false`, enforce `aal2`, and handle multi-role arrays via `.limit(1)`. | **Verified** |
| **VULN-06** | Broken Webhook Event Deduplication & `refund.failed` Treated as Success | **CRITICAL** | `payment-webhook-receiver` & Refund RPC | `payment-webhook-receiver/index.ts:57,128-139`, `M2:1058-1188` | Reads `payload.id` (undefined in Razorpay webhooks) -> falls back to `Math.random()`, breaking idempotency; `refund.failed` calls `record_confirmed_payment_refund` which unconditionally settles refund & clawback. | Duplicate webhooks reprocess payments; failed gateway refunds corrupt invoice balances and deduct owner settlements. | Read `req.headers.get('x-razorpay-event-id')` (fail closed if missing); handle `refund.failed` separately without marking `Completed`. | **Verified** |
| **VULN-07** | Client-Side Payment Forgery / Mocked Checkout & Unverified UPI Settlement | **CRITICAL** | `flutter_app/` & `website/` | `razorpay_checkout_sheet.dart:65,140`, `services.dart:1489`, `room_expenses_screen.dart:683`, `website/app.js:438,2980` | Flutter checkout simulates UI & generates `pay_<ts>`/`sig_<ts>` without Razorpay SDK; both apps let students directly set `room_expenses.settled = true` without gateway proof; Website Room View runs `rzp_test_placeholder`. | Real mobile payments cannot succeed; roommate expense settlements can be forged with zero money paid. | Integrate official `razorpay_flutter` SDK, remove fake `sig_`/`pay_` generators, and verify expense/bill settlements server-side. | **Verified** |
| **VULN-08** | Stored/Reflected DOM XSS via `innerHTML` & Inline Handlers | **HIGH** | `website/app.js` | `app.js:369-408, 1507, 2490, 2689, 3413, 4103, 4151, 4266` | Unescaped DB/user strings (`room.title`, `p.receipt`, `peerName`, `chat.last_message`, `ex.description`, `tk.issue`, `JSON.stringify(p)`) injected directly into `innerHTML` and `onclick="..."`. `escapeHtml()` only used in 2 views. | Arbitrary JavaScript execution in victims' browsers, stealing `sessionStorage`/`localStorage` Supabase JWTs or initiating unauthorized actions. | Replace HTML template interpolation with `textContent` / DOM creation or wrap every dynamic string in `escapeHtml()` and `data-*` attributes + event delegation. | **Verified** |
| **VULN-09** | Admin MFA/AAL2 Fail-Open Bypass, Broken Logout & Auth Callback Redirect | **HIGH** | `admin_dashboard/` | `LoginView.jsx:99-121`, `App.jsx:159, 208-339` | MFA check passes if no TOTP enrolled or on error (AAL1); no `aal2` enforcement in RLS/API; `admin_user_roles` returns `null` (0 RLS policies) falling back to `users.role`; Logout doesn't call `signOut()`; hash redirect hijacks recovery links to `campusstay://`. | Admin panel accessible with single-factor auth, sessions persist after logout, and password recovery breaks on web. | Enforce `aal2` in backend RLS (`is_admin()`) and `App.jsx`; add `SELECT own row` policy on `admin_user_roles`; call `supabase.auth.signOut()` on logout; remove `users.role` fallback. | **Verified** |
| **VULN-10** | Open Authenticated Email Relay & Phishing Endpoint | **HIGH** | `send-email` Edge Function | `send-email/index.ts:16-91` | Any authenticated user (including newly signed-up students) can send arbitrary `htmlContent` to any `toEmail` from `noreply@campusstay.in` with no rate limit or template whitelist. Missing API key returns fake 200 `{ simulated: true }`. | Attackers abuse domain reputation (`campusstay.in`) to send phishing/spam emails at scale. | Restrict `send-email` to `service_role` or verified admins, enforce parameterized templates instead of raw `htmlContent`, and add rate limiting. | **Verified** |
| **VULN-11** | Self-Verified Room Creation & Review Eligibility Bypass | **HIGH** | Live `public.rooms` & `public.room_reviews` | `M0:341-343`, Live `pg_policies` (step 2495) | `rooms` INSERT has no `verified = false` trigger/check; live `room_reviews` still has legacy `"Students can insert reviews"` (`auth.uid() = student_id`) alongside `Eligible students`. | Any user can create pre-verified rooms or submit fake reviews for unbooked rooms. | Enforce `NEW.verified = false` in `BEFORE INSERT` on `rooms`; drop legacy `"Students can insert reviews"` policy from live DB. | **Verified (Live DB)** |
| **VULN-12** | Owner Self-Payout Forgery, Chat Message Tampering & SLA Griefing | **HIGH** | `payouts`, `chats`, `messages`, `maintenance` RLS | `M0:403-471` | `payouts` `FOR ALL` lets owners write `'Completed'` payouts; `chats`/`messages` `UPDATE` lack `WITH CHECK` (edit peer messages/participants); `maintenance` lets any student escalate tickets against any owner to lower `trust_score`. | Financial payout spoofing, evidence tampering in chats, and reputation griefing against owners. | Restrict `payouts` writes to `service_role`; add `WITH CHECK` & column triggers on `chats`/`messages`; require active booking for `maintenance` & restrict `Escalated` transitions. | **Verified** |
| **VULN-13** | Legacy Public Storage Buckets & Public Exposure of Private Chat Media | **HIGH** | Supabase Storage (`buckets` & `storage.objects`) | Live `storage.buckets` (step 2452), `M1:453-520` | Production still contains `profile-images` (`public=true`) and `documents` (`public=true`); `chat/{uid}/` files are placed in public `room-images`; `rooms/*` allows `[2] IS NULL`; `avatars/` uses unescaped `LIKE`; zero file-extension checks. | Private user documents in legacy `documents` bucket & all chat images are publicly downloadable; arbitrary file types (e.g. HTML/SVG) uploadable under spoofed MIME headers; cross-owner upload to `rooms/`. | Audit/migrate `documents` objects and disable public access; move `chat/` to a private bucket with participant policies; tighten `rooms/{uid}/` & extension checks; add `bucket_id` to `UPDATE`/`DELETE`. | **Verified (Live DB)** |
| **VULN-14** | `SECURITY DEFINER` Views & Mutable `search_path` / Public RPC Exposure | **HIGH** | Live DB Views & `SECURITY DEFINER` Functions | `supabase db advisors` (step 2454), Live `pg_proc` (step 2459) | `user_public_profiles` & `booking_counterpart_contacts` omit `security_invoker`; 5 triggers (`handle_new_user`, etc.) lack `SET search_path`; `get_user_room_ids(uuid)` & `is_admin()` callable by `anon` via RPC. | `get_user_room_ids` leaks active room IDs for any arbitrary `user_id`; unpinned `search_path` violates PG hardening (CWE-426). | Pin `SET search_path = public, pg_temp` on all 5 trigger functions; revoke `PUBLIC`/`anon` on internal helpers; review view `security_invoker` + RLS design. | **Verified (Live DB)** |
| **VULN-15** | Concurrent Room Double-Booking & Partial-Refund Constraint Failure | **HIGH** | DB Constraints & Refund RPC | `M0:62-76`, `M0:85`, `M2:1132` | No room capacity lock/trigger on booking creation or activation; `record_confirmed_payment_refund` sets `payments.status = 'Partially_Refunded'`, violating `payments_status_check`. | Race conditions cause overbooking beyond `rooms.capacity`; partial refunds fail at runtime with CHECK violation. | Add transactional room-capacity lock/check on booking confirmation/activation; add `'Partially_Refunded'` to `payments_status_check`. | **Verified** |
| **VULN-16** | Fake Bank Account Verification, Broken RLS & Unsalted Hash | **HIGH** | `owner-bank-onboarding` | `owner-bank-onboarding/index.ts:11-16,24-28,84-148` | Uses caller JWT header during `upsert` (blocked by M2 RLS); doesn't check `owner` role; marks `'Verified'` without submitting bank number to Razorpay; skips Razorpay entirely on updates; uses unsalted SHA-256 on numeric account number. | Students can onboard bank accounts; bank details never verified; valid owners fail under hardened RLS. | Enforce `owner` role, separate user auth from `serviceClient`, validate via Razorpay Fund Account / penny-drop, use HMAC-SHA256 pepper. | **Verified** |
| **VULN-17** | Missing Tamper-Prevention Trigger on `financial_ledger_entries` | **HIGH** | `financial_ledger_entries` | `M2:286-305`, Live `pg_trigger` (step 2500) | `trg_prevent_ledger_tampering` does not exist in migrations or live DB (`UPDATE`/`DELETE` blocked from client by RLS only, not inside DB trigger for `service_role`). | Service-role code or DB admins could mutate/delete historical ledger entries without immutability enforcement. | Add `BEFORE UPDATE OR DELETE` trigger raising exception on `financial_ledger_entries`. | **Verified (Live DB)** |
| **VULN-18** | Static Server Exposes Source, Tests, Config & Reports in `website/` | **MEDIUM** | `website/serve.js` | `serve.js:6, 99-101` | `PUBLIC_DIR = path.resolve(__dirname)` exposes `serve.js`, `package.json`, `.vercel/project.json`, `test/*.js`, and `test/reports/*` over HTTP; missing `CSP`, `HSTS`, `Referrer-Policy`. | Anyone can download server source code, Vercel project IDs, and internal E2E/vulnerability reports. | Move public assets into `website/public/` and serve only that folder (or allowlist static paths); add CSP/HSTS/Referrer-Policy headers. | **Verified** |
| **VULN-19** | Lease Document Over-Access, Spoofing & `admin_bootstrap_state` Exposure | **MEDIUM** | Storage RLS, `admin_bootstrap_state`, `admin_audit_logs` | `M1:478-483`, `M4:61-63, 86` | Any landlord with an active/past booking for student `S` can read ALL leases in `lease-documents/S/*`; any `authenticated` user can read `admin_bootstrap_state`; `is_admin()` can insert arbitrary `admin_audit_logs` rows; `admin_invitations` / `queue` `FOR ALL` miss `WITH CHECK`. | Landlords see student's leases with competing landlords; admins can forge audit trail records. | Scope `lease-documents` path by `{booking_id}/` + verify booking party; restrict `admin_bootstrap_state` & `admin_audit_logs` writes to `service_role`. | **Verified** |
| **VULN-20** | Wildcard CORS (`*`), Missing Rate Limits, Raw Error Exposure & Third-Party QR Leakage | **MEDIUM** | All 8 Edge Functions & Frontends | `supabase/functions/*/index.ts`, `room_expenses_screen.dart:495`, `app.js:352`, `check_query.js` | All 8 Edge Functions use `Access-Control-Allow-Origin: *`, omit rate limiting, and return raw `err.message`/`rpcError.message`. UPI QR codes send payee UPI VPA + name + amount to `api.qrserver.com`. No SRI on Supabase CDN script (loaded twice in `website/index.html`). | Increases CSRF/cross-origin abuse surface, enables API enumeration/spam, leaks payee financial metadata externally. | Restrict CORS to production domains, standardize safe client error messages, add rate limiting, generate UPI QRs locally (`qr_flutter` / JS lib), add SRI hashes & remove duplicate `<script>`. | **Verified** |
| **VULN-21** | Duplicate Function/Policy Artifacts, Unpinned Signing & Weak Reset Password Rule | **LOW** | `flutter_app/`, `M0`, `M3`, `supabase_backend/`, `firebase_backend/` | `build.gradle.kts:19,31`, `login_screen.dart:686`, `M0:921` vs `M3:82` | Android release config uses debug signing key & `com.example.campus_stay`; reset password allows 6 chars vs signup's 8-char complexity; `room_reviews` fires two redundant rating triggers (`on_room_review_added` + `trg_sync_room_rating_summary`); `flutter_app` leaks email addresses in `debugPrint`; deprecated `firebase_backend/` rules remain insecure if still deployed elsewhere. | Weakened password resets, minor trigger overhead, accidental debug-signed release risk, app branding says `'RoomMate'` (`main.dart:63`). | Configure release keystore & `applicationId`, align password policy, drop duplicate `on_room_review_added` trigger, decommission Firebase project if live. | **Verified** |

---

## 9. Performance & Reliability Audit

1. **Zero Pagination Platform-Wide (`flutter_app/`, `website/`, `admin_dashboard/`):**
   - Flutter `.stream(primaryKey: ['id'])` streams **entire tables** (`rooms`, `bookings`, `maintenance`, `chats`, `messages`, `payments`, `roommate_friends`, `users`) without `.limit()` and filters in Dart (`services.dart:251-1332`, `student_home_screen.dart:2154`). In particular, `streamTotalUnreadCount` (`services.dart:1231-1254`) listens to the entire `messages` table and re-queries `chats` on every single message in the platform.
   - `website/app.js` and `admin_dashboard` (`UserManagement`, `RoomApprovals`, `ComplaintsList`, `PaymentManagementView`, `DashboardOverview`) run unbounded `SELECT *` queries with client-side filtering/aggregation.
2. **N+1 Query Patterns:**
   - `website/app.js:2468-2509` (`loadChatView`): fires 2 sequential queries (`user_public_profiles` + unread count) per chat inside a loop.
   - `website/app.js:3768-3788` (`loadOwnerBills`): fires sequential `room_bills` queries per room.
   - `flutter_app/` (`owner_dashboard_screen.dart:1192, 3596, 3777`; `roommate_match_screen.dart:74, 104`; `student_home_screen.dart:2301, 2551`): executes per-item `FutureBuilder` / `fetchUserProfile` queries inside `ListView.builder`.
   - `admin_dashboard/src/views/UserManagement.jsx:14-24`: fires per-thumbnail `createSignedUrl` calls.
3. **Database RLS & Index Advisor Findings (`supabase db advisors --remote`):**
   - **56 `auth_rls_initplan` warnings:** Policies evaluate `auth.uid()` / `auth.role()` / `auth.jwt()` per row instead of `(select auth.uid())`.
   - **96 `multiple_permissive_policies` warnings:** Redundant overlapping policies on `room_reviews`, `notifications`, `owner_settlements`, `payment_refunds`, `payment_webhook_events`, `platform_commission_rules`, `platform_commissions`, `rent_invoices`, `colleges`, `admin_invitations`, etc.
   - Missing composite indexes on heavily filtered columns (`bookings(student_id, status)`, `bookings(room_id, status)`, `messages(chat_id, created_at)`, `maintenance(owner_id, status)`).
4. **Asset & State Reliability Bugs:**
   - Base64 image fallbacks in `owner_dashboard_screen.dart:193` and `chat_room_screen.dart:108` write huge `data:image/jpeg;base64,...` strings directly into Postgres arrays/rows, bloating Realtime frames. No `cached_network_image` in Flutter.
   - `website/app.js:584` (`initSimulator`) crashes with `TypeError: .in is not a function`; `chatMessagesListener` leaks when changing tabs; `@supabase/supabase-js@2` is loaded twice (`index.html:23, 551`).
   - Flutter `StreamBuilder`s mostly omit `snapshot.hasError` handling and leak `TextEditingController`s inside `ListView.builder` (`student_home_screen.dart:2513`, `owner_dashboard_screen.dart:3560`). `admin_dashboard` masks DB failures behind hardcoded mock datasets.

---

## 10. Dependency & CI/CD Audit

### 10.1 Node.js Security Advisories (`npm audit --json` Verified Live)
- **`admin_dashboard/` (7 vulnerabilities: 5 High, 2 Moderate, 0 Critical):**
  - `vite` `<=6.4.3` (**High**, direct `devDependency`, fix requires major upgrade `vite@8.4.2`).
  - `postcss` `<=8.5.22`, `browserslist` `<=4.28.6`, `nanoid` `<=3.3.17`, `source-map-js` `1.0.0 - 1.2.1` (**High**, transitive build/dev dependencies).
  - `esbuild` `<=0.24.2` (**Moderate** — dev server SSRF/arbitrary request reading `GHSA-67mh-4wv8-2f99`), `baseline-browser-mapping` (**Moderate**).
  - Runtime production dependencies (`react@18.2.0`, `react-dom@18.2.0`, `@supabase/supabase-js@^2.39.0`) reported **0 known advisories**.
- **`website/` (10 vulnerabilities: 7 High, 1 Moderate, 2 Low, 0 Critical):**
  - `xlsx` `*` (**High**, direct **`dependencies`**, `GHSA-4r6h-8v6p-xvw6` Prototype Pollution + `GHSA-5pgg-2g8v-p4x9` ReDoS — **`fixAvailable: false`**!). Only used by `website/test/compileMasterReport.js`.
  - `mocha` `>=1.10.0` (**High**, direct `devDependency`), pulling `serialize-javascript` (`GHSA-5c6j-r48x-rmvq` High RCE), `minimatch`, `js-yaml`, `brace-expansion` (**High**), `ws` (**High** via `selenium-webdriver`), `glob` (**Moderate**), `debug`/`diff` (**Low**).

### 10.2 Flutter Dependencies (`flutter_app/pubspec.lock`)
- Resolved versions verified in `pubspec.lock`: `supabase_flutter: 2.14.1`, `supabase: 2.12.1`, `provider: 6.1.5+1`, `flutter_map: 6.2.1`, `geolocator: 10.1.1`, `image_picker: 1.2.2`, `http: 1.6.0`, `intl: 0.18.1`, `url_launcher: 6.3.2`.
- `flutter pub outdated` / `flutter analyze` / `flutter test`: **NOT EXECUTED** locally because Flutter SDK binary access (`C:\src\flutter\bin\flutter.bat`) is outside the permitted workspace sandbox.

### 10.3 CI/CD & Secrets Hygiene (`.github/workflows/e2e.yml`)
- `.github/workflows/e2e.yml` runs Selenium (`website`), Appium/Flutter (`flutter_app`), Node syntax & `test_phase1..4` (`unit`), `flutter pub outdated` + `npm audit --audit-level=critical` (`vulnerability`), and `k6` load tests (`load_testing`).
- **Gaps:** (1) `admin_dashboard/` is **completely omitted** from CI (neither `npm ci`, `vite build`, nor `npm audit` runs on it); (2) `test_phase4_2_safety_verification.js` is not invoked in CI; (3) `npm audit --audit-level=critical` silently ignores all 7 `High` vulnerabilities in `website/`; (4) Existing `test_phase*.js` suites (5 files) perform static regex/math assertions only (`uses supabase client/HTTP?: false`), so they failed to detect the Dart compile errors, live duplicate RLS policies, or Edge Function IDOR bugs.
- **Git Secret Scan (`git ls-files`):** `admin_dashboard/.env` is NOT tracked in Git (`git ls-files`). No `service_role` or Razorpay secret keys were found committed in tracked frontend files; only public Supabase URLs/`anon` keys, Google OAuth Client ID, and test Razorpay placeholders (`rzp_test_placeholder`) exist in client code.

---

## 11. Production Readiness Assessment

**Verdict:** **NOT READY FOR PRODUCTION**

CampusStay **cannot** be safely deployed to real students or property owners until the following release blockers are resolved:
1. **Broken Core Client Flows:** Flutter app has 3 confirmed compile-time errors (`services.dart:1342`, `services.dart:1492-1499`, `owner_dashboard_screen.dart:181-182`) and simulated Razorpay checkout (`RazorpayCheckoutSheet`) without the real SDK; Website room vacancy checks and two Razorpay checkout callers fail due to parameter/query bugs; Admin bank settlement UTR writes invalid `'Completed'` status.
2. **Critical Financial & Booking Security Holes:** Cross-booking payment substitution (`verify-razorpay-payment` + `record_verified_rent_payment`), unauthorized invoice creation IDOR (`create-razorpay-order`), broken webhook deduplication + `refund.failed` payout clawback (`payment-webhook-receiver`), revoked admin refund execution (`process-refund`), direct client `bookings.status = 'Active'` insertion bypass, live legacy `owner_payment_accounts` self-verification policies, and zero concurrent double-booking prevention.
3. **Unconfigured Production Secrets & Auth Controls:** `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`, and `SENDGRID_API_KEY` are absent from Supabase secrets (`supabase secrets list`); `admin_user_roles` has 0 RLS policies and 0 rows; MFA/AAL2 fails open; legacy `profile-images` and `documents` buckets remain `public = true`.
4. **Live Functional Verification Gap:** No authenticated integration tests have ever been executed against the live Supabase project or Razorpay Sandbox.

---

## 12. Prioritized Remediation Roadmap

### P0 — Critical Security & Compilation Blockers (Fix Before Any Staging/Live Testing)
1. **Apply Financial & Booking Hardening Migration (`proposed_fixes/` + Missing Fixes):**
   - Drop legacy permissive RLS policies on live `public.owner_payment_accounts` (`INSERT`/`UPDATE`), `public.room_reviews` (`"Students can insert reviews"`), `public.payouts` (`FOR ALL` owner write), and restrict `notifications` `INSERT` to `service_role`/`is_admin()`.
   - Add `BEFORE INSERT` guard triggers on `public.bookings` (force `status = 'Requested'`, verify `rooms.owner_id`/`rent`/`available = true` & atomic `rooms` row lock `FOR UPDATE` checking `capacity`) and `public.rooms` (force `verified = false`); add caller-role checks & `WITH CHECK` on `bookings`, `chats`, `messages`, `maintenance`.
   - Fix `payments_status_check` to include `'Partially_Refunded'`, add `trg_prevent_ledger_tampering` on `financial_ledger_entries`, and apply `proposed_fixes/corrected_supabase_final_hardened_financial_migration.sql` (hardening `record_verified_rent_payment` ownership/amount checks and refund lease-token `WHERE` clauses).
2. **Fix Critical Edge Function Flaws (`supabase/functions/`):**
   - Fix `create-razorpay-order` ownership/status check order and pass resolved `targetInvoiceId` / `effectiveBookingId`.
   - Fix `verify-razorpay-payment` ownership/order/amount verification.
   - Fix `payment-webhook-receiver` to read `x-razorpay-event-id` header and separate `refund.failed` from `record_confirmed_payment_refund`.
   - Fix `process-refund` to require `.eq('is_active', true)` and `blocked = false` (plus `aal2`).
   - Fix `owner-bank-onboarding` (`service_role` DB upsert, `owner` role check, real Razorpay verification, HMAC-SHA256 pepper).
   - Restrict `send-email` to `service_role` / admins with template allowlisting.
3. **Configure Production Secrets & Admin Bootstrap:** Set `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`, and email secrets in Supabase; bootstrap initial `super_admin` and enroll mandatory MFA.
4. **Fix Flutter Compile Errors & Replace Simulated Checkout:** Fix `services.dart:1342, 1492-1499` and `owner_dashboard_screen.dart:181-182`; integrate `razorpay_flutter` SDK cleanly.

### P1 — High-Priority Security & Core Functionality Issues
1. **Eliminate DOM XSS in `website/app.js`:** Refactor all `innerHTML` templates and inline `onclick` attributes to safe DOM APIs or consistent `escapeHtml()` + `data-*` event delegation.
2. **Harden `admin_dashboard/` Auth, RBAC, MFA & Data Integrity:** Enforce `aal2` in `App.jsx` & RLS `is_admin()`, call `supabase.auth.signOut()` on logout, wire invite-only registration (`admin_invitations`) and unify role enums (`support_admin`), add `SELECT own` RLS on `admin_user_roles`, remove fake Unsplash doc fallbacks & `'Completed'` settlement status bug, fix `EmailVerificationCallback` recovery redirect.
3. **Remediate Database Advisors & Storage Exposure:** Set `SET search_path = public, pg_temp` on the 5 remaining `SECURITY DEFINER` triggers; revoke `anon`/`authenticated` `EXECUTE` on `get_user_room_ids`; fix `user_public_profiles`/`booking_counterpart_contacts` `SECURITY DEFINER` views; audit/privately migrate `documents`/`profile-images` buckets and move `chat/` images to a private bucket; enforce file extension validation and `bucket_id` scoping in storage RLS.
4. **Fix Broken Student/Owner Workflows:** Fix Website vacancy query (`select('id, status')`), rent/bill payment argument order (`app.js:2079, 2289`), rent invoice state display (`line 4031`), password recovery completion, student booking cancel/exit buttons, owner room edit fields, and Flutter `My Room` fallback / `LeaseAgreementScreen` path comparison.

### P2 — Medium-Priority Improvements & Performance
1. **Fix `website/serve.js` Exposure & Headers:** Restrict `PUBLIC_DIR` to `website/public/` (stop serving `serve.js`, `.vercel/`, `test/`, `package.json`) and add `Content-Security-Policy`, `Strict-Transport-Security`, `Referrer-Policy`.
2. **Replace Unbounded Streams & N+1 Loops with Pagination:** Add `.range()` / `.limit()` across Flutter, Website, and Admin queries; eliminate per-row `FutureBuilder`/query loops; add DB composite indexes and optimize RLS policies with `(select auth.uid())`.
3. **Clean Up Client Code Quality & Storage Bloat:** Remove Base64 DB image fallbacks, replace external `api.qrserver.com` UPI leaks with local QR generation, add SRI hashes on CDN scripts, deduplicate `supabase-js` `<script>` in `website/index.html`, remove mock data fallbacks masking real errors, add `snapshot.hasError` UI.
4. **Upgrade CI/CD & Dependencies:** Add `admin_dashboard` build/audit and `test_phase4_2` to `.github/workflows/e2e.yml`; replace vulnerable `xlsx` (`fixAvailable: false`) and update `vite`/`mocha` dev dependencies; create real live-DB/E2E integration tests against a staging Supabase project.

### P3 — Low-Priority Optimizations
1. **Mobile Release Hygiene:** Configure Android release signing keystore, change `applicationId` from `com.example.campus_stay`, unify app title (`CampusStay` vs `RoomMate` in `main.dart:63`), align 8-char password complexity on password reset, and remove redundant `on_room_review_added` trigger on `room_reviews`.
2. **Remove Dead & Deprecated Code:** Delete unused `simulateGoogleLogin()`, duplicate `uploadDocumentFile` (`app.js:3007`), uncalled `Flutter` mock services (`AadhaarVerificationService`, etc.), and decommission legacy `supabase_backend/` / `firebase_backend/` directories if no longer used.

---

## 13. Final Scorecard (Evidence-Based Assessment)

*Because live authenticated penetration tests, `flutter analyze`, and live payment transactions were not executed (`NOT VERIFIED` in runtime), ratings reflect verified source & live-DB structural inspection rather than invented pass percentages.*

| Dimension | Rating / Verdict | Verified Evidence Basis |
|---|---|---|
| **Frontend Quality** | **Poor (Broken / Incomplete)** | 3 Dart compile errors verified in `flutter_app/`, simulated checkout UI, fake mock fallbacks (`owner_ramesh`, Unsplash KYC docs), broken Website vacancy & checkout arg-order callers, incomplete Website password recovery & student cancellation, hardcoded charts in Admin. |
| **Backend Quality (Edge Functions)** | **Fair Design, Critical Bugs** | Clean structure for atomic checkout reservation & webhook/refund leases in concept, undermined by pre-check invoice IDOR, missing ownership/amount checks, broken `x-razorpay-event-id` parsing, `refund.failed` bug, revoked-admin bug, broken bank upsert, and missing remote secrets. |
| **Database Architecture** | **Good Schema, Flawed Enforcement** | 38 well-normalized tables (paise precision, settlement items, double-entry ledger schema) all have RLS enabled — **but** undermined by legacy duplicate live policies, `INSERT Active` booking bypass, missing concurrent room lock, missing ledger tamper trigger, `Partially_Refunded` CHECK clash, and `SECURITY DEFINER` view/search_path alerts. |
| **Authentication Security** | **Weak / Bypassable** | Relies on Supabase Auth JWTs + `handle_new_user()`/`check_user_role_update()`, **but** Admin logout fails to call `signOut()`, MFA fails open to AAL1, `users` has fallback synthetic profiles bypassing `blocked` checks, and tokens sit in JS `localStorage`/`sessionStorage`. |
| **Authorization Security** | **Weak (Critical Gaps)** | `admin_user_roles` has 0 policies forcing fallback to `users.role`; `admin_dashboard` ignores role tiers; `bookings`/`rooms`/`room_reviews`/`owner_payment_accounts`/`payouts` allow privilege or state tampering via RLS gaps; `process-refund` ignores `is_active`; `send-email` allows any user. |
| **Payment Security** | **Critical Failure** | Missing remote Razorpay secrets; cross-booking substitution & IDOR in Edge Functions; broken webhook deduplication & failed-refund reversal; simulated mobile UI without SDK; direct self-reported UPI expense settlements; legacy `owner_payment_accounts` self-verification in live DB. |
| **API Security** | **Weak** | Wildcard CORS (`*`) across all 8 Edge Functions, zero rate limiting, raw DB/gateway errors returned to clients, unvalidated path parameter interpolation into Razorpay REST URLs (`verify-razorpay-payment:95`, `process-refund:122`), and `website/serve.js` serving source/test files. |
| **Storage Security** | **Weak (Drift & Policy Gaps)** | `verification-documents` and `lease-documents` have `public=false` + UID prefixes, **but** live legacy buckets `profile-images` & `documents` remain `public=true`, `chat/` uploads live in public `room-images`, `rooms/*` allows unisolated `[2] IS NULL`, leases leak across landlords, and zero extension checks exist. |
| **Performance** | **Poor at Scale** | Zero pagination across Flutter/Website/Admin; Flutter streams entire tables (`messages`, `chats`, `bookings`, `rooms`) client-side; multiple N+1 query loops; Base64 blobs stored in DB; 56 `auth_rls_initplan` & 96 duplicate-policy warnings in live DB advisors. |
| **Reliability** | **Low** | Flutter compile breaks, Website runtime `TypeError`s (empty booking CTA, offline `.in()`, missing `invoiceId` handling), Admin `Partially_Refunded`/`Completed` DB constraint errors, unconfigured secrets, masked error states, and no concurrency lock on room bookings. |
| **Production Readiness** | **NOT READY (FAIL)** | Multiple verified `CRITICAL` security and functional blockers prevent safe production use without full P0–P1 remediation and live staging E2E verification. |

---

*Audit completed cleanly in read-only mode. Awaiting your explicit approval before applying any code, configuration, or database fixes.*
