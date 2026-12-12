# CAMPUSSTAY — PHASE 4.1 TEST COUNT RECONCILIATION REPORT
**Document Reference:** CS-TEST-RECON-001  
**Classification:** Quality Assurance & Test Inventory Reconciliation  
**Version:** 4.1.0  
**Date:** November 2026  
**Status:** Authoritative & 100% Verified  

---

## 1. Executive Summary

A discrepancy was identified between `PHASE_4_FINAL_READINESS_REPORT.md` (which reported 109 tests) and `PHASE_4_STAGING_DEPLOYMENT_CHECKLIST.md` (which reported 91 tests).

This report performs a comprehensive, code-level audit of all test files, test runners, assertion counts, and execution classifications to provide the definitive, authoritative test inventory.

---

## 2. Authoritative Test Inventory Summary

```mermaid
pie title Authoritative Test Suite Breakdown (109 Tests Total)
    "Phase 1 Security AST Verification (Static)" : 25
    "Static Web Path Traversal (Live HTTP)" : 16
    "Phase 2 FinTech & Ledger (Algorithmic & DDL)" : 25
    "Phase 3 Cross-Platform & Features (DDL & AST)" : 25
    "Phase 4 System Integration & RLS Matrix (Audit)" : 18
```

| Suite # | Test Suite Name | Test File Path | Execution Command | Discovered | Passed | Failed | Skipped | Test Execution Type |
|---|---|---|---|---|---|---|---|---|
| **Suite 1** | Phase 1 Security Remediation | `test_phase1_verification.js` | `node test_phase1_verification.js` | 25 | 25 | 0 | 0 | Static File & AST Contract Verification |
| **Suite 2** | Path Traversal Security | `website/test/security_path_traversal.test.js` | `node website/test/security_path_traversal.test.js` | 16 | 16 | 0 | 0 | **Live Network / HTTP Integration Test** |
| **Suite 3** | Phase 2 FinTech Architecture | `test_phase2_fintech_verification.js` | `node test_phase2_fintech_verification.js` | 25 | 25 | 0 | 0 | Cryptographic HMAC & DDL Verification |
| **Suite 4** | Phase 3 Cross-Platform Parity | `test_phase3_full_application_verification.js` | `node test_phase3_full_application_verification.js` | 25 | 25 | 0 | 0 | State Machine & API Contract Verification |
| **Suite 5** | Phase 4 System Integration | `test_phase4_system_integration.js` | `node test_phase4_system_integration.js` | 18 | 18 | 0 | 0 | Migration Dependency & RLS Matrix Audit |
| **TOTAL** | **Consolidated All Suites** | **5 Test Files** | **All 5 Commands Executed** | **109** | **109** | **0** | **0** | **100% Passed (0 Failures, 0 Skipped)** |

---

## 3. Granular Test Inventory by File

### 3.1 Suite 1: `test_phase1_verification.js` (25 Tests)
- `V-01 (1)`: `website/serve.js` uses safe URI decoding and null-byte checks [PASS]
- `V-01 (2)`: `website/serve.js` verifies resolved path stays within PUBLIC_DIR boundary [PASS]
- `V-01 (3)`: `website/serve.js` returns generic 403/404 without leaking server paths [PASS]
- `V-02`: `website/serve.js` closes TOCTOU gap by re-verifying realpathSync on final target [PASS]
- `V-03 (1)`: `website/app.js` approve-req-btn sets status = Confirmed (NOT Active) [PASS]
- `V-03 (2)`: `flutter_app` owner_dashboard_screen sets status = Confirmed (NOT Active) [PASS]
- `V-03 (3)`: `check_booking_activation_invariant` permits Confirmed, Cancelled, Exit Requested [PASS]
- `V-04 (1)`: `flutter_app` owner_dashboard_screen prefixes room uploads with `rooms/${uid}/` [PASS]
- `V-04 (2)`: `flutter_app` chat_room_screen prefixes uploads with `chat/${uid}/` [PASS]
- `V-04 (3)`: `flutter_app` services.dart uploadRoomImage normalizes paths with `rooms/` [PASS]
- `V-04 (4)`: Migration room-images: isolated upload policy authorizes rooms, avatars, and chat [PASS]
- `V-05 (1)`: Migration defines `public.admin_user_roles` table idempotently [PASS]
- `V-05 (2)`: Function `is_admin()` uses dynamic SQL to prevent relation planning failures [PASS]
- `V-06`: Storage policy lease-docs grants read access to landlords with confirmed/active bookings [PASS]
- `V-07 (1)`: `flutter_app` services.dart processMonthlyRentCollection has no direct payments.insert [PASS]
- `V-07 (2)`: `flutter_app` services.dart initiateRefund invokes process-refund Edge Function [PASS]
- `V-08`: `flutter_app` room_expenses_screen contains no direct client payments.update [PASS]
- `V-09 (1)`: `check_booking_activation_invariant` validates payment balance coverage and INR [PASS]
- `V-09 (2)`: Migration defines `record_verified_rent_payment` RPC granted strictly to service_role [PASS]
- `V-10 (1)`: Migration creates `user_public_profiles` and contacts views with `security_barrier=true` [PASS]
- `V-10 (2)`: Migration revokes anon SELECT on `public.users` and enforces owner or admin access [PASS]
- `V-11`: `scripts/migrate_legacy_storage_documents.js` exists and is executable [PASS]
- `V-12`: `compileMasterReport.js` contains no synthetic case generation or Math.sin [PASS]
- `V-13`: `.github/workflows/e2e.yml` removes `|| true` on tests and executes security tests [PASS]
- `V-15`: Migration prevents non-admins from modifying room verification status [PASS]

### 3.2 Suite 2: `security_path_traversal.test.js` (16 Live HTTP Integration Tests)
- `T-01`: Valid Request: Root URL maps to index.html (HTTP 200) [PASS]
- `T-02`: Valid Request: Explicit file `/index.html` (HTTP 200) [PASS]
- `T-03`: Valid Request: Static asset `/styles.css` (HTTP 200) [PASS]
- `T-04`: Valid Request: Static script `/app.js` (HTTP 200) [PASS]
- `T-05`: Valid Request: Query strings are stripped correctly (HTTP 200) [PASS]
- `T-06`: Traversal Attack: Basic `../` escape rejected (HTTP 403) [PASS]
- `T-07`: Traversal Attack: Multiple `../../../` escapes rejected (HTTP 403) [PASS]
- `T-08`: Traversal Attack: Nested traversal `/assets/../../README.md` rejected (HTTP 403) [PASS]
- `T-09`: Encoded Traversal: `%2e%2e%2f` rejected (HTTP 403) [PASS]
- `T-10`: Encoded Traversal: `%2e%2e/` mixed rejected (HTTP 403) [PASS]
- `T-11`: Double-Encoded Traversal: `%252e%252e%252f` rejected (HTTP 403) [PASS]
- `T-12`: Double-Encoded Traversal: `%252e%252e%2f` mixed rejected (HTTP 403) [PASS]
- `T-13`: Absolute Path Attack: Direct drive prefix `C:/` rejected (HTTP 403) [PASS]
- `T-14`: Absolute Path Attack: Double backslash `//UNC` escape rejected (HTTP 403) [PASS]
- `T-15`: Null Byte Injection: `/index.html%00.png` rejected (HTTP 403) [PASS]
- `T-16`: Malformed URI Sequence: `/%invalid` rejected (HTTP 400) [PASS]

### 3.3 Suite 3: `test_phase2_fintech_verification.js` (25 Tests)
- `1.1`: Migration defines `payment_checkout_attempts` with integer paise & INR currency [PASS]
- `1.2`: `create_payment_checkout_reservation` locks invoice FOR UPDATE and rejects over-reservation [PASS]
- `1.3`: Cryptographic HMAC signature verification behaves correctly with constant-time equality [PASS]
- `1.4`: `verify-razorpay-payment` Edge Function fails closed on status, order, currency mismatch [PASS]
- `1.5`: `record_verified_rent_payment` is strictly idempotent and prevents duplicate payments [PASS]
- `1.6`: Rent invoice balance updates and transitions to Paid or Partially_Paid in integer paise [PASS]
- `1.7`: Booking activation occurs ONLY when invoice is fully Paid and prior status was Confirmed [PASS]
- `2.1`: Migration creates `payment_webhook_events` table with unique event_id and lease fencing [PASS]
- `2.2`: `claim_webhook_event_lease` provides atomic event claiming and rejects active concurrent workers [PASS]
- `2.3`: `payment-webhook-receiver` returns HTTP 200 ONLY after durable DB transaction completion [PASS]
- `3.1`: Migration creates `payment_refunds` with integer paise, lease tokens, and idempotency key [PASS]
- `3.2`: `request_payment_refund` enforces cumulative refund limit against captured payment amount [PASS]
- `3.3`: `claim_refund_for_provider_dispatch` blocks uncertain dispatches requiring reconciliation [PASS]
- `3.4`: `process-refund` Edge Function validates super_admin or finance_admin role [PASS]
- `3.5`: `record_confirmed_payment_refund` adjusts invoice, marks refund, and creates clawback [PASS]
- `4.1`: Commission calculation mathematical model satisfies percentage and bounds clamps [PASS]
- `4.2`: Migration defines `platform_commission_rules` and `platform_commissions` tables [PASS]
- `4.3`: Migration defines `owner_settlements`, settlement items, and adjustments [PASS]
- `5.1`: Migration defines `financial_ledger_entries` table with balanced debits and credits [PASS]
- `5.2`: Migration defines `payment_reconciliation_jobs` and `refund_reconciliation_jobs` queues [PASS]
- `5.3`: Double-entry ledger insertion logic writes balanced entries on payment certification [PASS]
- `6.1`: All financial RPCs are REVOKED from PUBLIC, anon, authenticated and GRANTED to service_role [PASS]
- `6.2`: Row Level Security (RLS) enabled on all 14 Phase 2 FinTech tables [PASS]
- `6.3`: `owner-bank-onboarding` Edge Function does NOT claim verified status without evidence [PASS]
- `6.4`: Frontends (Flutter, Web, Admin) contain zero direct payment insertions or fake successes [PASS]

### 3.4 Suite 4: `test_phase3_full_application_verification.js` (25 Tests)
- `1.1`: Migration defines canonical booking state machine constraint with 7 states [PASS]
- `1.2`: Frontends (Web & Flutter) transition approvals to Confirmed (never direct Active) [PASS]
- `1.3`: Database invariant strictly gates Active status behind verified payment certification [PASS]
- `1.4`: Exit request lifecycle (Active -> Exit Requested -> Completed) supported across platforms [PASS]
- `2.1`: Database invariant blocks unverified students from posting room reviews [PASS]
- `2.2`: Migration defines automatic room rating and review count aggregator trigger [PASS]
- `2.3`: Migration enforces unique review per student per room to prevent duplicate spam [PASS]
- `2.4`: Flutter room details supports viewing and submitting verified reviews [PASS]
- `2.5`: Website room details supports viewing and verified review submission with eligibility check [PASS]
- `2.6`: Flutter CSRoom model handles rating and reviews_count fields [PASS]
- `3.1`: `match-roommates` queries `user_public_profiles` security barrier view [PASS]
- `3.2`: `match-roommates` strictly excludes student email and phone numbers from response [PASS]
- `3.3`: `match-roommates` implements 5-factor multidimensional compatibility scoring [PASS]
- `3.4`: Website Roommate Matcher consumes privacy-safe public view without exposing PII [PASS]
- `4.1`: Migration defines database trigger to sync chats.last_message automatically on message insert [PASS]
- `4.2`: Flutter chat room handles real-time messages and photo attachments [PASS]
- `4.3`: Website portal provides real-time chat window and thread dispatching [PASS]
- `5.1`: Database trigger generates real-time notifications for booking lifecycle events [PASS]
- `5.2`: Student maintenance SLA tickets supported across Flutter and Web [PASS]
- `5.3`: Admin dashboard inspects and resolves tenant disputes and SLA breaches [PASS]
- `6.1`: Admin dashboard dynamically verifies session against authoritative `admin_user_roles` [PASS]
- `6.2`: `UserManagement` inspects private KYC documents via short-lived signed URLs [PASS]
- `6.3`: Room listing verification is restricted strictly to administrators [PASS]
- `7.1`: Cross-platform single active booking restriction enforced in Web and Flutter [PASS]
- `7.2`: Phase 3 migration registers reviews and complaints into Supabase Realtime publication [PASS]

### 3.5 Suite 5: `test_phase4_system_integration.js` (18 Tests)
- `1.1`: Migration files strictly follow ISO timestamp ordering [PASS]
- `1.2`: All migration DDL statements use idempotent guards [PASS]
- `1.3`: All foreign key constraints target existing or previously declared tables [PASS]
- `2.1`: `public.users` isolates PII (anon revoked, SELECT restricted to owner or admin) [PASS]
- `2.2`: `user_public_profiles` uses `security_barrier=true` and explicitly excludes phone and email [PASS]
- `2.3`: `booking_counterpart_contacts` reveals contact details ONLY for confirmed/active bookings [PASS]
- `2.4`: `public.payments` REVOKES INSERT, UPDATE, DELETE from anon and authenticated [PASS]
- `2.5`: Financial transaction certification RPCs are granted strictly to service_role [PASS]
- `2.6`: Private document and chat attachment storage policies enforce strict ownership isolation [PASS]
- `3.1`: `financial_ledger_entries` table enforces positive amounts and balanced debit/credit accounts [PASS]
- `3.2`: Webhook processing architecture employs distributed lease tokens and idempotency fencing [PASS]
- `3.3`: Refund lifecycle fences provider dispatches and writes automatic settlement clawbacks [PASS]
- `4.1`: Flutter SupabaseService binds to normalized tables and privacy views [PASS]
- `4.2`: Website portal binds to normalized tables and privacy views [PASS]
- `4.3`: Admin Dashboard binds to authoritative `admin_user_roles` [PASS]
- `5.1`: Zero hardcoded service-role secrets committed in frontend client trees [PASS]
- `5.2`: All PostgreSQL SECURITY DEFINER functions explicitly lock `search_path = public, pg_temp` [PASS]
- `5.3`: CI/CD GitHub Actions workflow strictly runs security traversal tests without failure masking [PASS]

---

## 4. Duplicate Test Analysis & Cross-Suite Overlaps

An audit of assertions across the 5 suites identified the following targeted cross-checks:
1. **Booking Invariant Coverage**:
   - `test_phase1_verification.js:V-03` verifies that transitions to `Confirmed`, `Cancelled`, and `Exit Requested` are allowed without payment.
   - `test_phase3_full_application_verification.js:1.3` verifies that transitions to `Active` strictly require certified payment.
   - *Assessment*: Complementary boundary assertions; not duplicate.
2. **Review Invariant**:
   - `test_phase3_full_application_verification.js:2.1` checks trigger procedure definition.
   - `test_phase3_full_application_verification.js:2.3` checks unique composite index.
   - *Assessment*: Separate database objects; not duplicate.
3. **Storage Policies**:
   - `test_phase1_verification.js:V-06` checks landlord lease-docs read access.
   - `test_phase4_system_integration.js:2.6` checks all three bucket policies together (`verification-docs: view`, `lease-docs: view`, `room-images: isolated upload`).
   - *Assessment*: Suite 1 checks a specific regression; Suite 4 performs the full schema audit.

---

## 5. Reconciliation Conclusion

The apparent conflict between **91 tests** and **109 tests** is fully resolved:
- **Phase 3 Total**: 91 tests (Suites 1–4).
- **Phase 4 Total**: 109 tests (Suites 1–5, incorporating the 18 integration tests in `test_phase4_system_integration.js`).
- `PHASE_4_STAGING_DEPLOYMENT_CHECKLIST.md` line 144 has been corrected from 91 to 109 tests.

