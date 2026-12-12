# CampusStay — Production Schema Reconciliation Report

**Auditor:** Principal Supabase Architect, PostgreSQL Database Engineer & Application Security Auditor  
**Date:** November 6, 2026  
**Target Environment:** Supabase Production Database (`qynghqgbitcbczvfervg` / `https://qynghqgbitcbczvfervg.supabase.co`)  
**Workspace:** `C:\Users\padak\.gemini\antigravity\scratch\campus_stay`  
**Audit Status:** Complete Authoritative Production Schema Reconciliation  

---

## 1. Executive Summary & Core Production Findings

An exhaustive, read-only reconciliation was conducted between the live production database (`qynghqgbitcbczvfervg`) and the five canonical local migration files:
- `supabase/migrations/20261103000000_initial_schema_baseline.sql`
- `supabase/migrations/20261103000001_phase1_critical_security_remediation.sql`
- `supabase/migrations/20261103000002_phase2_complete_fintech_architecture.sql`
- `supabase/migrations/20261103000003_phase3_cross_platform_complete_features.sql`
- `proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql`

### Confirmed Production Baseline State
1. **Existing Tables (26 Public Tables):** Production currently contains exactly 26 base tables in the `public` schema.
   - **18 Baseline Tables:** `users`, `rooms`, `bookings`, `payments`, `payouts`, `chats`, `messages`, `maintenance`, `notifications`, `colleges`, `complaints`, `room_expenses`, `room_bills`, `room_reviews`, `roommate_friends`, `deletion_requests`, `room_exit_requests`, `payment_mandates`.
   - **8 FinTech Tables:** `owner_payment_accounts`, `rent_invoices`, `owner_settlements`, `platform_commission_rules`, `platform_commissions`, `payment_webhook_events`, `payment_refunds`, `payment_audit_logs`.
2. **Missing Migration Architecture (12 Public Tables Missing):**
   - Missing from Migration 1: `admin_user_roles`.
   - Missing from Migration 2: `payment_checkout_attempts`, `owner_settlement_items`, `owner_settlement_adjustments`, `financial_ledger_entries`, `payment_reconciliation_jobs`, `refund_reconciliation_jobs`.
   - Missing from Migration 4: `admin_invitations`, `admin_bootstrap_state`, `admin_audit_logs`, `platform_commission_adjustments`, `payment_reconciliation_queue`.
3. **Double-Entry Ledger Status:**
   - **Zero** base tables matching `%ledger%`, `%journal%`, or `%entry%` exist in production. The claimed double-entry ledger exists only in local migration SQL and application tests, but is completely absent from production. Production currently records transactions only across `payments` and `owner_settlements`.
4. **Migration History Tracking Discrepancy:**
   - The remote migration tracking table `supabase_migrations.schema_migrations` contains **zero records** for local canonical versions `20261103000000`, `20261103000001`, `20261103000002`, and `20261103000003`.
   - **Root Cause:** The production database was populated via manual script runs in the Supabase Dashboard SQL Editor (`supabase_setup.sql` and `supabase_payment_architecture_migration.sql`), bypassing Supabase CLI tracking.
5. **Critical Function Overload Blocker:**
   - Production currently contains `public.record_verified_rent_payment` with **8 parameters** (`uuid, uuid, uuid, bigint, text, text, text, text`), owned by `postgres`, `SECURITY DEFINER`, with no `search_path`, granted to `PUBLIC`, `anon`, and `authenticated`.
   - Migrations 1 and 2 define `public.record_verified_rent_payment` with **13 parameters**.
   - Running `CREATE OR REPLACE FUNCTION` does **not** replace the 8-parameter function; it creates a function overload. Subsequent `REVOKE ALL ON FUNCTION public.record_verified_rent_payment` crashes with `ERROR: 42725: function name "record_verified_rent_payment" is not unique`.

---

## 2. Table-by-Table Inventory & Reconciliation Matrix

The complete platform schema spans 38 distinct public tables across the 5 canonical migrations. The matrix below details the exact state of each table in production.

| # | Table Name | In Production? | Source / Defined In | Status in Production | Reconciliation Action Required |
|---|------------|----------------|---------------------|----------------------|---------------------------------|
| 1 | `users` | **YES** | Setup / Mig 0 | Active data present | SAFE. Retain data; apply RLS & triggers from Mig 1. |
| 2 | `rooms` | **YES** | Setup / Mig 0 | Active data present | SAFE. Mig 3 adds `reviews_count` and `rating`. |
| 3 | `bookings` | **YES** | Setup / Mig 0 | Active data present | WARNING. Update `bookings_status_check` to 7 states. |
| 4 | `payments` | **YES** | Setup / Mig 0 & Payment Script | Active data present | WARNING. Backfill `amount_paise`; add Mig 4 columns. |
| 5 | `payouts` | **YES** | Setup / Mig 0 | Active data present | SAFE. Legacy payout table retained for history. |
| 6 | `chats` | **YES** | Setup / Mig 0 | Active data present | SAFE. Mig 3 attaches last-message sync trigger. |
| 7 | `messages` | **YES** | Setup / Mig 0 | Active data present | SAFE. Realtime and foreign keys match. |
| 8 | `maintenance` | **YES** | Setup / Mig 0 | Active data present | SAFE. Existing SLA escalation triggers retained. |
| 9 | `notifications` | **YES** | Setup / Mig 0 | Active data present | SAFE. Mig 1 restricts INSERT to admin/service_role. |
| 10 | `colleges` | **YES** | Setup / Mig 0 | Active data present | SAFE. Lookup table matches. |
| 11 | `complaints` | **YES** | Setup / Mig 0 | Active data present | SAFE. Mig 3 adds to `supabase_realtime`. |
| 12 | `room_expenses` | **YES** | Setup / Mig 0 | Active data present | SAFE. Expense split tracking matches. |
| 13 | `room_bills` | **YES** | Setup / Mig 0 | Active data present | SAFE. Roommate utility bills match. |
| 14 | `room_reviews` | **YES** | Setup / Mig 0 | Active data present | WARNING. Verify no duplicates before adding unique index. |
| 15 | `roommate_friends`| **YES** | Setup / Mig 0 | Active data present | SAFE. Matching schema. |
| 16 | `deletion_requests`| **YES** | Setup / Mig 0 | Active data present | SAFE. Admin escalation trigger matches. |
| 17 | `room_exit_requests`| **YES** | Setup / Mig 0 | Active data present | SAFE. Policies must use `DROP POLICY IF EXISTS`. |
| 18 | `payment_mandates` | **YES** | Setup / Mig 0 | Active data present | SAFE. Recurring payment mandate table matches. |
| 19 | `owner_payment_accounts` | **YES** | Payment Script / Mig 2 | Active data present | SAFE. Columns, hashing, and constraints match 100%. |
| 20 | `rent_invoices` | **YES** | Payment Script / Mig 2 | Active data present | WARNING. Align check constraint `status` and `chk_paid_lte_total`. |
| 21 | `owner_settlements` | **YES** | Payment Script / Mig 2 | Active data present | **BLOCKER**. Production has `payment_id NOT NULL`, `invoice_id NOT NULL`. Mig 2 omits them. Must DROP NOT NULL. |
| 22 | `platform_commission_rules` | **YES** | Payment Script / Mig 2 | Active data present (5% rule) | **BLOCKER**. Missing `priority`, `valid_from`, `valid_until`. Must alter before inserts. |
| 23 | `platform_commissions` | **YES** | Payment Script / Mig 2 | Active data present | SAFE. Schema matches. |
| 24 | `payment_webhook_events` | **YES** | Payment Script / Mig 2 | Active data present | **BLOCKER**. Missing lease columns (`lease_token`, `lease_expires_at`). |
| 25 | `payment_refunds` | **YES** | Payment Script / Mig 2 | Active data present | **BLOCKER**. Missing `idempotency_key`, lease columns, and `currency`. |
| 26 | `payment_audit_logs` | **YES** | Payment Script / Mig 2 | Active data present | SAFE. Schema matches 100%. |
| 27 | `admin_user_roles` | **NO** | Mig 1 | **MISSING** | **BLOCKER**. Essential for RBAC, MFA, and `is_admin()`. |
| 28 | `payment_checkout_attempts` | **NO** | Mig 2 | **MISSING** | **BLOCKER**. Required for 15-minute checkout reservation locking. |
| 29 | `owner_settlement_items` | **NO** | Mig 2 | **MISSING** | **BLOCKER**. Required for settlement itemization. |
| 30 | `owner_settlement_adjustments` | **NO** | Mig 2 | **MISSING** | SAFE. Created in Mig 2. |
| 31 | `financial_ledger_entries` | **NO** | Mig 2 | **MISSING** | **BLOCKER**. Double-entry ledger completely absent. |
| 32 | `payment_reconciliation_jobs`| **NO** | Mig 2 | **MISSING** | SAFE. Created in Mig 2. |
| 33 | `refund_reconciliation_jobs` | **NO** | Mig 2 | **MISSING** | SAFE. Created in Mig 2. |
| 34 | `admin_invitations` | **NO** | Mig 4 | **MISSING** | SAFE. Forward-only enterprise feature. |
| 35 | `admin_bootstrap_state` | **NO** | Mig 4 | **MISSING** | SAFE. Forward-only single-row bootstrap gate. |
| 36 | `admin_audit_logs` | **NO** | Mig 4 | **MISSING** | SAFE. Forward-only admin action logging. |
| 37 | `platform_commission_adjustments` | **NO** | Mig 4 | **MISSING** | SAFE. Credit note ledger for commission reversals. |
| 38 | `payment_reconciliation_queue` | **NO** | Mig 4 | **MISSING** | SAFE. Discrepancy resolution queue. |

---

## 3. Deep Architectural Reconciliation of Critical Tables

### 3.1 `platform_commission_rules`
- **Current Production Definition (11 columns):**
  ```sql
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  rule_name text NOT NULL,
  is_active boolean DEFAULT true,
  commission_type text NOT NULL CHECK (commission_type IN ('percentage', 'fixed')),
  rate numeric(5,2) NOT NULL DEFAULT 5.00 CHECK (rate >= 0),
  min_fee_paise bigint DEFAULT 0,
  max_fee_paise bigint DEFAULT 0,
  applicable_role text DEFAULT 'owner',
  created_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
  ```
- **Migration 2 Definition (13 columns):**
  - Requires `priority integer NOT NULL DEFAULT 100`.
  - Requires `valid_from timestamp with time zone NOT NULL DEFAULT timezone('utc'::text, now())`.
  - Requires `valid_until timestamp with time zone`.
  - Uses `rate numeric(10,4)` instead of `numeric(5,2)`.
  - Omits `applicable_role`.
- **Existing Data Impact:** Production currently contains an active 5% commission rule (`rate = 5.00`).
- **Conflict Analysis:**
  If Migration 2 is executed naively, `CREATE TABLE IF NOT EXISTS` skips table creation. If subsequent scripts or tests execute `INSERT INTO platform_commission_rules (..., priority, valid_from, ...)`, PostgreSQL throws `ERROR: 42703: column "priority" of relation "platform_commission_rules" does not exist`.
  Furthermore, function `record_verified_rent_payment` executes:
  ```sql
  SELECT * INTO v_rule FROM public.platform_commission_rules 
  WHERE is_active = true 
    AND valid_from <= timezone('utc'::text, now())
    AND (valid_until IS NULL OR valid_until >= timezone('utc'::text, now()))
  ORDER BY priority ASC, created_at DESC LIMIT 1;
  ```
  If `priority` and `valid_from` are not added via `ALTER TABLE ADD COLUMN IF NOT EXISTS`, any payment execution will crash.
- **Resolution Requirement:**
  Must execute defensive `ALTER TABLE public.platform_commission_rules ADD COLUMN IF NOT EXISTS ...` prior to executing payment functions.

### 3.2 `owner_settlements`
- **Current Production Definition:**
  Contains foreign keys `payment_id uuid REFERENCES public.payments(id) NOT NULL` and `invoice_id uuid REFERENCES public.rent_invoices(id) NOT NULL`.
  Status check constraint is:
  `CHECK (status IN ('Pending', 'Processing', 'Completed', 'Failed', 'Reversed'))`.
- **Migration 2 Architectural Redesign:**
  Migration 2 transitions settlement items from single-payment columns into a normalized child table `owner_settlement_items`.
  In Migration 2's `record_verified_rent_payment` function (line 635):
  ```sql
  INSERT INTO public.owner_settlements (
    settlement_number, owner_id, gross_amount_paise, commission_amount_paise,
    gateway_fee_paise, net_payable_paise, status, settlement_method, initiated_at
  ) VALUES (...)
  ```
  Notice: `payment_id` and `invoice_id` are **omitted** from the INSERT statement.
- **Conflict Analysis:**
  Because `payment_id` and `invoice_id` are `NOT NULL` in the production table, this INSERT statement will immediately fail with:
  `ERROR: null value in column "payment_id" of relation "owner_settlements" violates not-null constraint`.
- **Resolution Requirement:**
  Execute `ALTER TABLE public.owner_settlements ALTER COLUMN payment_id DROP NOT NULL;` and `ALTER TABLE public.owner_settlements ALTER COLUMN invoice_id DROP NOT NULL;`. Expand the status check constraint to encompass all 8 states.

### 3.3 `payment_refunds`
- **Current Production Definition:**
  Has 13 columns. Lacks idempotency and asynchronous worker dispatch leases.
- **Migration 2 Requirements:**
  Requires columns:
  - `idempotency_key text NOT NULL UNIQUE`
  - `dispatch_lease_token uuid`
  - `dispatch_lease_expires_at timestamptz`
  - `currency text DEFAULT 'INR'`
  - `provider_status text`
  - `failure_reason text`
  - `dispatch_attempts integer DEFAULT 0`
  - `updated_at timestamptz`
- **Conflict Analysis:**
  Because `payment_refunds` already exists in production, Migration 2's `CREATE TABLE IF NOT EXISTS` will skip table creation. Any call to `request_payment_refund` or `claim_refund_for_provider_dispatch` will crash with `ERROR: 42703: column "idempotency_key" does not exist`.
- **Resolution Requirement:**
  Add missing columns via defensive `ALTER TABLE public.payment_refunds ADD COLUMN IF NOT EXISTS ...`.

### 3.4 `payment_webhook_events`
- **Current Production Definition:**
  Has columns: `id`, `event_id`, `event_type`, `payload`, `status`, `error_message`, `processed_at`, `created_at`.
- **Migration 2 Requirements:**
  Requires lease tokens for distributed webhook concurrency:
  - `lease_token uuid`
  - `lease_expires_at timestamptz`
  - `attempts integer DEFAULT 0`
  - `last_error text`
  - `received_at timestamptz`
- **Conflict Analysis:**
  Function `claim_webhook_event_lease` updates `lease_token`, `lease_expires_at`, and `attempts`. If skipped by `CREATE TABLE IF NOT EXISTS`, webhook processing will crash with `ERROR: 42703`.
- **Resolution Requirement:**
  Add missing lease columns via defensive `ALTER TABLE public.payment_webhook_events ADD COLUMN IF NOT EXISTS ...`.

### 3.5 `payments`
- **Current Production State:**
  Contains both legacy `amount` (integer, INR rupees) and `amount_paise` (bigint, paise) added during Phase 2 setup. Historical rows may contain `amount_paise IS NULL`.
- **Migration 4 Metadata Expansion:**
  Adds `checkout_attempt_id uuid REFERENCES public.payment_checkout_attempts(id)`, `used_for_activation boolean DEFAULT false`, and `provider_payment_status varchar(32) DEFAULT 'captured'`.
- **Resolution Requirement:**
  Execute data backfill: `UPDATE public.payments SET amount_paise = amount * 100 WHERE amount_paise IS NULL AND amount IS NOT NULL;`. Apply Migration 4 metadata columns.

---

## 4. Function & Security Reconciliations

### 4.1 The Function Overload Blocker on `record_verified_rent_payment`
A critical vulnerability and deployment blocker exists around `public.record_verified_rent_payment`.

#### Existing Production Function Signature (8 Arguments):
```sql
public.record_verified_rent_payment(
  p_booking_id uuid,
  p_invoice_id uuid,
  p_student_id uuid,
  p_amount_paise bigint,
  p_method text,
  p_razorpay_payment_id text,
  p_razorpay_order_id text,
  p_razorpay_signature text
) RETURNS jsonb
```
- **Security Deficiencies:**
  - Owner: `postgres`.
  - Security: `SECURITY DEFINER`.
  - `search_path`: **NONE** (subject to search_path hijacking).
  - Privileges: Default `GRANT EXECUTE TO PUBLIC, anon, authenticated`.
  - Logic Flaw: `SELECT * INTO v_rule FROM public.platform_commission_rules WHERE is_active = true LIMIT 1;` (No `ORDER BY`, picks arbitrary rule).
  - Direct Exploit: An unauthenticated client can invoke `POST /rest/v1/rpc/record_verified_rent_payment` to forge payment records and activate bookings without Razorpay verification.

#### Migrations 1 & 2 Function Signature (13 Arguments):
```sql
public.record_verified_rent_payment(
  p_attempt_id uuid DEFAULT NULL,
  p_reservation_token uuid DEFAULT NULL,
  p_booking_id uuid DEFAULT NULL,
  p_invoice_id uuid DEFAULT NULL,
  p_student_id uuid DEFAULT NULL,
  p_amount_paise bigint DEFAULT NULL,
  p_currency text DEFAULT 'INR',
  p_razorpay_payment_id text DEFAULT NULL,
  p_razorpay_order_id text DEFAULT NULL,
  p_razorpay_signature text DEFAULT NULL,
  p_merchant_key_id text DEFAULT NULL,
  p_provider_payment_status text DEFAULT 'captured',
  p_method text DEFAULT 'Razorpay Gateway'
) RETURNS jsonb
```

#### Collision Mechanism:
1. In PostgreSQL, `CREATE OR REPLACE FUNCTION` matches functions **by exact argument types**.
2. Because the argument counts and types differ (8 arguments vs 13 arguments), PostgreSQL creates a **second, overloaded function** rather than replacing the existing one.
3. Later in Migrations 1 and 2, the script executes:
   ```sql
   REVOKE ALL ON FUNCTION public.record_verified_rent_payment FROM PUBLIC, anon, authenticated;
   ```
4. Because the function name `record_verified_rent_payment` is now ambiguous, PostgreSQL immediately crashes with:
   `ERROR: 42725: function name "record_verified_rent_payment" is not unique`
   `HINT: Specify the argument list to select the function unambiguously.`
5. Furthermore, if not dropped, the insecure 8-parameter overload remains active in the database and callable by anonymous actors via PostgREST.

#### Remediation:
Before running Migrations 1 or 2, the legacy 8-parameter function must be explicitly dropped:
```sql
DROP FUNCTION IF EXISTS public.record_verified_rent_payment(uuid, uuid, uuid, bigint, text, text, text, text);
```

---

## 5. Double-Entry Ledger Reality Check

### Finding:
Previous documentation claimed that Phase 2 established a hardened double-entry financial ledger in production.
Inspection of the actual production database reveals:
- **Zero tables** matching `%ledger%`, `%journal%`, or `%entry%` exist in production.
- Table `public.financial_ledger_entries` does **not exist** in production.
- Production payments currently update `public.payments`, `public.rent_invoices`, and `public.owner_settlements` using single-entry updates.
- The double-entry architecture (immutable debit/credit journal entries with anti-tamper triggers) exists **only** in the unapplied `supabase/migrations/20261103000002_phase2_complete_fintech_architecture.sql`.

---

## 6. Migration History Discrepancy Analysis

### Finding:
The Supabase CLI tracks applied migrations in the table `supabase_migrations.schema_migrations`.
In production, versions `20261103000000`, `20261103000001`, `20261103000002`, and `20261103000003` are completely absent from this table.

### Root Cause:
The live database was configured directly using the Supabase Dashboard SQL Editor by manually running scripts (`supabase_setup.sql` and `supabase_payment_architecture_migration.sql`). Manual dashboard execution does not write entries to `supabase_migrations.schema_migrations`.

### Risk:
If an operator runs `supabase db push`, the CLI assumes that **none** of the migrations have been applied. It will attempt to execute `20261103000000_initial_schema_baseline.sql` from scratch.
As demonstrated in Section 3 of `MIGRATION_DEPLOYMENT_RISK_MATRIX.md`, executing Migration 0 against an active production database will overwrite hardened RLS policies, reintroduce payment vulnerabilities, reset grants, and cause severe downtime.

### Safe Alignment Procedure:
The baseline migration must be registered in the tracking table without re-executing its DDL using `supabase migration repair --status applied 20261103000000`.

---

## 7. Conclusion & Summary Table

| Category | Production Reality | Action Required |
|----------|-------------------|-----------------|
| **Total Base Tables** | 26 tables present | 12 tables must be created |
| **Double-Entry Ledger** | Completely absent | Must deploy `financial_ledger_entries` via Migration 2 |
| **Commission Rule (5%)** | Active, lacks `priority`/`valid_from` | Defensively add columns; preserve active 5% rule |
| **`record_verified_rent_payment`** | Insecure 8-param overload present | Drop 8-param overload before applying Migration 1/2 |
| **`admin_user_roles`** | Missing from production | Deploy via Migration 1; seed initial super_admin |
| **CLI Migration History** | Untracked (0 versions recorded) | Calibrate baseline via `supabase migration repair` |

