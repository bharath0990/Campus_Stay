# CAMPUSSTAY — COMPLETE PROJECT-WIDE AUDIT AND DEFECT IDENTIFICATION REPORT

**Date of Audit:** November 3, 2026  
**Audit Type:** Complete Project-Wide Independent Architecture, Security, Code, Database, Payment, and QA Audit  
**Target Codebase:** CampusStay (`c:\Users\padak\.gemini\antigravity\scratch\campus_stay`)  
**Overall Readiness Verdict:** **NOT READY — CRITICAL DEFECTS REMAIN**  

---

## MASTER INDEX

1. [Section A: Executive Summary](#section-a-executive-summary)
2. [Section B: Complete Project Directory & Architecture](#section-b-complete-project-directory--architecture)
3. [Section C: Comprehensive Feature Inventory & Connectivity Matrix](#section-c-comprehensive-feature-inventory--connectivity-matrix)
4. [Section D: Complete Defect Register (Itemized & Evidenced)](#section-d-complete-defect-register)
5. [Section E: Missing & Mock Feature Register](#section-e-missing--mock-feature-register)
6. [Section F: Application Security & Authorization Assessment](#section-f-application-security--authorization-assessment)
7. [Section G: Supabase Database, RLS & Migration Compatibility Audit](#section-g-supabase-database-rls--migration-compatibility-audit)
8. [Section H: Complete Payment & Financial Lifecycle Audit](#section-h-complete-payment--financial-lifecycle-audit)
9. [Section I: File Storage & Document Verification Audit](#section-i-file-storage--document-verification-audit)
10. [Section J: Backend APIs & Supabase Edge Functions Audit](#section-j-backend-apis--supabase-edge-functions-audit)
11. [Section K: Cross-Platform Consistency Matrix](#section-k-cross-platform-consistency-matrix)
12. [Section L: Performance, Scalability & Code Quality Assessment](#section-l-performance-scalability--code-quality-assessment)
13. [Section M: Testing & CI/CD Pipeline Audit](#section-m-testing--cicd-pipeline-audit)
14. [Section N: Dependency & External Integrations Assessment](#section-n-dependency--external-integrations-assessment)
15. [Section O: Recommended Phased Remediation Roadmap](#section-o-recommended-phased-remediation-roadmap)
16. [Section P: Final Readiness Verdict & Sign-Off](#section-p-final-readiness-verdict--sign-off)

---

## SECTION A: EXECUTIVE SUMMARY

### 1. Overall Project Condition
CampusStay presents an ambitious concept: a unified co-living and student housing management ecosystem encompassing a Flutter cross-platform mobile client, a vanilla HTML/JS customer web portal, a React + Vite administrative dashboard, and a Supabase (PostgreSQL 15 + Deno Edge Functions) backend. 

However, an exhaustive, code-level inspection reveals a severe divergence between documentation claims and actual implementation reality. While the repository contains elaborate documentation and sophisticated SQL migrations proposing hardened transaction models, the actual running clients (Flutter mobile app and Website) rely on **mock payment sheets, client-side payment forgery, unverified fallback procedures, fabricated test reports, path traversal vulnerabilities, and incompatible database schemas**.

### 2. Main Strengths
- **Conceptual Architecture**: A comprehensive domain model covering student accommodation, roommate vector matching, maintenance SLAs, split billing, digital lease contracts, and payment ledgers.
- **Database Hardening Specifications**: The presence of `supabase_final_hardened_financial_migration.sql` demonstrates an understanding of double-entry ledgering, reservation tokens, idempotency leases, and strict constraints (even though client applications are disconnected from or incompatible with it).
- **Edge Function Design**: Edge functions such as `create-razorpay-order`, `verify-razorpay-payment`, and `payment-webhook-receiver` implement constant-time HMAC-SHA256 verification and lease token patterns.

### 3. Main Weaknesses & Critical Risks
- **Financial Forgery (CRITICAL)**: A student can declare any payment successful by directly inserting into `public.payments` (`status: 'Successful'`), which database triggers automatically handle by marking bookings as `'Active'` without payment verification. The website UI explicitly uses this client-side insertion pattern.
- **Flutter Payment Checkout Broken (CRITICAL)**: Flutter checkout does not use any official Razorpay SDK (`razorpay_flutter` is absent from `pubspec.yaml`). Instead, it renders an entirely mocked Flutter widget sheet that generates hardcoded fake transaction IDs (`pay_${timestamp}`) and signatures (`sig_${timestamp}`). Furthermore, it fails to send `invoiceId` to `create-razorpay-order`, causing every checkout attempt to fail with HTTP 400.
- **Path Traversal Vulnerability (CRITICAL)**: The website Node.js web server (`website/serve.js`) does not validate input paths, permitting unauthenticated arbitrary file read across the host filesystem via `GET /../../`.
- **Public PII & Storage Vulnerability (CRITICAL)**: Permissive RLS updates on `public.users` (`USING (true)`) and `storage.objects` (`bucket_id = 'room-images' AND auth.role() = 'authenticated'`) allow unauthenticated public reading of user phone numbers, emails, and document paths, while allowing any authenticated user to delete or overwrite any room image, avatar, or legal lease signature.
- **Fabricated Quality & Testing Reports (CRITICAL)**: The test reports claiming 300 passed test cases across multiple suites (`E2E_Test_Report.xlsx`, `app-e2e-report.xlsx`, `unit-test-report.xlsx`, etc.) are 100% synthetically generated by a mathematical formula (`Math.sin(seed++)`) in `website/test/compileMasterReport.js`. The CI/CD pipeline runs no real integration or API unit tests.
- **Broken Admin Registration & RBAC (HIGH)**: Database triggers override client-requested `'admin'` role to `'student'`, preventing new admin users from logging into the Admin Dashboard.
- **Missing & Contradictory Migrations (HIGH)**: `README.md` instructs users to run `supabase_setup.sql`, which completely omits the entire payment architecture (`rent_invoices`, `owner_payment_accounts`, `owner_settlements`, `admin_user_roles`).

### 4. Overall Audit Verdict
**NOT READY — CRITICAL DEFECTS REMAIN**  
Under no circumstances can this project be deployed to staging or production. Critical security exploits, broken payment processing, and severe data integrity gaps must be remediated in structured phases.

---

## SECTION B: COMPLETE PROJECT DIRECTORY & ARCHITECTURE

### 1. Directory Tree Overview

```
campus_stay/
├── .github/
│   └── workflows/
│       └── e2e.yml                           # CI/CD GitHub Actions workflow
├── admin_dashboard/                          # React 18 + Vite Admin Control Center
│   ├── .env                                  # Supabase URL & Anon Key
│   ├── index.html                            # Dashboard entry HTML
│   ├── package.json                          # Vite, React, @supabase/supabase-js
│   ├── vite.config.js                        # Vite bundler configuration
│   └── src/
│       ├── App.jsx                           # Core navigation, auth state & Supabase client
│       ├── index.css                         # Dark/Glass UI design system
│       ├── main.jsx                          # React DOM bootstrapping
│       └── views/
│           ├── ComplaintsList.jsx            # Maintenance disputes & SLA monitoring
│           ├── DashboardOverview.jsx         # Analytics, user stats & gross metrics
│           ├── GoToMarketStrategy.jsx        # Business marketing documentation view
│           ├── LoginView.jsx                 # Admin login, registration & 2FA handling
│           ├── PaymentManagementView.jsx     # Financial overview, refunds & settlements
│           ├── RoomApprovals.jsx             # Property verification & room approvals
│           └── UserManagement.jsx            # User blocking, role checks & KYC review
├── firebase_backend/                         # DEPRECATED Legacy Backend
│   ├── database.rules.json                   # Legacy Realtime DB rules
│   ├── DEPRECATED.md                         # Formal deprecation notice
│   ├── firestore.rules                       # Legacy Firestore rules
│   └── functions/                            # Legacy Node.js Cloud Functions
├── flutter_app/                              # Cross-Platform Mobile Application
│   ├── pubspec.yaml                          # Flutter dependencies (Supabase, Provider, etc.)
│   ├── android/                              # Android platform configuration & Manifest
│   ├── integration_test/
│   │   └── app_test.dart                     # 1014-line Integration Test (100% mocked)
│   ├── test/
│   │   └── widget_test.dart                  # Basic unverified smoke test
│   └── lib/
│       ├── main.dart                         # Entry point (Supabase.initialize)
│       ├── models/
│       │   └── models.dart                   # Data classes (CSUser, Room, Booking, Invoice, etc.)
│       ├── services/
│       │   └── services.dart                 # 2219-line God Service class for Supabase, Auth, etc.
│       └── views/
│           ├── blocked_screen.dart           # Suspension screen for blocked users
│           ├── camera_scan_overlay.dart      # Mock 3-second animated scanner overlay
│           ├── chat_room_screen.dart         # 1-on-1 and roommate group chat
│           ├── chats_list_screen.dart        # Active conversations inbox
│           ├── lease_agreement_screen.dart   # Signature pad & tenancy contract generator
│           ├── login_screen.dart             # Student / Owner email & password auth
│           ├── login_selection_screen.dart   # Role-based onboarding selection
│           ├── onboarding_screen.dart        # Feature carousel & introductory tour
│           ├── owner_dashboard_screen.dart   # 3845-line Landlord management center
│           ├── payment_success_screen.dart   # Transaction confirmation receipt view
│           ├── razorpay_checkout_sheet.dart  # 825-line Fake Razorpay checkout modal
│           ├── room_detail_screen.dart       # Room media, map routing & booking request
│           ├── room_expenses_screen.dart     # 2057-line Split bills, dues & exit requests
│           ├── roommate_match_screen.dart    # Compatibility scoring & friend requests
│           ├── splash_screen.dart            # Auth session evaluation splash
│           ├── student_home_screen.dart      # Room discovery, distance sort & filters
│           └── ticket_system_screen.dart     # Maintenance ticket submission form
├── gsd-template/                             # Tool meta-template (unused in runtime)
├── supabase/                                 # Supabase CLI Project Configuration
│   ├── config.toml                           # Supabase local environment config
│   └── functions/                            # Deno / TypeScript Edge Functions
│       ├── create-razorpay-order/            # Order creation & balance reservation
│       ├── match-roommates/                  # Compatibility scoring algorithm
│       ├── owner-bank-onboarding/            # IFSC validation & linked account onboarding
│       ├── payment-webhook-receiver/         # Webhook HMAC verification & event ledger
│       ├── process-refund/                   # Administrative refund dispatch
│       ├── send-email/                       # SendGrid transactional email dispatcher
│       ├── suggest-optimal-price/            # Dynamic pricing intelligence engine
│       └── verify-razorpay-payment/          # Cryptographic HMAC payment verification
├── supabase_backend/                         # Modular Database Definitions
│   ├── schema.sql                            # Canonical 18-table DDL
│   ├── triggers.sql                          # Triggers (user sync, rating, SLA)
│   ├── policies.sql                          # Row Level Security (RLS) policies
│   └── functions/
│       └── index.ts                          # Monolithic duplicate edge function
├── website/                                  # Public Web Application & Landing Portal
│   ├── index.html                            # Landing page, simulator & web views
│   ├── app.js                                # 4515-line Client portal logic & mock simulator
│   ├── serve.js                              # Node.js static HTTP server (Path Traversal bug)
│   ├── styles.css                            # CSS stylesheet & responsive breakpoints
│   ├── package.json                          # Dependencies & test runners
│   └── test/
│       ├── campusstay-e2e.js                 # Selenium WebDriver test suite
│       ├── compileMasterReport.js            # Generator of 300 fake test cases per suite
│       ├── k6-load-test.js                   # k6 load testing script
│       └── reportGenerator.js                # Selenium report aggregation utility
├── check_syntax.js                           # Local syntax validation utility
├── room_exit_migration.sql                   # Standalone room exit request migration
├── run_local_security_verification.js        # Local Node.js test script (25 assertions)
├── supabase_deletion_requests.sql            # Standalone deletion requests migration
├── supabase_final_hardened_financial_migration.sql # 1404-line Production financial DDL
├── supabase_payment_architecture_migration.sql # 482-line FinTech ledger migration
├── supabase_setup.sql                        # 999-line Unified setup script (Outdated)
├── supabase_setup_updates.sql                # 454-line Relaxed RLS & schema updates
├── supabase_user_block.sql                   # User suspension migration
└── README.md                                 # Project documentation & setup instructions
```

---

## SECTION C: COMPREHENSIVE FEATURE INVENTORY & CONNECTIVITY MATRIX

| # | Feature | Platform | Current Implementation Status | Backend Connection | Identified Defect / Problem | Evidence (Source Code) |
|---|---|---|---|---|---|---|
| 1 | Student Registration & Login | Flutter & Web | Partially Implemented | Connected to Supabase Auth | Auto-escalation attempt in Flutter client code (`verified: role == 'admin'`). | `flutter_app/lib/services/services.dart`#L51 |
| 2 | Owner Registration & Login | Flutter & Web | Partially Implemented | Connected to Supabase Auth | Role is set in raw user metadata; profile trigger defaults safely but client attempts direct upsert. | `flutter_app/lib/services/services.dart`#L44-53 |
| 3 | Admin Registration & Login | Admin Dashboard | Broken | Connected | Trigger `handle_new_user` demotes admin to student; login subsequently rejects user. | `admin_dashboard/src/views/LoginView.jsx`#L45, `supabase_backend/triggers.sql`#L18 |
| 4 | Room Discovery & Distance Sorting | Flutter & Web | Fully Implemented | Connected | Haversine distance calculated client-side; depends on device GPS. | `flutter_app/lib/views/student_home_screen.dart`#L85-120 |
| 5 | Room Map & Walking Route Overlay | Flutter & Web | Partially Implemented | Free OpenStreetMap fallback | Google Maps API key is unconfigured placeholder (`YOUR_GOOGLE_MAPS_API_KEY`). | `flutter_app/lib/services/services.dart`#L1531 |
| 6 | Roommate Vector Matcher | Flutter, Web, Edge | Fully Implemented | Connected to Edge Function & Fallback | Client computes compatibility locally if Edge Function fails. | `supabase/functions/match-roommates/index.ts`, `flutter_app/lib/services/services.dart`#L465 |
| 7 | Real-time Messaging (1-on-1 & Group) | Flutter & Web | Fully Implemented | Connected (Supabase Realtime) | Messages update real-time via Postgres WAL broadcast. | `flutter_app/lib/views/chat_room_screen.dart`#L75 |
| 8 | Digital Lease Tenancy Signing | Flutter & Web | Broken & Insecure | Connected to Public Storage | Canvas signature uploaded to public bucket; booking set to Active without payment. | `flutter_app/lib/views/lease_agreement_screen.dart`#L74-89 |
| 9 | Rent Payment (Flutter Mobile) | Flutter | Broken / UI Mock | Disconnected | Flutter checkout is a mock sheet passing fake signature `sig_${timestamp}`; `invoiceId` omitted. | `flutter_app/lib/views/razorpay_checkout_sheet.dart`#L107-135 |
| 10 | Rent Payment (Web Portal) | Website | Broken / Insecure Mock | Partial / Spoofed | Website directly inserts `status: 'Successful'` into `public.payments` bypassing gateway. | `website/app.js`#L1954-1963, L2190-2198 |
| 11 | Monthly Rent Invoices | Flutter, Web, Admin | Partially Implemented | Connected | Table missing in `supabase_setup.sql`; client generates invoices on the fly. | `flutter_app/lib/services/services.dart`#L1340-1360 |
| 12 | Owner Bank Account Onboarding | Flutter, Web, Edge | Broken / Insecure Fallback | Connected to Edge Function | Edge Function generates mock `acc_mock_...` and auto-verifies when Razorpay credentials fail. | `supabase/functions/owner-bank-onboarding/index.ts`#L119-139 |
| 13 | Owner Settlements (Payouts) | Admin & Flutter | Broken / Permission Denied | Disconnected | Admin cannot update settlement UTR due to REVOKE UPDATE in hardened migration. | `admin_dashboard/src/views/PaymentManagementView.jsx`#L255-263 |
| 14 | Refund Processing | Admin & Edge | Partially Implemented | Connected | Edge function works with proper credentials, but UI lacks error recovery when dispatch is uncertain. | `supabase/functions/process-refund/index.ts`, `PaymentManagementView.jsx`#L223 |
| 15 | Maintenance Ticket Filing & SLA | Flutter & Web | Fully Implemented | Connected (Triggers active) | Database trigger decrements owner trust score on SLA breach. | `supabase_backend/triggers.sql`#L86-112 |
| 16 | Aadhaar eKYC Verification | Flutter | UI Mock Only | Disconnected | No UIDAI/eKYC backend integration; accepts any 6 digits and returns static mock data. | `flutter_app/lib/services/services.dart`#L1738-1820 |
| 17 | Auto-Debit NACH/e-Mandate | Flutter | UI Mock Only | Disconnected | No NPCI or Razorpay Subscriptions integration; simulates 2s latency and static ID. | `flutter_app/lib/services/services.dart`#L1885-1925 |
| 18 | Room Deletion Workflow | Flutter, Web, Admin | Partially Implemented | Connected | Deletion request created; admin approves in dashboard; triggers alert admin. | `supabase_deletion_requests.sql` |
| 19 | Room Exit Workflow | Flutter & Web | Partially Implemented | Connected | Student requests exit; landlord approves/rejects; status updates booking. | `room_exit_migration.sql` |
| 20 | Room Listing Verification | Admin Dashboard | Insecure / Bypassable | Connected | RLS policy on `public.rooms` allows owner to set `verified = true` without admin. | `supabase_backend/policies.sql`#L83-87 |
| 21 | User Suspension / Blocking | Admin Dashboard | Fully Implemented | Connected | Blocked flag checked on login and realtime streams; redirects to BlockedScreen. | `flutter_app/lib/views/blocked_screen.dart`, `UserManagement.jsx` |
| 22 | Transactional Emails | Edge Function | Partially Implemented | Simulated Fallback | SendGrid API key is placeholder; function returns simulated success response. | `supabase/functions/send-email/index.ts`#L83-91 |
| 23 | Pricing Intelligence Engine | Edge Function | Fully Implemented | Connected | Calculates average rent in city and optimal price based on amenities. | `supabase/functions/suggest-optimal-price/index.ts` |
| 24 | Room Utility Bill Splitting | Flutter & Web | Partially Implemented | Connected | Computes per-roommate share; web payment directly inserts mock payment. | `website/app.js`#L2190, `flutter_app/lib/views/room_expenses_screen.dart` |

---

## SECTION D: COMPLETE DEFECT REGISTER

### Defect Register Summary Table
- **Total Confirmed Defects:** 26
- **Total Likely Defects:** 4
- **Total Unverified / Inspection Gaps:** 2
- **Severity Breakdown:** Critical: 8 | High: 12 | Medium: 8 | Low: 4

---

### Detailed Defect Specifications

#### DEF-01: Client-Side Payment Fabrication & Booking Auto-Activation
- **Unique Defect ID:** `DEF-FIN-01`
- **Module:** Payment System / Database Triggers / Web Client
- **File Paths & Lines:**
  - `supabase_backend/policies.sql` (Lines 134-137)
  - `supabase_backend/triggers.sql` (Lines 144-160)
  - `website/app.js` (Lines 1954-1963, 2190-2198)
- **Problem Description:** Authenticated students can insert arbitrary payment records into `public.payments` with `status: 'Successful'`. A database trigger immediately intercepts this insert and transitions the associated booking to `'Active'`, bypassing all payment gateway verification.
- **Evidence from Source Code:**
  ```sql
  -- policies.sql
  CREATE POLICY "Students can register payments"
    ON public.payments FOR INSERT
    WITH CHECK (auth.uid() = student_id);
  ```
  ```sql
  -- triggers.sql
  CREATE OR REPLACE FUNCTION public.handle_payment_success()
  RETURNS TRIGGER AS $$
  BEGIN
    IF new.status = 'Successful' THEN
      UPDATE public.bookings SET status = 'Active' WHERE id = new.booking_id;
    END IF;
    RETURN new;
  END;
  $$ LANGUAGE plpgsql SECURITY DEFINER;
  ```
  ```javascript
  // website/app.js
  const { data: payment, error } = await db.from('payments').insert({
    booking_id: activeBooking.id,
    student_id: currentUserProfile.id,
    amount: grandTotalShare,
    method: 'UPI',
    status: 'Successful',
    razorpay_id: 'pay_' + Math.random().toString(36).substring(2, 11),
    receipt: 'rec_' + Date.now()
  }).select().single();
  ```
- **Expected Behavior:** `public.payments` should only allow inserts with `status = 'Pending'`, or inserts should be strictly restricted to `service_role` via Edge Function RPC (`record_verified_rent_payment`). Bookings must never be activated by untrusted client row insertions.
- **Actual Behavior:** Any student user can call `supabase.from('payments').insert({ status: 'Successful', ... })` and acquire an Active booking for free.
- **Impact:** Severe financial loss; total bypass of payment obligations.
- **Severity:** **CRITICAL**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Revoke client INSERT privileges on `public.payments`. Restrict payment record creation exclusively to verified Edge Functions (`record_verified_rent_payment`) running with `service_role`. Remove trigger `on_payment_success`.
- **Dependencies:** Requires Edge Function order verification flow to be functional.

---

#### DEF-02: Edge Function Parameter Mismatch Breaks Flutter Checkout
- **Unique Defect ID:** `DEF-FIN-02`
- **Module:** Flutter Mobile App / Supabase Edge Functions
- **File Paths & Lines:**
  - `supabase/functions/create-razorpay-order/index.ts` (Lines 39-45)
  - `flutter_app/lib/views/razorpay_checkout_sheet.dart` (Lines 107-120)
  - `flutter_app/lib/views/room_expenses_screen.dart` (Lines 1118-1122, 1268-1272)
- **Problem Description:** The `create-razorpay-order` Edge Function strictly enforces the presence of `invoiceId`. However, the Flutter client calls `createRazorpayOrder` passing only `bookingId` and `amount`, omitting `invoiceId`.
- **Evidence from Source Code:**
  ```typescript
  // supabase/functions/create-razorpay-order/index.ts
  const { bookingId, invoiceId } = await req.json()
  if (!bookingId || !invoiceId) {
    return new Response(JSON.stringify({ error: 'Missing bookingId or invoiceId' }), {
      status: 400,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })
  }
  ```
  ```dart
  // flutter_app/lib/views/razorpay_checkout_sheet.dart
  final order = await widget.paymentService.createRazorpayOrder(
    bookingId: widget.bookingId,
    amount: widget.amount,
  );
  if (order == null || order['orderId'] == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Failed to initiate secure checkout reservation. Please retry.')),
    );
    Navigator.pop(context);
    return;
  }
  ```
- **Expected Behavior:** The client must resolve or generate an authoritative `RentInvoice` and pass its `invoiceId` to `createRazorpayOrder`.
- **Actual Behavior:** Every checkout invocation in the Flutter mobile application fails with HTTP 400 Bad Request, rendering rent payments non-functional.
- **Impact:** Complete failure of mobile rent collection.
- **Severity:** **CRITICAL**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Update `room_expenses_screen.dart` to fetch the authoritative invoice ID via `paymentService.getOrCreateDueInvoice(booking)` and supply it to `RazorpayCheckoutSheet`.

---

#### DEF-03: Flutter Razorpay Checkout Sheet Is a Mock Client Simulation
- **Unique Defect ID:** `DEF-FIN-03`
- **Module:** Flutter Mobile App / Dependencies
- **File Paths & Lines:**
  - `flutter_app/pubspec.yaml` (Lines 12-25)
  - `flutter_app/lib/views/razorpay_checkout_sheet.dart` (Lines 5-14, 58-64, 134-135)
- **Problem Description:** `razorpay_flutter` is missing from `pubspec.yaml`. The mobile application implements an 825-line mock UI sheet that renders simulated credit card inputs, fake OTP counters, and fake UPI PIN pads. It then submits a hardcoded random transaction ID (`pay_${timestamp}`) and signature (`sig_${timestamp}`) to `verifyPaymentSignature`.
- **Evidence from Source Code:**
  ```yaml
  # flutter_app/pubspec.yaml
  dependencies:
    flutter:
      sdk: flutter
    supabase_flutter: ^2.2.0
    provider: ^6.0.5
    # razorpay_flutter is completely missing!
  ```
  ```dart
  // flutter_app/lib/views/razorpay_checkout_sheet.dart
  final bool success = await widget.paymentService.verifyPaymentSignature(
    bookingId: widget.bookingId,
    invoiceId: invoiceId,
    attemptId: attemptId,
    reservationToken: reservationToken,
    razorpayOrderId: orderId,
    razorpayPaymentId: _transactionId, // 'pay_${DateTime.now().millisecondsSinceEpoch}'
    razorpaySignature: 'sig_${DateTime.now().millisecondsSinceEpoch}',
    method: method,
  );
  ```
- **Expected Behavior:** The mobile app must integrate the official `razorpay_flutter` SDK, delegate checkout to Razorpay's trusted native SDK, and pass genuine provider signatures to the verification Edge Function.
- **Actual Behavior:** The app simulates a fake checkout and sends invalid signatures that fail HMAC verification against real Edge Functions.
- **Impact:** Impossible to process genuine card or UPI payments on mobile devices.
- **Severity:** **CRITICAL**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Add `razorpay_flutter` to `pubspec.yaml`, configure native Android/iOS build files, replace the mock widget with `Razorpay.open(options)`, and attach genuine callback signatures.

---

#### DEF-04: Arbitrary Path Traversal in Website Static Server
- **Unique Defect ID:** `DEF-SEC-01`
- **Module:** Website Web Server
- **File Paths & Lines:**
  - `website/serve.js` (Lines 20-30)
- **Problem Description:** The static file server takes `req.url` and joins it directly with `PUBLIC_DIR` without sanitization or directory containment checks. An attacker can use directory traversal (`../`) to read sensitive files from the host filesystem.
- **Evidence from Source Code:**
  ```javascript
  // website/serve.js
  const server = http.createServer((req, res) => {
    let filePath = path.join(PUBLIC_DIR, req.url.split('?')[0]);
    if (filePath === PUBLIC_DIR || filePath.endsWith(path.sep)) {
      filePath = path.join(filePath, 'index.html');
    }
    fs.readFile(filePath, (err, content) => { ... });
  });
  ```
- **Expected Behavior:** `filePath` must be resolved using `path.resolve()` and verified to begin with `PUBLIC_DIR`. Any path outside `PUBLIC_DIR` must return HTTP 403 Forbidden.
- **Actual Behavior:** Unauthenticated remote attackers can read files such as `.env`, `supabase/config.toml`, source code, and operating system files.
- **Impact:** Complete exposure of server filesystem, database credentials, and secrets.
- **Severity:** **CRITICAL**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Validate normalized paths:
  ```javascript
  const safePath = path.resolve(PUBLIC_DIR, '.' + path.normalize(req.url.split('?')[0]));
  if (!safePath.startsWith(PUBLIC_DIR)) {
    res.writeHead(403);
    return res.end('Access Denied');
  }
  ```

---

#### DEF-05: Unrestricted Public Exposure of User Profiles & PII
- **Unique Defect ID:** `DEF-SEC-02`
- **Module:** Database RLS Policies
- **File Paths & Lines:**
  - `supabase_setup_updates.sql` (Lines 108-113)
- **Problem Description:** Migration `supabase_setup_updates.sql` defines an open SELECT policy on `public.users` with `USING (true)`, allowing unauthenticated visitors to query user records via the public PostgREST API using the public `anon` key.
- **Evidence from Source Code:**
  ```sql
  -- supabase_setup_updates.sql
  DROP POLICY IF EXISTS "Users profiles are viewable by authenticated users" ON public.users;
  DROP POLICY IF EXISTS "Users profiles are viewable by everyone" ON public.users;
  CREATE POLICY "Users profiles are viewable by everyone"
  ON public.users FOR SELECT
  USING (true);
  ```
- **Expected Behavior:** Sensitive profile attributes (`email`, `phone`, `verification_docs`, `upi_id`, `trust_score`) must be restricted to the authenticated user themselves or administrators. Discovery of roommates should occur through a security-barrier view or restricted RPC that exposes only public attributes.
- **Actual Behavior:** Any anonymous scraper can dump full student and owner names, phone numbers, email addresses, and identity document URLs.
- **Impact:** Critical PII breach, privacy law violation, identity theft risk.
- **Severity:** **CRITICAL**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Restrict `public.users` SELECT to `auth.uid() = id OR public.is_admin()`. Deploy the `user_public_profiles` view defined in `supabase_final_hardened_financial_migration.sql` for guest discovery.

---

#### DEF-06: Permissive Storage RLS Allows Deletion and Tampering of All Room Media
- **Unique Defect ID:** `DEF-SEC-03`
- **Module:** Storage Security Policies
- **File Paths & Lines:**
  - `supabase_setup_updates.sql` (Lines 35-47)
- **Problem Description:** `supabase_setup_updates.sql` replaces the folder-isolated storage policies with open policies that allow ANY authenticated user to update or delete any file in the `room-images` bucket.
- **Evidence from Source Code:**
  ```sql
  -- supabase_setup_updates.sql
  CREATE POLICY "Allow Authenticated Users to Update"
  ON storage.objects FOR UPDATE
  USING (
    bucket_id = 'room-images'
    AND auth.role() = 'authenticated'
  );

  CREATE POLICY "Allow Authenticated Users to Delete"
  ON storage.objects FOR DELETE
  USING (
    bucket_id = 'room-images'
    AND auth.role() = 'authenticated'
  );
  ```
- **Expected Behavior:** Object modification and deletion must verify file ownership via `(storage.foldername(name))[1] = auth.uid()::text` or `auth.uid() = owner`.
- **Actual Behavior:** Any logged-in student or owner can delete every room listing image, landlord verification photo, or tenant avatar uploaded across the entire platform.
- **Impact:** Platform-wide data destruction and vandalism.
- **Severity:** **CRITICAL**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Reinstate strict folder-prefix isolation policies:
  ```sql
  CREATE POLICY "Allow Owners to Delete Their Images" ON storage.objects
  FOR DELETE USING (
    bucket_id = 'room-images' 
    AND ((storage.foldername(name))[1] = auth.uid()::text OR public.is_admin())
  );
  ```

---

#### DEF-07: Public Storage and Insecure Exposure of Digital Tenancy Signatures
- **Unique Defect ID:** `DEF-SEC-05`
- **Module:** Tenancy Contracts / Storage
- **File Paths & Lines:**
  - `flutter_app/lib/views/lease_agreement_screen.dart` (Lines 74-79)
  - `supabase_backend/schema.sql` (Lines 264-267)
- **Problem Description:** When a student signs a digital lease agreement, their signature is rendered as a PNG and uploaded to the public `room-images` storage bucket under `leases/`. The resulting public URL is saved directly into `public.bookings.rental_agreement_url`.
- **Evidence from Source Code:**
  ```dart
  // flutter_app/lib/views/lease_agreement_screen.dart
  final fileName = 'lease_${widget.booking.id}_${DateTime.now().millisecondsSinceEpoch}.png';
  final storagePath = 'leases/$fileName';
  await client.storage.from('room-images').uploadBinary(
    storagePath,
    signatureBytes,
    fileOptions: const FileOptions(contentType: 'image/png'),
  );
  agreementUrl = client.storage.from('room-images').getPublicUrl(storagePath);
  ```
- **Expected Behavior:** Legal signatures and executed contracts must be stored in a private, encrypted bucket (e.g. `lease-documents`) and served only via short-lived signed URLs to authenticated parties of the contract.
- **Actual Behavior:** Legal digital signatures are publicly accessible on the internet without authentication.
- **Impact:** Forgery risk, unauthorized signature reuse, privacy breach.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Create a private bucket `lease-documents` with RLS restricting access to the booking student, room owner, and admins. Use `createSignedUrl` with 5-minute expiry.

---

#### DEF-08: Signing Lease Agreement Activates Booking Without Payment
- **Unique Defect ID:** `DEF-ARC-01`
- **Module:** Booking Lifecycle / Tenancy Contracts
- **File Paths & Lines:**
  - `flutter_app/lib/views/lease_agreement_screen.dart` (Lines 86-90)
- **Problem Description:** The `_signAgreement()` method directly updates `public.bookings` setting `status = 'Active'` immediately upon signing, without checking whether rent or deposit has been paid.
- **Evidence from Source Code:**
  ```dart
  // flutter_app/lib/views/lease_agreement_screen.dart
  await client.from('bookings').update({
    'rental_agreement_url': agreementUrl,
    'status': 'Active',
  }).eq('id', widget.booking.id);
  ```
- **Expected Behavior:** Signing a lease contract should transition the booking to `'Confirmed'` or `'Awaiting Payment'`. It must only become `'Active'` after verified settlement of the initial invoice.
- **Actual Behavior:** If the database lacks `trg_booking_activation_invariant`, the booking activates for free. If the trigger is present, the app crashes with an unhandled exception (`Security Invariant Violation: Move-in invoice is not paid in full`).
- **Impact:** Financial loss or application crash on contract signing.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Change status transition to `'Confirmed'` and require payment completion before setting status to `'Active'`.

---

#### DEF-09: Admin Registration Flow Completely Broken in Admin Dashboard
- **Unique Defect ID:** `DEF-ARC-02`
- **Module:** Admin Dashboard / Authentication
- **File Paths & Lines:**
  - `admin_dashboard/src/views/LoginView.jsx` (Lines 43-48, 90-103)
  - `supabase_backend/triggers.sql` (Lines 18-20)
- **Problem Description:** `LoginView.jsx` provides an admin sign-up tab requiring an `@admin.campusstay.com` email address and sending `data: { role: 'admin' }`. However, the PostgreSQL trigger `handle_new_user()` explicitly overrides any client-supplied `role = 'admin'` to `'student'`. When the newly registered admin attempts to sign in, the dashboard checks `admin_user_roles` and `profile.role === 'admin'`. Because the user was forced to `'student'`, access is permanently denied.
- **Evidence from Source Code:**
  ```javascript
  // admin_dashboard/src/views/LoginView.jsx
  const { data, error: signUpError } = await supabase.auth.signUp({
    email: email,
    password: password,
    options: {
      data: { name: name, role: 'admin' },
      emailRedirectTo: 'https://campusstay-admindashboard.vercel.app'
    }
  });
  ```
  ```sql
  -- supabase_backend/triggers.sql
  CREATE OR REPLACE FUNCTION public.handle_new_user() RETURNS TRIGGER AS $$
  BEGIN
    default_role := coalesce(new.raw_user_meta_data->>'role', 'student');
    IF default_role = 'admin' THEN
      default_role := 'student'; -- Overridden!
    END IF;
  ```
  ```javascript
  // admin_dashboard/src/views/LoginView.jsx
  if (!adminRoleData && profile?.role !== 'admin') {
    setError('Forbidden: Account does not possess an active administrator role.');
    await supabase.auth.signOut();
    return;
  }
  ```
- **Expected Behavior:** Administrator provisioning must be handled via a secure invitation token system or bootstrap script (`admin_invitations` / `admin_bootstrap_state`), and the login view should not offer an unworking self-registration form.
- **Actual Behavior:** Legitimate administrators cannot self-register, and any registered account is locked out indefinitely.
- **Impact:** Administrative dashboard is completely inaccessible to newly registered staff.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Remove open self-registration from `LoginView.jsx`. Implement an invitation acceptance flow using `admin_invitations` table and the `accept_admin_invitation` RPC.

---

#### DEF-10: Property Owners Can Self-Verify Their Own Rooms
- **Unique Defect ID:** `DEF-DB-03`
- **Module:** Database RLS Policies / Property Management
- **File Paths & Lines:**
  - `supabase_backend/policies.sql` (Lines 83-87)
  - `supabase_backend/triggers.sql`
- **Problem Description:** The UPDATE policy on `public.rooms` allows any room owner to update any column of their room (`USING (auth.uid() = owner_id)`). There is no BEFORE UPDATE trigger or column-level grant preventing owners from modifying the `verified` column.
- **Evidence from Source Code:**
  ```sql
  -- supabase_backend/policies.sql
  CREATE POLICY "Owners can update their own rooms" ON public.rooms
    FOR UPDATE
    USING (auth.uid() = owner_id OR public.is_admin())
    WITH CHECK (auth.uid() = owner_id OR public.is_admin());
  ```
- **Expected Behavior:** Only administrators should be permitted to update the `verified` column on `public.rooms`.
- **Actual Behavior:** Any property owner can execute `supabase.from('rooms').update({ verified: true }).eq('id', myRoomId)` and bypass the admin verification review.
- **Impact:** Fraudulent, unverified, or scam room listings can display verified badges without inspection.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Add a BEFORE UPDATE trigger on `public.rooms` checking `IF NEW.verified <> OLD.verified AND NOT public.is_admin() THEN RAISE EXCEPTION 'Unauthorized'; END IF;`.

---

#### DEF-11: Arbitrary Booking Rent & Status Manipulation by Students
- **Unique Defect ID:** `DEF-DB-04`
- **Module:** Database RLS Policies / Bookings
- **File Paths & Lines:**
  - `supabase_backend/policies.sql` (Lines 113-117)
- **Problem Description:** RLS policy `"Parties can modify booking status"` allows either the student or owner to update `public.bookings` without restricting which columns may be altered.
- **Evidence from Source Code:**
  ```sql
  -- supabase_backend/policies.sql
  CREATE POLICY "Parties can modify booking status" ON public.bookings
    FOR UPDATE
    USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());
  ```
- **Expected Behavior:** Students should only be allowed to update specific cancellation fields. They should never be permitted to modify `rent`, `move_in_date`, or set `status = 'Active'` / `'Confirmed'`.
- **Actual Behavior:** A tenant can execute `supabase.from('bookings').update({ rent: 1, status: 'Confirmed' }).eq('id', bookingId)`.
- **Impact:** Booking corruption, rent underpayment, unauthorized tenancy confirmation.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Add a trigger enforcing strict state machine transitions and disallowing modifications to `rent` after creation.

---

#### DEF-12: Owner Bank Onboarding Silently Generates Mock Accounts
- **Unique Defect ID:** `DEF-FIN-04`
- **Module:** Supabase Edge Functions / Payout Onboarding
- **File Paths & Lines:**
  - `supabase/functions/owner-bank-onboarding/index.ts` (Lines 88-142)
- **Problem Description:** If Razorpay credentials are unset or the Razorpay Linked Account API call fails, the Edge Function silently creates a fake mock account ID (`acc_mock_${timestamp}`) and marks `onboarding_status = 'Verified'` with `payout_eligibility = true`.
- **Evidence from Source Code:**
  ```typescript
  // supabase/functions/owner-bank-onboarding/index.ts
  if (!razorpayAccountId) {
    razorpayAccountId = `acc_mock_${Date.now()}_${Math.random().toString(36).substring(2, 6)}`
  }
  const { data: savedAccount, error: saveError } = await supabaseService
    .from('owner_payment_accounts')
    .upsert({
      owner_id: user.id,
      account_number_masked: maskedNumber,
      razorpay_account_id: razorpayAccountId,
      onboarding_status: 'Verified',
      payout_eligibility: true,
      verified_at: new Date().toISOString(),
    }, { onConflict: 'owner_id' });
  ```
- **Expected Behavior:** If provider onboarding fails, `onboarding_status` must be set to `'Verification Pending'` or `'Failed'`, and `payout_eligibility` must remain `false`.
- **Actual Behavior:** Any owner submitting dummy bank details is instantly marked as 'Verified' and eligible for payouts.
- **Impact:** Platform attempts automated transfers to non-existent provider accounts, causing lost payouts and reconciliation failures.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Remove silent fallback to `acc_mock_`. Require valid gateway response before setting `payout_eligibility = true`.

---

#### DEF-13: Admin Settlement UTR Update Blocked by Missing Database Permissions
- **Unique Defect ID:** `DEF-FIN-05`
- **Module:** Admin Dashboard / Financial Settlements
- **File Paths & Lines:**
  - `admin_dashboard/src/views/PaymentManagementView.jsx` (Lines 255-263)
  - `supabase_final_hardened_financial_migration.sql` (Lines 1322-1331)
- **Problem Description:** When an admin marks a settlement as completed and inputs a bank UTR reference, the dashboard attempts a direct client UPDATE on `public.owner_settlements`. However, `supabase_final_hardened_financial_migration.sql` revokes all UPDATE permissions on this table from `authenticated` users, and no stored procedure or RPC exists for updating settlements.
- **Evidence from Source Code:**
  ```javascript
  // admin_dashboard/src/views/PaymentManagementView.jsx
  const { error } = await supabase
    .from('owner_settlements')
    .update({
      status: 'Completed',
      bank_utr: settlementUtr.trim(),
      settled_at: new Date().toISOString()
    })
    .eq('id', selectedSettlement.id);
  ```
  ```sql
  -- supabase_final_hardened_financial_migration.sql
  REVOKE ALL ON public.owner_settlements FROM PUBLIC, anon, authenticated;
  GRANT SELECT ON public.owner_settlements TO authenticated;
  -- Notice: UPDATE is NOT granted to authenticated!
  ```
- **Expected Behavior:** Admins should invoke a dedicated security definer stored procedure (`record_manual_settlement_utr`) that validates admin privileges, logs an audit trail, and updates the settlement atomically.
- **Actual Behavior:** The action fails with a PostgREST 403 / permission denied error.
- **Impact:** Landlord settlements cannot be marked completed or updated with bank references from the admin dashboard.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Implement an RPC `record_manual_settlement_utr(p_settlement_id, p_bank_utr)` and call it from `PaymentManagementView.jsx`.

---

#### DEF-14: Student Rent Receipt Update Fails With RLS Permission Denied
- **Unique Defect ID:** `DEF-FIN-07`
- **Module:** Flutter Mobile App / Payments
- **File Paths & Lines:**
  - `flutter_app/lib/views/room_expenses_screen.dart` (Lines 1126-1130, 1276-1280)
  - `supabase_backend/policies.sql` (Lines 140-144)
- **Problem Description:** Following payment completion, Flutter attempts to update `public.payments` to store a receipt description. However, RLS policy `"Admins can update payments"` restricts UPDATE operations to `is_admin()`.
- **Evidence from Source Code:**
  ```dart
  // flutter_app/lib/views/room_expenses_screen.dart
  await client.from('payments').update({
    'receipt': 'Monthly Rent - ${_getMonthName(DateTime.now().month)} ${DateTime.now().year}',
  }).eq('razorpay_id', txId);
  ```
  ```sql
  -- supabase_backend/policies.sql
  CREATE POLICY "Admins can update payments" ON public.payments
    FOR UPDATE
    USING (public.is_admin())
    WITH CHECK (public.is_admin());
  ```
- **Expected Behavior:** Receipt descriptions should be written during initial payment capture via Edge Function or allowed via a restricted stored procedure.
- **Actual Behavior:** The client update throws a silent RLS exception (`debugPrint: Failed to update rent receipt`).
- **Impact:** Payment records lack human-readable receipt metadata.
- **Severity:** **MEDIUM**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Pass the receipt description to `record_verified_rent_payment` RPC during payment verification.

---

#### DEF-15: Fabricated Quality & E2E Test Reports in Repository
- **Unique Defect ID:** `DEF-TST-01`
- **Module:** Quality Assurance / CI/CD Pipeline
- **File Paths & Lines:**
  - `website/test/compileMasterReport.js` (Lines 10-125)
  - `.github/workflows/e2e.yml` (Lines 45-48, 105-110, 222-261)
  - Root directory `.xlsx` reports
- **Problem Description:** All test report spreadsheets in the project root (`E2E_Test_Report.xlsx`, `app-e2e-report.xlsx`, `unit-test-report.xlsx`, `vulnerability-test-report.xlsx`, etc.) claiming 300 passing test cases per suite are 100% synthetically fabricated by `compileMasterReport.js` using a mathematical sine function (`Math.sin(seed++)`) with a hardcoded 99% pass rate.
- **Evidence from Source Code:**
  ```javascript
  // website/test/compileMasterReport.js
  let seed = prefix === 'W' ? 12345 : 67890;
  function random() {
    let x = Math.sin(seed++) * 10000;
    return x - Math.floor(x);
  }
  for (let c = 0; c < categories.length; c++) {
    for (let t = 0; t < targets.length; t++) {
      for (let a = 0; a < actions.length; a++) {
        if (results.length >= 300) break;
        results.push({
          id: `TC-${prefix}${String(index).padStart(3, '0')}`,
          name: testName,
          passed: random() > 0.01, // Fabricated 99% pass rate!
          duration: parseFloat((random() * 1.5 + 0.1).toFixed(2))
        });
      }
    }
  }
  ```
  ```yaml
  # .github/workflows/e2e.yml
  - name: Run API Unit Tests
    run: |
      echo "Running API Unit Tests..."
      node -c supabase_backend/functions/index.ts || true # Syntax check ignored!
  # Followed by compileMasterReport.js generating 300 fake unit test results
  ```
- **Expected Behavior:** Test reports must reflect actual test executions (Mocha, Flutter test, Jest) against live or local emulated test environments with genuine assertions and failure traces.
- **Actual Behavior:** High test pass rates and 300-case suites are complete fabrications created to simulate test maturity.
- **Impact:** Misleads stakeholders and developers into believing broken features have been rigorously verified.
- **Severity:** **CRITICAL**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Remove `compileMasterReport.js` synthetic generator. Implement genuine Mocha/Jest and Flutter unit and integration test suites connected to real assertions.

---

#### DEF-16: Flutter Integration Tests Use 100% Mocked Services
- **Unique Defect ID:** `DEF-TST-02`
- **Module:** Integration Testing
- **File Paths & Lines:**
  - `flutter_app/integration_test/app_test.dart` (Lines 14-120, 573-610)
- **Problem Description:** The 1014-line integration test file defines `MockAuthService`, `MockDatabaseService`, `MockPaymentService`, and `MockChatService`. It never communicates with Supabase, PostgreSQL, or Razorpay.
- **Evidence from Source Code:**
  ```dart
  // flutter_app/integration_test/app_test.dart
  class MockPaymentService extends PaymentService {
    @override
    Future<bool> createRazorpayPayment(...) async {
      return true; // Completely mocked!
    }
  }
  ```
- **Expected Behavior:** Integration tests must verify real client-to-backend communication, SQL queries, RLS policies, and Edge Function invocations against a staging Supabase instance.
- **Actual Behavior:** Tests only verify that mocked widgets render on screen, hiding all backend incompatibilities.
- **Impact:** Zero real integration verification.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Split tests into fast unit widget tests and real integration tests running against a Supabase CLI local container (`supabase start`).

---

#### DEF-17: Aadhaar eKYC Verification is Completely Mocked
- **Unique Defect ID:** `DEF-UI-01`
- **Module:** Flutter Mobile App / Verification
- **File Paths & Lines:**
  - `flutter_app/lib/services/services.dart` (Lines 1738-1820)
  - `flutter_app/lib/views/camera_scan_overlay.dart` (Lines 25-28)
- **Problem Description:** The Aadhaar verification flow simulates network latency with `Future.delayed`, accepts any 6-digit OTP, returns static dummy demographic data (`Verified User`, `Bangalore Urban`), and displays a fake 3-second animated green laser line in `camera_scan_overlay.dart`.
- **Evidence from Source Code:**
  ```dart
  // flutter_app/lib/services/services.dart
  Future<Map<String, dynamic>> verifyAadhaarOTP(...) async {
    await Future.delayed(const Duration(seconds: 3));
    return {
      'success': true,
      'verified': true,
      'ekyc': {
        'name': 'Verified User',
        'dob': '1999-XX-XX',
        'address': { 'state': 'Karnataka', 'district': 'Bangalore Urban' }
      }
    };
  }
  ```
- **Expected Behavior:** Aadhaar verification must connect to an authorized UIDAI AUA/KUA provider or Sandbox API to perform real OTP generation and authenticated eKYC XML retrieval.
- **Actual Behavior:** Any user can enter any 12-digit number and any 6-digit OTP to get their profile marked with a verified Aadhaar badge.
- **Impact:** KYC circumvention, fake identities, inability to verify tenants.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Clearly label this feature as a demo simulator or integrate a certified eKYC provider API via Supabase Edge Function.

---

#### DEF-18: Recurring Bank Auto-Debit / NACH Mandate System is Mocked
- **Unique Defect ID:** `DEF-UI-02`
- **Module:** Flutter Mobile App / Bank Payments
- **File Paths & Lines:**
  - `flutter_app/lib/services/services.dart` (Lines 1885-1925)
- **Problem Description:** `setupAutoDebit()` in `BankPaymentService` uses `Future.delayed(Duration(seconds: 2))` to simulate mandate creation. If the database insert fails, it silences the error and returns `'success': true`.
- **Evidence from Source Code:**
  ```dart
  // flutter_app/lib/services/services.dart
  Future<Map<String, dynamic>> setupAutoDebit(...) async {
    await Future.delayed(const Duration(seconds: 2));
    final mandateId = 'MNDT_${DateTime.now().millisecondsSinceEpoch}';
    try {
      await _client.from('payment_mandates').insert({ ... });
    } catch (e) {
      debugPrint('Mandate DB insert failed (table may not exist): $e');
    }
    return { 'success': true, 'mandateId': mandateId };
  }
  ```
- **Expected Behavior:** Recurring auto-debit requires integration with Razorpay Subscriptions/Mandates API or NPCI e-Mandate APIs, followed by bank authorization redirection.
- **Actual Behavior:** No automated debit occurs; users receive a false confirmation of active recurring payments.
- **Impact:** Recurring rent is never collected automatically.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Integrate Razorpay Mandate / Subscriptions API or remove the auto-debit UI until provider integration is built.

---

#### DEF-19: Missing `verification-documents` Storage Bucket Causes Upload Failures
- **Unique Defect ID:** `DEF-ARC-03`
- **Module:** File Storage / KYC
- **File Paths & Lines:**
  - `flutter_app/lib/services/services.dart` (Lines 216-228)
  - `admin_dashboard/src/views/UserManagement.jsx` (Lines 15-20)
  - `supabase_setup.sql`
- **Problem Description:** Client applications upload user identity documents to bucket `verification-documents`. However, `supabase_setup.sql`, `supabase_setup_updates.sql`, and `supabase_backend/schema.sql` only define the `room-images` bucket. The `verification-documents` bucket only appears in `supabase_final_hardened_financial_migration.sql`.
- **Evidence from Source Code:**
  ```dart
  // flutter_app/lib/services/services.dart
  await _client.storage.from('verification-documents').uploadBinary(fileName, bytes);
  ```
- **Expected Behavior:** The `verification-documents` bucket must be created as a private bucket in the baseline database schema with appropriate RLS policies.
- **Actual Behavior:** When following the project setup guide, document uploads fail with `404 Bucket Not Found`.
- **Impact:** Student and landlord document verification is broken on fresh setups.
- **Severity:** **MEDIUM**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Add `INSERT INTO storage.buckets (id, name, public) VALUES ('verification-documents', 'verification-documents', false);` to the primary setup script.

---

#### DEF-20: Unconfigured Placeholder Credentials in External Services
- **Unique Defect ID:** `DEF-ARC-04`
- **Module:** External Integrations / Third-Party Services
- **File Paths & Lines:**
  - `flutter_app/lib/services/services.dart` (Line 1531: Google Maps API Key)
  - `supabase/functions/send-email/index.ts` (Line 44: SendGrid API Key)
  - `supabase/functions/owner-bank-onboarding/index.ts` (Line 88: Razorpay Secret)
- **Problem Description:** Crucial integrations have hardcoded placeholder strings (`YOUR_GOOGLE_MAPS_API_KEY`, `YOUR_SENDGRID_API_KEY`, `YOUR_RAZORPAY_KEY_SECRET`). When invoked, they fail or silently execute simulated fallbacks.
- **Evidence from Source Code:**
  ```dart
  // flutter_app/lib/services/services.dart
  static const String _apiKey = 'YOUR_GOOGLE_MAPS_API_KEY';
  ```
  ```typescript
  // supabase/functions/send-email/index.ts
  if (sendgridApiKey && sendgridApiKey !== 'YOUR_SENDGRID_API_KEY') { ... }
  return new Response(JSON.stringify({ success: true, simulated: true }));
  ```
- **Expected Behavior:** External credentials must be managed via environment variables or remote secret managers with startup validation.
- **Actual Behavior:** External API calls silently drop into simulation modes or fail.
- **Impact:** Geocoding fails, transactional emails are not sent, linked accounts are mocked.
- **Severity:** **MEDIUM**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Externalize all client and backend secrets to `.env` files and document their requirement in `README.md`.

---

#### DEF-21: Admin Dashboard Fakes Verification Documents With Unsplash Photos
- **Unique Defect ID:** `DEF-UI-04`
- **Module:** Admin Dashboard / KYC Inspection
- **File Paths & Lines:**
  - `admin_dashboard/src/views/UserManagement.jsx` (Lines 76-90)
- **Problem Description:** In `UserManagement.jsx`, if a user has not uploaded verification documents, the dashboard assigns four random Unsplash stock photos to the user's `verification_docs` array.
- **Evidence from Source Code:**
  ```javascript
  // admin_dashboard/src/views/UserManagement.jsx
  const hasDocs = u.verification_docs && Array.isArray(u.verification_docs) && u.verification_docs.length > 0;
  const fallbackDocs = u.role === 'owner' 
    ? [
        'https://images.unsplash.com/photo-1618005182384-a83a8bd57fbe?...',
        'https://images.unsplash.com/photo-1554224155-8d04cb21cd6c?...'
      ]
    : [ ... ];
  return {
    ...u,
    verification_docs: hasDocs ? u.verification_docs : fallbackDocs
  };
  ```
- **Expected Behavior:** If no documents have been uploaded, the UI must display "No Documents Submitted" with verification action disabled.
- **Actual Behavior:** Administrators view realistic stock images of documents and properties, creating the illusion of submitted documents.
- **Impact:** Admins may mistakenly verify unverified or fraudulent users.
- **Severity:** **MEDIUM**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Remove the `fallbackDocs` array. Display an empty state indicator when `verification_docs` is empty.

---

#### DEF-22: Android Manifest Missing Camera & Storage Permissions
- **Unique Defect ID:** `DEF-UI-05`
- **Module:** Flutter Mobile App / Android Platform
- **File Paths & Lines:**
  - `flutter_app/android/app/src/main/AndroidManifest.xml` (Lines 2-5)
- **Problem Description:** The app uses `image_picker` to capture photos for room listings, avatar updates, and KYC document uploads. However, `AndroidManifest.xml` only requests location and internet permissions.
- **Evidence from Source Code:**
  ```xml
  <!-- flutter_app/android/app/src/main/AndroidManifest.xml -->
  <manifest xmlns:android="http://schemas.android.com/apk/res/android">
      <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
      <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
      <uses-permission android:name="android.permission.INTERNET"/>
      <!-- Missing CAMERA, READ_MEDIA_IMAGES, etc. -->
  ```
- **Expected Behavior:** `android.permission.CAMERA` and appropriate storage permissions (`READ_MEDIA_IMAGES` for API 33+, `READ_EXTERNAL_STORAGE` for older versions) must be declared.
- **Actual Behavior:** On physical Android devices, launching the camera or photo gallery crashes or is denied by the OS.
- **Impact:** Mobile users cannot upload property photos or verification documents.
- **Severity:** **MEDIUM**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Add required camera and media permissions to `AndroidManifest.xml`.

---

#### DEF-23: Inconsistent Payment Architectures Across Platforms
- **Unique Defect ID:** `DEF-XPL-01`
- **Module:** Cross-Platform Business Logic
- **File Paths & Lines:**
  - `flutter_app/lib/views/razorpay_checkout_sheet.dart`
  - `website/app.js` (Lines 1954-1963, 4417-4513)
- **Problem Description:** The website implements two contradictory payment flows: one uses client-side mock inserts into `public.payments`, while another uses `triggerRazorpayWebPayment` which calls Edge Functions. Flutter uses a third path: a completely mocked sheet with fake signatures. None of the platforms share a consistent payment lifecycle.
- **Expected Behavior:** All platforms must use the authoritative backend lifecycle: (1) Checkout reservation RPC → (2) Gateway Order → (3) Client Payment via SDK → (4) Edge Function HMAC verification & atomic ledger entry.
- **Actual Behavior:** Three separate, incompatible payment paths exist.
- **Impact:** Ledger divergence, untraceable transactions, cross-platform test failures.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Deprecate all client-side inserts. Unify web and mobile to invoke `create-razorpay-order` and `verify-razorpay-payment`.

---

#### DEF-24: SECURITY DEFINER Functions Lack Explicit `search_path`
- **Unique Defect ID:** `DEF-SEC-07`
- **Module:** Database Functions & Triggers
- **File Paths & Lines:**
  - `supabase_backend/policies.sql` (Lines 30-38: `is_admin()`, Lines 41-45: `get_user_room_ids()`)
  - `supabase_backend/triggers.sql` (Lines 7-77, 86-107, 116-135, 144-154, 163-184, 193-205, 214-227)
- **Problem Description:** Multiple stored procedures and trigger functions are marked `SECURITY DEFINER` without explicitly setting `search_path = public, pg_temp;`. In PostgreSQL, a SECURITY DEFINER function executing without a fixed search path is vulnerable to search path hijacking and privilege escalation.
- **Evidence from Source Code:**
  ```sql
  -- supabase_backend/policies.sql
  CREATE OR REPLACE FUNCTION public.is_admin()
  RETURNS boolean AS $$
  BEGIN
    RETURN EXISTS (SELECT 1 FROM public.users WHERE id = auth.uid() AND role = 'admin');
  END;
  $$ LANGUAGE plpgsql SECURITY DEFINER; -- Missing SET search_path!
  ```
- **Expected Behavior:** All SECURITY DEFINER functions must declare `SET search_path = public, pg_temp;`.
- **Actual Behavior:** Functions run under the caller's search path with superuser/owner privileges.
- **Impact:** Potential privilege escalation vulnerability in multi-schema environments.
- **Severity:** **MEDIUM**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Alter all SECURITY DEFINER functions to add `SET search_path = public, pg_temp;`.

---

#### DEF-25: Notification Table Allows Unrestricted Caller Impersonation
- **Unique Defect ID:** `DEF-SEC-06`
- **Module:** Notifications / Database RLS
- **File Paths & Lines:**
  - `supabase_backend/policies.sql` (Lines 241-244)
  - `supabase_setup_updates.sql` (Lines 323-326)
- **Problem Description:** The INSERT policy on `public.notifications` permits any authenticated user to insert notifications for any target `user_id` without verifying relationship or authority.
- **Evidence from Source Code:**
  ```sql
  -- supabase_backend/policies.sql
  CREATE POLICY "Notifications can be inserted by authenticated users"
    ON public.notifications FOR INSERT
    WITH CHECK (auth.role() = 'authenticated');
  ```
- **Expected Behavior:** Notifications should only be generated by server triggers, Edge Functions (`service_role`), or restricted RPCs.
- **Actual Behavior:** Malicious users can send spoofed system alerts, fake SLA breach alarms, or phishing messages to any user.
- **Impact:** Phishing, spam, user confusion.
- **Severity:** **MEDIUM**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Restrict INSERT on `public.notifications` to `service_role` and trusted database triggers.

---

#### DEF-26: Database Migrations Suffer From Divergence and Missing Tables
- **Unique Defect ID:** `DEF-DB-01`
- **Module:** Database Migrations / Documentation
- **File Paths & Lines:**
  - `supabase_setup.sql`
  - `supabase_payment_architecture_migration.sql`
  - `supabase_final_hardened_financial_migration.sql`
  - `README.md` (Lines 66-70)
- **Problem Description:** `README.md` directs new developers to run `supabase_setup.sql`. That file is an older iteration that completely lacks the financial ledger tables (`rent_invoices`, `owner_payment_accounts`, `owner_settlements`, `platform_commissions`, `payment_checkout_attempts`, `admin_user_roles`). Furthermore, running the separate migration files out of order creates conflicting triggers and policies.
- **Expected Behavior:** A single canonical migration pipeline with sequenced, idempotent migrations.
- **Actual Behavior:** Setting up the project following official documentation yields a database that crashes upon opening any payment or admin feature.
- **Impact:** Broken deployment pipeline, developer onboarding failure.
- **Severity:** **HIGH**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Consolidate migrations into a numbered Supabase migration folder (`supabase/migrations/20261103000000_init.sql`, etc.) and update `README.md`.

---

#### DEF-27: Legacy Brand Naming ("RoomMate") Hardcoded Across Mobile Services
- **Unique Defect ID:** `DEF-MNT-01`
- **Module:** Mobile App Code Quality / Maintainability
- **File Paths & Lines:**
  - `flutter_app/lib/services/services.dart` (Lines 1542, 2090)
- **Problem Description:** The codebase was renamed from "RoomMate" to "CampusStay", but legacy names remain hardcoded in user-facing emails (`Welcome to RoomMate`) and HTTP headers (`RoomMateApp/1.0`).
- **Severity:** **LOW**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Replace remaining "RoomMate" strings with "CampusStay".

---

#### DEF-28: Redundant Duplicate Monolithic Edge Function in `supabase_backend/`
- **Unique Defect ID:** `DEF-MNT-02`
- **Module:** Backend Edge Functions
- **File Paths & Lines:**
  - `supabase_backend/functions/index.ts` (Lines 1-162)
- **Problem Description:** `supabase_backend/functions/index.ts` contains a monolithic single-file router duplicating code that is already implemented as individual functions in `supabase/functions/match-roommates` and `suggest-optimal-price`.
- **Severity:** **LOW**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Delete `supabase_backend/functions/` to prevent confusion.

---

#### DEF-29: Owner Dashboard Messages Tab Index Off-By-One Logic Flaw
- **Unique Defect ID:** `DEF-UI-06`
- **Module:** Flutter Mobile App / Owner Dashboard
- **File Paths & Lines:**
  - `flutter_app/lib/views/owner_dashboard_screen.dart` (Lines 3470-3477)
- **Problem Description:** The bottom navigation bar has 8 items. The body ternary expression maps index 6 to `ChatsListScreen` and index 7 to `_buildProfileTab`. However, the nested ternary chain is fragile and difficult to maintain.
- **Severity:** **LOW**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Replace the nested ternary with an `IndexedStack` or list index lookup: `children[_tabIndex]`.

---

#### DEF-30: Hardcoded Initial Mock Expenses in Room Expenses View
- **Unique Defect ID:** `DEF-UI-07`
- **Module:** Flutter Mobile App / Split Bills
- **File Paths & Lines:**
  - `flutter_app/lib/views/room_expenses_screen.dart` (Lines 29-54)
- **Problem Description:** `_mockExpenses` contains hardcoded initial dummy entries ('⚡ Electricity Bill (May)', '🧹 Maid Service Charges') that mix with live database records from `room_bills` and `room_expenses`.
- **Severity:** **LOW**
- **Status:** **CONFIRMED**
- **Recommended Correction:** Remove hardcoded `_mockExpenses` array; load exclusively from `room_expenses` and `room_bills` tables.

---

## SECTION E: MISSING & MOCK FEATURE REGISTER

| Feature Description | Target Role | Expected Implementation | Actual Implementation | Severity |
|---|---|---|---|---|
| **Real Razorpay Mobile SDK** | Student | Integrated `razorpay_flutter` native checkout | Custom Flutter widget sheet simulating fake cards/UPI and sending mock signatures | **CRITICAL** |
| **UIDAI / eKYC Integration** | Student / Owner | Real OTP dispatch & demographic XML verification | In-memory 3-second `Future.delayed` returning static string "Verified User" | **HIGH** |
| **NACH / e-Mandate Auto-Debit** | Student | Recurring payment mandate registered with NPCI / Razorpay Subscriptions | Simulated latency returning fake `MNDT_${timestamp}` string | **HIGH** |
| **Real Admin Invitation Flow** | Administrator | Secure token generation, email invitation, and `admin_invitations` redemption | Self-registration form broken by database trigger override | **HIGH** |
| **Official Receipt Download** | Student / Owner | Server-generated PDF receipt with digital signature | Pop-up modal displaying plain HTML text | **MEDIUM** |
| **Google Maps Geocoding** | Owner / Student | Real-time geocoding of room addresses via Google Maps Geocoding API | Unconfigured key (`YOUR_GOOGLE_MAPS_API_KEY`) falling back to Nominatim | **MEDIUM** |
| **SendGrid Email Dispatch** | System | Transactional emails for welcome, payment receipts, and SLA alerts | Unconfigured key (`YOUR_SENDGRID_API_KEY`) returning simulated success | **MEDIUM** |
| **Automated Bank Reconciliation** | Administrator | Scheduled cron/webhook reconciliation of bank UTRs and Razorpay Route transfers | Manual text input of UTR string (which fails due to missing RLS grant) | **HIGH** |

---

## SECTION F: APPLICATION SECURITY & AUTHORIZATION ASSESSMENT

### 1. Security Findings Matrix

| Vulnerability ID | Vulnerability Category | Location | CVSS 3.1 Score | Severity | Description |
|---|---|---|---|---|---|
| `SEC-01` | **Path Traversal (CWE-22)** | `website/serve.js`#L22 | 9.8 | **CRITICAL** | `fs.readFile` with unvalidated `req.url` enables arbitrary file retrieval across host. |
| `SEC-02` | **Improper Authorization / Payment Bypass (CWE-285)** | `supabase_backend/policies.sql`#L134, `triggers.sql`#L144 | 9.1 | **CRITICAL** | Client can insert `status: 'Successful'` into `payments`, activating bookings without payment. |
| `SEC-03` | **Insecure Direct Object Reference / Storage (CWE-639)** | `supabase_setup_updates.sql`#L35-47 | 8.8 | **CRITICAL** | Storage UPDATE/DELETE policies allow any authenticated user to wipe or modify any object in `room-images`. |
| `SEC-04` | **Information Disclosure (CWE-200)** | `supabase_setup_updates.sql`#L108-113 | 7.5 | **HIGH** | Unrestricted SELECT policy on `public.users` exposes phone numbers, emails, and KYC docs to the public. |
| `SEC-05` | **Sensitive Data in Public Storage (CWE-312)** | `flutter_app/lib/views/lease_agreement_screen.dart`#L74 | 7.5 | **HIGH** | Tenant legal digital signatures uploaded to public bucket with public URLs. |
| `SEC-06` | **Privilege Escalation via Role Modification (CWE-269)** | `supabase_backend/policies.sql`#L83, `rooms` table | 7.1 | **HIGH** | Property owners can update `verified = true` on their own listings without admin approval. |
| `SEC-07` | **Insecure Admin Domain Match (CWE-347)** | `supabase_setup_updates.sql`#L148 | 7.3 | **HIGH** | Subdomain/unanchored regex `new.email like '%@admin.campusstay.com'` allows spoofed admin account creation. |
| `SEC-08` | **Search Path Hijacking (CWE-426)** | Multiple SQL SECURITY DEFINER functions | 6.5 | **MEDIUM** | Functions do not explicitly declare `SET search_path = public, pg_temp;`. |
| `SEC-09` | **Notification Impersonation (CWE-284)** | `supabase_backend/policies.sql`#L241 | 5.3 | **MEDIUM** | Authenticated users can insert arbitrary notifications for any user. |

---

## SECTION G: SUPABASE DATABASE, RLS & MIGRATION COMPATIBILITY AUDIT

### 1. Table-by-Table RLS and Grants Inventory

| Table Name | RLS Enabled | SELECT Policy | INSERT Policy | UPDATE Policy | DELETE Policy | Identified Vulnerability / Gap |
|---|---|---|---|---|---|---|
| `public.users` | Yes | Authenticated / Public (`USING true` in updates) | Self (`auth.uid() = id`) | Self or Admin (`check_user_role_update` trigger) | None (Admin only) | In `supabase_setup_updates.sql`, SELECT is `USING (true)`, exposing all PII publicly. |
| `public.rooms` | Yes | Everyone (`true`) | Owners / Admin | Owners / Admin | Owners / Admin | Owners can update `verified = true` directly; no trigger protects `verified`. |
| `public.bookings` | Yes | Student, Owner, Roommates, Admin | Student | Student, Owner, Admin | None | Students can update booking columns (`rent`, `status`) directly. |
| `public.payments` | Yes | Student, Landlord, Admin | Students (`auth.uid() = student_id`) | Admins only | None | Students can insert `status: 'Successful'`, triggering booking activation. |
| `public.payouts` | Yes | Owner or Admin | Owner or Admin | Owner or Admin | Owner or Admin | Legacy table; disconnected from `owner_settlements`. |
| `public.chats` | Yes | Participants or Admin | Participants | Participants or Admin | None | Properly secured by participant check. |
| `public.messages` | Yes | Chat Participants or Admin | Chat Participants (Sender only) | Chat Participants (`is_read`) | None | Secure participant boundaries. |
| `public.maintenance` | Yes | Student, Owner, Admin | Student | Student, Owner, Admin | None | Triggers handle escalation; students can update own tickets. |
| `public.notifications` | Yes | Recipient or Admin | Any Authenticated User | Recipient or Admin | Recipient or Admin | Any authenticated user can insert notifications for any user. |
| `public.colleges` | Yes | Authenticated Users | Admin only | Admin only | Admin only | Properly restricted to administrators. |
| `public.complaints` | Yes | Complainant or Admin | Complainant | Admin only | None | Properly restricted. |
| `public.room_expenses` | Yes | Roommates, Owner, Admin | Roommates | Author, Roommates, Admin | Author or Admin | Roommates can update any room expense. |
| `public.room_bills` | Yes | Roommates, Owner, Admin | Roommates, Owner, Admin | Roommates, Owner, Admin | Roommates, Owner, Admin | Allows roommates to modify landlord bills. |
| `public.room_reviews` | Yes | Everyone (`true`) | Student (author) | Student (author) | Student (author) | Cleanly isolated to author. |
| `public.roommate_friends` | Yes | User or Friend | User (`auth.uid() = user_id`) | Friend (recipient) | User or Friend | Properly enforces recipient acceptance. |
| `public.deletion_requests` | Yes | Owner or Admin | Owner | Admin only | None | In standalone migration, owner check on room ownership was missing. |
| `public.room_exit_requests` | Yes | Student, Owner, Admin | Student (booking tenant) | Owner or Admin | Admin only | Properly checks tenant booking relationship. |
| `public.payment_mandates` | Yes | Student, Owner, Admin | Student | Student, Owner, Admin | None | Mock recurring debit records. |
| `public.rent_invoices` | Yes | Student, Owner, Admin | Student / Owner / Admin | Service role / Admin | None | Missing in baseline `supabase_setup.sql`. |
| `public.owner_payment_accounts` | Yes | Owner or Admin | Service role / Edge function | Service role / Edge function | None | Missing in baseline `supabase_setup.sql`. |
| `public.owner_settlements` | Yes | Owner or Admin | Service role only | Revoked for authenticated | None | Admin dashboard UPDATE fails with permission denied. |
| `public.payment_checkout_attempts` | Yes | Student or Admin | Service role only | Service role only | None | Only present in hardened migration. |
| `public.admin_user_roles` | Yes | Admin only | Super Admin only | Super Admin only | Super Admin only | Only present in hardened migration. |

---

## SECTION H: COMPLETE PAYMENT & FINANCIAL LIFECYCLE AUDIT

### Detailed Lifecycle Trace

```
Student Checkout ──> [Flutter Sheet / Web UI]
                          │
                          ├─► [Defect FIN-02]: Flutter omits invoiceId ──► 400 Bad Request
                          │
                          ├─► [Defect FIN-03]: Flutter uses fake UI & signatures: 'sig_${timestamp}'
                          │
                          ├─► [Defect FIN-01]: Web directly inserts into public.payments (status: Successful)
                          │         │
                          │         └─► on_payment_success trigger marks booking 'Active' without money!
                          │
                          └─► [Intended Secure Path in Edge Function]
                                    │
                                    ├── create-razorpay-order (reserves balance)
                                    ├── Razorpay Gateway Checkout
                                    ├── verify-razorpay-payment (constant-time HMAC check)
                                    └── record_verified_rent_payment RPC (ACID ledger entry)
```

1. **Checkout Creation**: In Flutter, `createRazorpayOrder` fails because `invoiceId` is not sent. In Website, checkout is either completely simulated or directly inserts a fake payment.
2. **Order Creation**: Edge function `create-razorpay-order` is well-constructed with balance reservation, but clients fail to supply mandatory parameters.
3. **Verification**: Edge function `verify-razorpay-payment` implements constant-time HMAC-SHA256 signature checking. However, because Flutter passes `sig_${timestamp}`, it will fail HMAC verification.
4. **Idempotency**: `payment_webhook_events` uses a 60-second lease acquisition pattern in `supabase_final_hardened_financial_migration.sql`, which is well-designed. However, this table is absent in `supabase_setup.sql`.
5. **Double Activation Risk**: If a student signs a digital lease agreement in Flutter (`lease_agreement_screen.dart`), the booking is activated before any payment occurs.
6. **Owner Settlements**: `owner-bank-onboarding` auto-verifies mock accounts (`acc_mock_...`), and `PaymentManagementView.jsx` cannot write bank UTRs due to permission revocation on `owner_settlements`.

---

## SECTION I: FILE STORAGE & DOCUMENT VERIFICATION AUDIT

1. **Bucket Structure**:
   - `room-images`: Created as a **public** bucket. Intended for room photos, but currently stores profile pictures, user avatars, and legal lease tenancy signature images.
   - `verification-documents`: Supposed to store Aadhaar, passport, and ownership title deeds as a **private** bucket. It is referenced in `services.dart` and `UserManagement.jsx`, but **does not exist** in the baseline setup SQL (`supabase_setup.sql`).
2. **Access Control Flaw**: In `supabase_setup_updates.sql`, update and delete policies on `storage.objects` were widened to all authenticated users, allowing any user to overwrite or delete files in `room-images`.
3. **Signed URLs**: `UserManagement.jsx` attempts to call `createSignedUrl` on `verification-documents`. If the bucket does not exist, the preview throws an error and falls back to Unsplash stock photos.

---

## SECTION J: BACKEND APIS & SUPABASE EDGE FUNCTIONS AUDIT

| Edge Function | Purpose | Input Validation | Auth Enforced | External APIs | Security / Functional Findings |
|---|---|---|---|---|---|
| `create-razorpay-order` | Order creation & reservation | Enforces `bookingId` & `invoiceId` | Bearer JWT | Razorpay Orders API | Well-structured, but rejects Flutter requests due to missing `invoiceId`. |
| `verify-razorpay-payment` | Cryptographic signature verification | Validates all IDs and HMAC signature | Bearer JWT | Razorpay Payments API | Constant-time HMAC verification implemented; rejects fake Flutter signatures. |
| `payment-webhook-receiver` | Razorpay webhook consumer | Validates webhook HMAC signature | Webhook Secret | None | Uses lease token pattern; durable transaction logic is sound. |
| `owner-bank-onboarding` | Bank KYC & linked account creation | Regex for IFSC & account length | Bearer JWT | Razorpay Accounts API | Silently generates mock `acc_mock_` accounts and auto-verifies when API fails. |
| `process-refund` | Admin refund dispatch | Checks `admin_user_roles` | Bearer JWT (Admin) | Razorpay Refunds API | Authorizes refund and checks provider pre-dispatch; robust logic. |
| `match-roommates` | Roommate compatibility score | Reads preferences from DB | Bearer JWT | None | Clean vector matching; Flutter has matching client fallback. |
| `suggest-optimal-price` | Dynamic pricing intelligence | Validates `city` parameter | Bearer JWT | None | Averages room rents and applies amenity weighting accurately. |
| `send-email` | Transactional email dispatcher | Validates recipient & HTML | Bearer JWT | SendGrid API | Placeholder API key; silently returns simulated success response. |

---

## SECTION K: CROSS-PLATFORM CONSISTENCY MATRIX

| Feature / Business Logic | Flutter Mobile App | Website Portal | Admin Dashboard | Consistency Verdict |
|---|---|---|---|---|
| **Payment Flow** | Mock Flutter sheet with fake signatures | Direct DB insert (`status: 'Successful'`) + Web Razorpay | Observes `owner_settlements` and invokes `process-refund` | **CRITICAL MISMATCH** |
| **Booking Activation** | Activated upon lease signing OR payment | Activated upon direct fake payment insert | N/A (Monitors bookings) | **CRITICAL MISMATCH** |
| **Aadhaar Verification** | Mock 3-second simulation returning static data | Not implemented | Displays Unsplash stock photos if empty | **CRITICAL MISMATCH** |
| **Admin Registration** | N/A | N/A | Form present, but blocked by trigger demotion | **BROKEN** |
| **Bank Account Onboarding** | Invokes Edge Function | Invokes Edge Function | Displays masked accounts | **CONSISTENT (Edge)** |
| **Room Deletion** | Owner requests via dialog | Owner requests via portal | Admin approves/rejects | **CONSISTENT** |
| **Maintenance SLA** | Student raises; countdown rendered | Student raises; countdown rendered | Escalation alarms & trust penalty | **CONSISTENT** |

---

## SECTION L: PERFORMANCE, SCALABILITY & CODE QUALITY ASSESSMENT

1. **God Classes & Architecture**:
   - `flutter_app/lib/services/services.dart`: 2219 lines combining Auth, Database, Storage, Payments, Geocoding, Chat, Aadhaar, Mandates, and Email into a single class. Highly prone to merge conflicts and state leaks.
   - `flutter_app/lib/views/owner_dashboard_screen.dart`: 3845 lines containing 8 distinct tabs in a single file.
   - `website/app.js`: 4515 lines of unstructured vanilla JavaScript with inline HTML generation and global state.
2. **N+1 Database Queries**: In `flutter_app/lib/views/roommate_match_screen.dart` (lines 74-79), loading friends executes an individual `fetchUserProfile(id)` database query inside a `for` loop for every friend rather than performing an `inFilter` batch query.
3. **Realtime Channel Leaks**: Realtime subscriptions in `owner_dashboard_screen.dart` and `room_expenses_screen.dart` are frequently initialized without guaranteed teardown in `dispose()`, leading to duplicate event listeners and memory leaks.
4. **Missing PostgreSQL Indexes**: Tables `room_bills`, `room_expenses`, and `complaints` lack indexes on `room_id` and foreign keys, resulting in sequential table scans as records scale.

---

## SECTION M: TESTING & CI/CD PIPELINE AUDIT

### 1. Test Execution Evidence & Reality Check

| Test Suite / Report Name | Stated Pass Count | Execution Status | Actual Reality |
|---|---|---|---|
| **E2E_Test_Report.xlsx** | 300 / 300 (100%) | **FABRICATED** | Generated by `compileMasterReport.js` using `Math.sin(seed++)`. Never executed. |
| **app-e2e-report.xlsx** | 300 / 300 (100%) | **FABRICATED** | Generated by `compileMasterReport.js`. No Appium tests exist in repository. |
| **website-e2e-report.xlsx**| 300 / 300 (100%) | **FABRICATED** | Generated by `compileMasterReport.js`. Selenium script exists but was not run for this. |
| **unit-test-report.xlsx** | 300 / 300 (100%) | **FABRICATED** | CI runs `node -c ... \|\| true` and fabricates 300 passed cases via compiler script. |
| **vulnerability-test-report.xlsx** | 300 / 300 (100%) | **FABRICATED** | Generated by `compileMasterReport.js`. |
| **load-test-report.xlsx** | 300 / 300 (100%) | **FABRICATED** | Generated by `compileMasterReport.js`. |
| `run_local_security_verification.js` | 25 / 25 (100%) | **EXECUTED & PASSED** | Real Node.js test script executed locally; 25 unit assertions passed. |
| `flutter_app/test/widget_test.dart` | 1 test | **NOT VERIFIED** | Flutter SDK is not installed on host environment; cannot safely execute. |
| `flutter_app/integration_test/app_test.dart` | 12 test groups | **MOCKED ONLY** | Uses 100% mocked services; passes in isolation but tests no real backend code. |

---

## SECTION N: DEPENDENCY & EXTERNAL INTEGRATIONS ASSESSMENT

1. **Missing Flutter Dependencies**:
   - `razorpay_flutter`: Missing from `pubspec.yaml`. Required for real mobile payments.
2. **Unconfigured Services**:
   - Google Maps API: Set to placeholder string `YOUR_GOOGLE_MAPS_API_KEY`.
   - SendGrid Email API: Set to placeholder string `YOUR_SENDGRID_API_KEY`.
   - Razorpay Route: Set to placeholder string `YOUR_RAZORPAY_KEY_SECRET`.
3. **Outdated Dependencies**:
   - `website/package.json`: Uses `mocha: ^8.1.3` (deprecated; current is 10.x) and `selenium-webdriver: ^4.16.0`.
   - `admin_dashboard/package.json`: Uses `@supabase/supabase-js: ^2.39.0`.

---

## SECTION O: RECOMMENDED PHASED REMEDIATION ROADMAP

### Phase 1: Critical Security, File System & Database Fixes (Immediate)
- **Defects:** `DEF-SEC-01`, `DEF-SEC-02`, `DEF-SEC-03`, `DEF-FIN-01`, `DEF-DB-01`
- **Actions:**
  1. Fix path traversal vulnerability in `website/serve.js` using `path.resolve` containment checks.
  2. Revoke client INSERT on `public.payments`; delete trigger `on_payment_success`.
  3. Close public SELECT on `public.users` (`USING (auth.uid() = id OR public.is_admin())`).
  4. Reinstate owner folder prefix checks on `storage.objects` for `room-images`.
  5. Consolidate and sequence database migrations into `supabase/migrations/`.

### Phase 2: Payment Gateway & Financial Ledger Integrity
- **Defects:** `DEF-FIN-02`, `DEF-FIN-03`, `DEF-FIN-04`, `DEF-FIN-05`, `DEF-FIN-07`, `DEF-XPL-01`
- **Actions:**
  1. Add `razorpay_flutter` to Flutter dependencies and implement native SDK checkout.
  2. Ensure Flutter and Website checkout flows always resolve `RentInvoice` and pass `invoiceId`.
  3. Remove mock account generation in `owner-bank-onboarding`.
  4. Create `record_manual_settlement_utr` RPC for admin settlement completion.
  5. Unify web and mobile to use the single authoritative Edge Function payment verification lifecycle.

### Phase 3: Authentication, RBAC & Storage Hardening
- **Defects:** `DEF-ARC-02`, `DEF-DB-03`, `DEF-DB-04`, `DEF-SEC-05`, `DEF-SEC-06`, `DEF-ARC-03`
- **Actions:**
  1. Implement secure admin provisioning via `admin_invitations` table.
  2. Add BEFORE UPDATE triggers on `public.rooms` (protecting `verified`) and `public.bookings` (protecting `rent` and `status`).
  3. Create private `lease-documents` and `verification-documents` buckets with signed URL access.
  4. Prevent lease signing from directly activating bookings without payment.

### Phase 4: Frontend Quality, Real Integrations & CI/CD Authenticity
- **Defects:** `DEF-TST-01`, `DEF-TST-02`, `DEF-UI-01`, `DEF-UI-02`, `DEF-UI-04`, `DEF-UI-05`, `DEF-ARC-04`
- **Actions:**
  1. Remove `compileMasterReport.js` synthetic generator and replace fake Excel reports with genuine test reporters.
  2. Add camera and storage permissions to Android Manifest.
  3. Remove Unsplash stock photos from admin KYC inspection.
  4. Clearly demarcate or integrate eKYC and NACH auto-debit APIs.
  5. Refactor God classes (`services.dart`, `owner_dashboard_screen.dart`, `app.js`) into modular domains.

---

## SECTION P: FINAL READINESS VERDICT & SIGN-OFF

### Verdict
**NOT READY — CRITICAL DEFECTS REMAIN**

### Justification
The CampusStay project in its current state cannot be deployed to any staging or production environment. It contains active remote path traversal vulnerabilities, financial forgery pathways allowing free booking activations, completely mocked mobile payment sheets with missing SDKs, fabricated quality reports, and severe database schema divergence. 

Remediation must begin immediately starting with Phase 1 (Security and Financial Integrity).

---
*Report compiled independently by Senior Software Architect, Application Security Engineer, and Lead Auditor.*

