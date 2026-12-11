# CampusStay — Migration Deployment Risk Matrix

**Auditor:** Principal Supabase Architect, PostgreSQL Database Engineer & DevSecOps Auditor  
**Date:** November 6, 2026  
**Target Environment:** Supabase Production Database (`qynghqgbitcbczvfervg`)  
**Workspace:** `C:\Users\padak\.gemini\antigravity\scratch\campus_stay`  
**Classification Rules:**
- `SAFE`: Idempotent statement, compatible with existing data and schema; poses zero runtime risk.
- `WARNING`: High-impact statement that requires data verification (e.g. constraints, unique indexes, data backfills) or could cause minor edge-case disruption if unverified.
- `BLOCKER`: Statement that will fail with a fatal PostgreSQL error during execution, revert critical security controls, cause silent data corruption, or leave the platform vulnerable to payment forgery. Requires pre-migration remediation.

---

## 1. Migration-by-Migration Go / No-Go Decisions

| Migration File | Migration Name | Decision | Primary Risk Classification | Critical Reason & Precondition |
|----------------|----------------|----------|-----------------------------|--------------------------------|
| `20261103000000` | Initial Schema Baseline | **NO-GO** | **BLOCKER** | Running this against active production drops hardened RLS policies, reintroduces insecure direct payment inserts, resets storage policies, and clashes with existing live objects. Must be calibrated as applied via `migration repair`. |
| `20261103000001` | Phase 1 Security Remediation | **NO-GO** *(in raw state)* / **CONDITIONAL GO** | **BLOCKER** *(raw)* / **SAFE** *(calibrated)* | Fails with `ERROR: 42725` on line 326 (`REVOKE ALL ON FUNCTION public.record_verified_rent_payment`) due to 8-param vs 13-param overload collision. Once 8-param overload is dropped in a pre-migration hotfix, this migration is **GO**. |
| `20261103000002` | Phase 2 FinTech Architecture | **NO-GO** *(in raw state)* / **CONDITIONAL GO** | **BLOCKER** *(raw)* / **SAFE** *(calibrated)* | Fails with `ERROR: 42725` on line 770. Furthermore, function `record_verified_rent_payment` crashes on `INSERT INTO owner_settlements` due to `payment_id NOT NULL` in production, and fails on `INSERT INTO platform_commission_rules` if `priority` is missing. Once pre-migration schema alignment is applied, this migration is **GO**. |
| `20261103000003` | Phase 3 Cross-Platform Features | **GO** | **WARNING** | Safe forward-only additions (expands `bookings_status_check` to 7 states; updates review invariants). Pre-check required to ensure no duplicate reviews exist in `room_reviews` before unique index creation. |
| `20261103000004` | Enterprise Admin & Fin Adjustments | **GO** | **SAFE** | 100% idempotent forward-only extension. Creates enterprise admin invitations, audit logs, credit note table, reconciliation queue, and payments metadata without modifying prior canonical migrations. |

---

## 2. Statement-by-Statement Detailed Risk Analysis

### Migration 0: `20261103000000_initial_schema_baseline.sql`
**Overall Evaluation:** **NO-GO (BLOCKER)**. Do NOT execute against production.

| Line / Statement | Production Object | Risk Description | Severity | Remediation |
|------------------|-------------------|------------------|----------|-------------|
| Lines 1-28 (`CREATE TABLE IF NOT EXISTS public.users ... bookings ... payments`) | Baseline tables (18) | `IF NOT EXISTS` skips table creation, but leaves table definitions unchanged. | SAFE | Skip execution via `migration repair`. |
| Lines 500-515 (`DROP POLICY IF EXISTS "Students can register payments" ON public.payments; CREATE POLICY "Students can register payments" ...`) | `public.payments` RLS | **CRITICAL SECURITY REGRESSION**. Reintroduces unverified direct client inserts into `public.payments`, completely undoing Phase 1 & Phase 2 security remediations. | **BLOCKER** | Mark migration as applied in `schema_migrations`; do not run SQL. |
| Lines 450-480 (`DROP POLICY ... ON storage.objects; CREATE POLICY ...`) | `storage.objects` RLS | Replaces hardened path-isolated storage policies with open unauthenticated or permissive legacy policies. | **BLOCKER** | Do not execute against production. |
| Lines 80-105 (`CREATE OR REPLACE FUNCTION public.handle_payment_success() ... CREATE TRIGGER on_payment_success`) | `public.payments` trigger | Reinstates the automatic booking activation trigger that bypasses Razorpay server-side verification. | **BLOCKER** | Do not execute against production. |
| Lines 975-999 (`ALTER PUBLICATION supabase_realtime DROP TABLE ... ADD TABLE ...`) | `supabase_realtime` publication | Drops and re-registers all publication tables, resetting active WebSocket replication subscriptions. | **WARNING** | Calibrate baseline via `migration repair`. |

---

### Migration 1: `20261103000001_phase1_critical_security_remediation.sql`
**Overall Evaluation:** **NO-GO in raw state (BLOCKER)** / **CONDITIONAL GO** after pre-migration hotfix.

| Line / Statement | Production Object | Risk Description | Severity | Remediation |
|------------------|-------------------|------------------|----------|-------------|
| Lines 21-30 (`CREATE TABLE IF NOT EXISTS public.admin_user_roles`) | `public.admin_user_roles` | Table is currently MISSING in production. Creates required table cleanly. | **SAFE** | Execute as planned; backfill super_admin immediately. |
| Lines 33-75 (`CREATE OR REPLACE FUNCTION public.is_admin()`) | `public.is_admin()` | Replaces 0-param function. Contains fallback to `users.role = 'admin'`. | **SAFE** | Zero downtime; admins remain authorized during transition. |
| Lines 133-145 (`DROP POLICY IF EXISTS "Students can register payments" ...`) | `public.payments` RLS | Closes direct payment insertion exploit. Allows only `service_role` and admins to insert verified payments. | **SAFE** | Required security remediation. |
| Lines 150-152 (`DROP TRIGGER IF EXISTS on_payment_success ON public.payments; DROP FUNCTION IF EXISTS public.handle_payment_success()`) | `public.payments` trigger | Removes unverified booking auto-activation trigger. | **SAFE** | Required security remediation. |
| Lines 227-320 (`CREATE OR REPLACE FUNCTION public.record_verified_rent_payment(...)`) | `public.record_verified_rent_payment` | Production currently has an 8-param version. This statement has 13 params. PostgreSQL creates a function overload instead of replacing it! | **WARNING** | Legacy 8-param version remains in DB until explicitly dropped. |
| Line 326 (`REVOKE ALL ON FUNCTION public.record_verified_rent_payment FROM PUBLIC, anon, authenticated;`) | `public.record_verified_rent_payment` | **FATAL CRASH**: Because the function is now overloaded with 8-param and 13-param signatures, PostgreSQL aborts the transaction with `ERROR: 42725: function name "record_verified_rent_payment" is not unique`. | **BLOCKER** | Pre-migration hotfix must run `DROP FUNCTION IF EXISTS public.record_verified_rent_payment(uuid, uuid, uuid, bigint, text, text, text, text);` prior to Migration 1. |
| Lines 340-365 (`CREATE POLICY "Users can view own profile or admins can view all" ON public.users`) | `public.users` RLS | Restricts open PII scraping. Creates secure views `user_public_profiles` and `booking_counterpart_contacts`. | **SAFE** | Tested and verified compatible with Flutter and Web clients. |
| Lines 395-430 (`INSERT INTO storage.buckets ... ON CONFLICT DO NOTHING`) | Storage buckets | Ensures `room-images`, `verification-docs`, and `lease-docs` exist. | **SAFE** | Idempotent bucket creation. |
| Lines 453-565 (`CREATE POLICY ... ON storage.objects`) | Storage RLS | Enforces path-based tenancy isolation (`owner_id/room_id/*`, `user_id/*`). | **SAFE** | Prevents cross-tenant document tampering. |

---

### Migration 2: `20261103000002_phase2_complete_fintech_architecture.sql`
**Overall Evaluation:** **NO-GO in raw state (BLOCKER)** / **CONDITIONAL GO** after pre-migration hotfix.

| Line / Statement | Production Object | Risk Description | Severity | Remediation |
|------------------|-------------------|------------------|----------|-------------|
| Lines 50-70 (`CREATE TABLE IF NOT EXISTS public.payment_checkout_attempts`) | `public.payment_checkout_attempts` | Table is MISSING in production. Creates required table cleanly. | **SAFE** | Enables 15-minute checkout reservation locking. |
| Lines 120-145 (`CREATE TABLE IF NOT EXISTS public.payment_refunds`) | `public.payment_refunds` | Table ALREADY exists in production, but is MISSING columns `idempotency_key`, `dispatch_lease_token`, `dispatch_lease_expires_at`, `currency`, etc. `CREATE TABLE IF NOT EXISTS` skips creation, leaving columns missing! | **BLOCKER** | Pre-migration hotfix must run `ALTER TABLE public.payment_refunds ADD COLUMN IF NOT EXISTS ...`. |
| Lines 170-195 (`CREATE TABLE IF NOT EXISTS public.platform_commission_rules`) | `public.platform_commission_rules` | Table ALREADY exists in production, but is MISSING columns `priority`, `valid_from`, `valid_until`. | **WARNING** | Migration 2 lines 198-202 contains defensive `ALTER TABLE ADD COLUMN IF NOT EXISTS`, preventing Error 42703. |
| Lines 205-212 (`INSERT INTO public.platform_commission_rules ... WHERE NOT EXISTS (SELECT 1 ... WHERE is_active = true)`) | `public.platform_commission_rules` | Production already contains an active 5% commission rule. The `WHERE NOT EXISTS` guard ensures the existing rule is **preserved intact**. | **SAFE** | Existing rule preserved with default `priority = 100`. |
| Lines 230-260 (`CREATE TABLE IF NOT EXISTS public.owner_settlements`) | `public.owner_settlements` | Table ALREADY exists in production with `payment_id NOT NULL` and `invoice_id NOT NULL`. Migration 2 redesigns this table to use `owner_settlement_items`. | **BLOCKER** | When `record_verified_rent_payment` inserts without `payment_id`, it fails with NOT NULL violation. Must run `ALTER TABLE public.owner_settlements ALTER COLUMN payment_id DROP NOT NULL;`. |
| Lines 285-320 (`CREATE TABLE IF NOT EXISTS public.financial_ledger_entries`) | `public.financial_ledger_entries` | Table is MISSING in production. Creates double-entry bookkeeping ledger with anti-tampering triggers. | **SAFE** | Essential FinTech architectural milestone. |
| Lines 510-600 (`CREATE OR REPLACE FUNCTION public.record_verified_rent_payment(...)`) | `public.record_verified_rent_payment` | Re-defines 13-param hardened payment certification function. | **SAFE** | Idempotent re-definition. |
| Line 770 (`REVOKE ALL ON FUNCTION public.record_verified_rent_payment FROM PUBLIC, anon, authenticated;`) | `public.record_verified_rent_payment` | **FATAL CRASH**: If legacy 8-param function exists, PostgreSQL aborts with `ERROR: 42725`. | **BLOCKER** | Pre-migration hotfix must drop 8-param overload before migration. |
| Lines 780-920 (FinTech functions: `claim_webhook_event_lease`, `request_payment_refund`, etc.) | Payment functions (9) | Functions are MISSING in production. All functions enforce `SET search_path = public, pg_temp` and restrict execution to `service_role`. | **SAFE** | Resolves critical Edge Function RPC dependencies. |

---

### Migration 3: `20261103000003_phase3_cross_platform_complete_features.sql`
**Overall Evaluation:** **GO** (with WARNING verification).

| Line / Statement | Production Object | Risk Description | Severity | Remediation |
|------------------|-------------------|------------------|----------|-------------|
| Lines 13-16 (`ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_status_check; ALTER TABLE public.bookings ADD CONSTRAINT bookings_status_check ...`) | `public.bookings` constraint | Expands check constraint from 5/6 states to authoritative 7 states (`'Requested', 'Confirmed', 'Active', 'Rejected', 'Cancelled', 'Exit Requested', 'Completed'`). | **SAFE** | Strict superset of existing states; no existing row violation. |
| Lines 18-20 (`ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS reviews_count integer DEFAULT 0; ADD COLUMN IF NOT EXISTS rating numeric DEFAULT 5.0;`) | `public.rooms` columns | Ensures room summary rating columns exist. | **SAFE** | Compatible with all existing room listings. |
| Line 37 (`CREATE UNIQUE INDEX IF NOT EXISTS idx_room_reviews_unique_tenant ON public.room_reviews (room_id, student_id);`) | `public.room_reviews` index | If production contains legacy duplicate reviews submitted by the same student for the same room, index creation will fail with `ERROR: 23505`. | **WARNING** | Pre-migration query must verify: `SELECT room_id, student_id, count(*) FROM public.room_reviews GROUP BY room_id, student_id HAVING count(*) > 1;`. |
| Lines 41-78 (`CREATE OR REPLACE FUNCTION public.check_review_eligibility_invariant() ... CREATE TRIGGER trg_check_review_eligibility`) | `public.room_reviews` trigger | Enforces that only students with confirmed/active/completed bookings can review rooms. | **SAFE** | Applies only to subsequent INSERT/UPDATE statements. |
| Lines 155-175 (`CREATE OR REPLACE FUNCTION public.sync_chat_last_message() ... CREATE TRIGGER trg_sync_chat_last_message`) | `public.messages` trigger | Automatically updates `chats.last_message` and `chats.last_message_at` on message creation. | **SAFE** | Non-breaking background trigger. |
| Lines 285-295 (`ALTER PUBLICATION supabase_realtime ADD TABLE ...`) | `supabase_realtime` publication | Safely drops and re-adds `room_reviews` and `complaints` inside an exception block. | **SAFE** | Prevents duplicate publication errors. |

---

### Migration 4: `proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql`
**Overall Evaluation:** **GO** (100% SAFE Forward-Only Migration).

| Line / Statement | Production Object | Risk Description | Severity | Remediation |
|------------------|-------------------|------------------|----------|-------------|
| Lines 18-40 (`CREATE TABLE IF NOT EXISTS public.admin_invitations ...`) | `public.admin_invitations` | Creates enterprise administrator invitation table with RLS. | **SAFE** | Forward-only, zero dependencies on prior modifications. |
| Lines 45-65 (`CREATE TABLE IF NOT EXISTS public.admin_bootstrap_state ...`) | `public.admin_bootstrap_state` | Single-row state table to govern first-time setup safely. | **SAFE** | Uses `ON CONFLICT (id) DO NOTHING`. |
| Lines 70-95 (`CREATE TABLE IF NOT EXISTS public.admin_audit_logs ...`) | `public.admin_audit_logs` | Dedicated table for administrator action logging and compliance. | **SAFE** | Restricted via RLS to admins and `service_role`. |
| Lines 100-120 (`CREATE TABLE IF NOT EXISTS public.platform_commission_adjustments ...`) | `public.platform_commission_adjustments` | Credit notes ledger table for reversed commissions upon refund. | **SAFE** | Requires `platform_commissions` and `payment_refunds` (present). |
| Lines 125-155 (`CREATE TABLE IF NOT EXISTS public.payment_reconciliation_queue ...`) | `public.payment_reconciliation_queue` | Discrepancy queue for overpayments and late captured transactions. | **SAFE** | Enables automated FinTech discrepancy management. |
| Lines 160-165 (`ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS checkout_attempt_id ... provider_payment_status ...`) | `public.payments` columns | Adds forward metadata columns for checkout tracking without locking table. | **SAFE** | Fully backward-compatible; defaults provided. |
| Lines 170-205 (`CREATE OR REPLACE FUNCTION public.get_current_user_role() ...`) | `public.get_current_user_role` | Helper procedure to resolve current user's role across `admin_user_roles` and `users`. | **SAFE** | Search path secured; granted to `authenticated`. |

---

## 3. Summary of Blocking Issues Requiring Pre-Migration Hotfix

Before applying migrations via Supabase CLI, three distinct blocking conditions must be resolved via a safe pre-migration script:

1. **Drop Legacy 8-Parameter Payment Function (BLOCKER):**
   ```sql
   DROP FUNCTION IF EXISTS public.record_verified_rent_payment(uuid, uuid, uuid, bigint, text, text, text, text);
   ```
   *Prevents `ERROR: 42725` during Migration 1 & Migration 2.*

2. **Align Existing Production Tables Missing Columns (BLOCKER):**
   ```sql
   -- Align owner_settlements
   ALTER TABLE public.owner_settlements ALTER COLUMN payment_id DROP NOT NULL;
   ALTER TABLE public.owner_settlements ALTER COLUMN invoice_id DROP NOT NULL;

   -- Align payment_refunds
   ALTER TABLE public.payment_refunds 
     ADD COLUMN IF NOT EXISTS idempotency_key text,
     ADD COLUMN IF NOT EXISTS dispatch_lease_token uuid,
     ADD COLUMN IF NOT EXISTS dispatch_lease_expires_at timestamptz,
     ADD COLUMN IF NOT EXISTS currency text DEFAULT 'INR',
     ADD COLUMN IF NOT EXISTS provider_status text,
     ADD COLUMN IF NOT EXISTS failure_reason text,
     ADD COLUMN IF NOT EXISTS dispatch_attempts integer DEFAULT 0,
     ADD COLUMN IF NOT EXISTS updated_at timestamptz DEFAULT timezone('utc'::text, now());

   -- Align payment_webhook_events
   ALTER TABLE public.payment_webhook_events 
     ADD COLUMN IF NOT EXISTS lease_token uuid,
     ADD COLUMN IF NOT EXISTS lease_expires_at timestamptz,
     ADD COLUMN IF NOT EXISTS attempts integer DEFAULT 0,
     ADD COLUMN IF NOT EXISTS last_error text,
     ADD COLUMN IF NOT EXISTS received_at timestamptz DEFAULT timezone('utc'::text, now());
   ```
   *Prevents `ERROR: 42703` and `ERROR: 23502` during Edge Function RPC executions.*

3. **Baseline Repair Calibration (BLOCKER):**
   ```bash
   supabase migration repair --status applied 20261103000000
   ```
   *Prevents Supabase CLI from executing Migration 0 and reverting production security.*

