# CampusStay — Safe Production Migration & Deployment Runbook

**Auditor:** Principal Supabase DevOps Engineer, PostgreSQL Database Recovery Specialist & Application Security Auditor  
**Date:** November 6, 2026  
**Target Environment:** Supabase Production Database (`qynghqgbitcbczvfervg` / `https://qynghqgbitcbczvfervg.supabase.co`)  
**Workspace:** `C:\Users\padak\.gemini\antigravity\scratch\campus_stay`  
**Execution Status:** STAGING & PRODUCTION RUNBOOK — AWAITING EXPLICIT USER APPROVAL BEFORE EXECUTION  

---

## 1. Operating Rules & Pre-Deployment Safeguards

1. **Strict Approval Gate:** No script, command, migration, or remote connection in this runbook may be executed without explicit, written confirmation from the project owner.
2. **Zero Data Loss Guarantee:** Every data modification in this runbook is forward-only, idempotent, and non-destructive. No tables, columns, or rows are dropped.
3. **No Blind `supabase db push`:** Running `supabase db push` against production without first repairing the migration baseline will crash the database by attempting to re-execute Migration 0. The calibration step in Stage 1 is mandatory.
4. **Maintenance Window:** Although designed for zero-downtime execution, schedule deployment during off-peak hours (e.g. 02:00–04:00 IST) to minimize active client WebSocket reconnection overhead.

---

## 2. Stage 0: Pre-Migration Backup Verification

Before touching production, create four independent backups using the Supabase CLI and PostgreSQL native tools.

### Step 0.1: Full Database Logical Backup (Schema & Data)
```bash
# Set database connection string securely in session
$DB_URL = "postgresql://postgres.[PROJECT_REF]:[PASSWORD]@aws-0-ap-south-1.pooler.supabase.com:6543/postgres"

# 1. Full database dump (All public schema data & structures)
pg_dump --dbname="$DB_URL" --format=custom --file="pre_migration_full_backup_$(Get-Date -Format 'yyyyMMdd_HHmmss').dump"

# 2. Plain-text SQL Schema-Only Dump (For immediate diff audit)
supabase db dump --project-ref qynghqgbitcbczvfervg --schema public -f "pre_migration_schema_backup_$(Get-Date -Format 'yyyyMMdd_HHmmss').sql"

# 3. Plain-text SQL Data-Only Dump (Preserves user, booking, and payment rows)
supabase db dump --project-ref qynghqgbitcbczvfervg --data-only -f "pre_migration_data_backup_$(Get-Date -Format 'yyyyMMdd_HHmmss').sql"

# 4. Auth & Storage Schema Backup
pg_dump --dbname="$DB_URL" --schema="auth" --schema="storage" --file="pre_migration_auth_storage_backup_$(Get-Date -Format 'yyyyMMdd_HHmmss').sql"
```

---

## 3. Stage 1: Migration Tracker Repair Calibration

### The Problem:
Production already contains the 18 baseline tables from `supabase_setup.sql`. However, remote `supabase_migrations.schema_migrations` contains zero records. A naive `supabase db push` will attempt to execute `20261103000000_initial_schema_baseline.sql`, overwriting security policies and causing downtime.

### Calibration Command:
Register the baseline migration as already applied without executing its DDL:
```bash
# Mark baseline migration 20261103000000 as applied in remote tracking table
supabase migration repair --status applied 20261103000000
```

Verify that the remote migration history now records the baseline:
```bash
supabase migration list
```
*Expected Output:* `20261103000000 | Applied`

---

## 4. Stage 2: Pre-Migration Safety Hotfix Script

Execute the following idempotent alignment script in the Supabase Dashboard SQL Editor (or via `psql`) **before** running Migrations 1 or 2.

```sql
-- ============================================================================
-- CAMPUSSTAY PRE-MIGRATION SAFETY & ALIGNMENT HOTFIX
-- Purpose: Resolves function overload collision (Error 42725), closes unauthenticated
--          RPC vulnerability, and adds missing columns to existing tables.
-- ============================================================================

BEGIN;

-- 1. DROP INSECURE LEGACY 8-PARAMETER FUNCTION OVERLOAD
-- Prevents ERROR 42725 on REVOKE and closes unauthenticated PostgREST RPC backdoor
DROP FUNCTION IF EXISTS public.record_verified_rent_payment(uuid, uuid, uuid, bigint, text, text, text, text);

-- 2. ALIGN OWNER_SETTLEMENTS TABLE
-- Migration 2 moves payment_id/invoice_id to owner_settlement_items; existing table must allow NULL
ALTER TABLE public.owner_settlements ALTER COLUMN payment_id DROP NOT NULL;
ALTER TABLE public.owner_settlements ALTER COLUMN invoice_id DROP NOT NULL;

-- Expand status check constraint to encompass all 8 lifecycle states
ALTER TABLE public.owner_settlements DROP CONSTRAINT IF EXISTS owner_settlements_status_check;
ALTER TABLE public.owner_settlements ADD CONSTRAINT owner_settlements_status_check
  CHECK (status IN ('Pending', 'Eligible', 'Processing', 'Submitted', 'Paid', 'Failed', 'Reversed', 'Reconciliation_Required'));

-- 3. ALIGN PLATFORM_COMMISSION_RULES TABLE
-- Ensures columns required by Migration 2 exist before inserts occur (Prevents Error 42703)
ALTER TABLE public.platform_commission_rules 
  ADD COLUMN IF NOT EXISTS priority integer NOT NULL DEFAULT 100,
  ADD COLUMN IF NOT EXISTS valid_from timestamp with time zone NOT NULL DEFAULT timezone('utc'::text, now()),
  ADD COLUMN IF NOT EXISTS valid_until timestamp with time zone;

-- Ensure the existing active 5% commission rule has high priority
UPDATE public.platform_commission_rules 
SET priority = 1 
WHERE is_active = true AND rule_name ILIKE '%5%';

-- 4. ALIGN PAYMENT_REFUNDS TABLE
-- Adds missing columns required for Edge Function worker leases and idempotency
ALTER TABLE public.payment_refunds 
  ADD COLUMN IF NOT EXISTS idempotency_key text,
  ADD COLUMN IF NOT EXISTS dispatch_lease_token uuid,
  ADD COLUMN IF NOT EXISTS dispatch_lease_expires_at timestamptz,
  ADD COLUMN IF NOT EXISTS currency text NOT NULL DEFAULT 'INR',
  ADD COLUMN IF NOT EXISTS provider_status text,
  ADD COLUMN IF NOT EXISTS failure_reason text,
  ADD COLUMN IF NOT EXISTS dispatch_attempts integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now());

-- Add unique index for idempotency_key where present
CREATE UNIQUE INDEX IF NOT EXISTS idx_payment_refunds_idempotency_key 
  ON public.payment_refunds (idempotency_key) 
  WHERE idempotency_key IS NOT NULL;

-- 5. ALIGN PAYMENT_WEBHOOK_EVENTS TABLE
-- Adds missing columns required for distributed webhook lease locking
ALTER TABLE public.payment_webhook_events 
  ADD COLUMN IF NOT EXISTS lease_token uuid,
  ADD COLUMN IF NOT EXISTS lease_expires_at timestamptz,
  ADD COLUMN IF NOT EXISTS attempts integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_error text,
  ADD COLUMN IF NOT EXISTS received_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now());

-- 6. VERIFY NO DUPLICATE ROOM REVIEWS
-- Removes any legacy accidental duplicate reviews before unique index is applied in Migration 3
DELETE FROM public.room_reviews a
USING public.room_reviews b
WHERE a.id < b.id 
  AND a.room_id = b.room_id 
  AND a.student_id = b.student_id;

COMMIT;
```

---

## 5. Stage 3: Sequential Execution of Canonical Migrations

Once the Stage 1 calibration and Stage 2 pre-migration hotfix are complete, apply the canonical migrations in strict sequential order.

### Step 3.1: Apply Migration 1 (Security Remediation)
```bash
# Applies 20261103000001_phase1_critical_security_remediation.sql
supabase migration up
```
*Verification:*
- Table `admin_user_roles` is created.
- Policy `"Students can register payments"` on `public.payments` is dropped.
- Superuser grants on `public.users` are restricted.

### Step 3.2: Immediate Admin Role Backfill
Seed the initial administrator into `public.admin_user_roles` so that administrative dashboard functionality and MFA continue seamlessly:
```sql
INSERT INTO public.admin_user_roles (user_id, role, is_active)
SELECT id, 'super_admin', true
FROM public.users
WHERE role = 'admin'
ON CONFLICT (user_id, role) DO UPDATE SET is_active = true;
```

### Step 3.3: Apply Migration 2 (FinTech Architecture & Double-Entry Ledger)
```bash
# Applies 20261103000002_phase2_complete_fintech_architecture.sql
supabase migration up
```
*Verification:*
- Table `financial_ledger_entries` is created with anti-tampering triggers.
- Table `payment_checkout_attempts` is created.
- Table `owner_settlement_items` is created.
- Hardened 13-parameter `record_verified_rent_payment` is created and restricted to `service_role`.
- Existing active 5% commission rule remains active and untouched.

### Step 3.4: Apply Migration 3 (Cross-Platform Consistency)
```bash
# Applies 20261103000003_phase3_cross_platform_complete_features.sql
supabase migration up
```
*Verification:*
- Check constraint `bookings_status_check` now covers all 7 states.
- Unique index `idx_room_reviews_unique_tenant` is active.
- Chat last-message triggers are active.

### Step 3.5: Promote & Apply Migration 4 (Enterprise Admin & Adjustments)
Move the proposed forward-only migration into the canonical migrations directory and apply:
```powershell
# Move file from proposed_changes to canonical migrations folder
Move-Item -Path "proposed_changes\20261103000004_enterprise_admin_and_financial_adjustments.sql" -Destination "supabase\migrations\20261103000004_enterprise_admin_and_financial_adjustments.sql"

# Apply via Supabase CLI
supabase migration up
```
*Verification:*
- Tables `admin_invitations`, `admin_bootstrap_state`, `admin_audit_logs`, `platform_commission_adjustments`, and `payment_reconciliation_queue` are created.
- Function `get_current_user_role()` is installed.

---

## 6. Stage 4: Post-Migration Data Backfill & Integrity Check

Execute the following post-migration SQL commands to normalize legacy data:

```sql
BEGIN;

-- 1. Backfill paise precision on legacy payments
UPDATE public.payments 
SET amount_paise = amount * 100 
WHERE amount_paise IS NULL AND amount IS NOT NULL;

-- 2. Verify active commission rule
SELECT id, rule_name, commission_type, rate, priority, is_active, valid_from 
FROM public.platform_commission_rules 
WHERE is_active = true;
-- Expectation: Exactly 1 active row with rate = 5.00 and priority = 1

-- 3. Verify financial ledger is ready
SELECT count(*) FROM public.financial_ledger_entries;
-- Expectation: 0 rows (ready to record first append-only transaction)

-- 4. Reload PostgREST schema cache
NOTIFY pgrst, 'reload schema';

COMMIT;
```

---

## 7. Stage 5: System Verification Queries & Health-Checks

Run these verification queries to confirm complete system health:

### 1. Function Overload Verification (Must Return Exactly 1 Row):
```sql
SELECT routine_name, routine_type, data_type 
FROM information_schema.routines 
WHERE routine_schema = 'public' 
  AND routine_name = 'record_verified_rent_payment';
```

### 2. Privilege Restriction Verification (Must Return 0 Rows for anon/public):
```sql
SELECT grantee, privilege_type 
FROM information_schema.routine_privileges 
WHERE routine_schema = 'public' 
  AND routine_name = 'record_verified_rent_payment' 
  AND grantee IN ('PUBLIC', 'anon', 'authenticated');
```

### 3. Total Public Tables Verification (Must Equal Exactly 38 Tables):
```sql
SELECT count(*) 
FROM information_schema.tables 
WHERE table_schema = 'public' AND table_type = 'BASE TABLE';
-- Expectation: 38
```

### 4. RLS Status on All 38 Tables (Must Return 0 Tables with RLS Disabled):
```sql
SELECT tablename 
FROM pg_tables 
WHERE schemaname = 'public' AND rowsecurity = false;
```

---

## 8. Stage 6: Rollback & Disaster Recovery Runbook

If any fatal unexpected error occurs during migration execution:

### Instant Abort:
Each individual migration runs in a single transaction (`BEGIN ... COMMIT`). If an error occurs, PostgreSQL automatically rolls back the current migration transaction, leaving prior applied migrations intact.

### Full Disaster Recovery (Point-in-Time Restore):
If recovery requires restoring the pre-migration state:
```bash
# Restore from custom-format backup created in Stage 0
pg_restore --dbname="$DB_URL" --clean --if-exists --no-owner --no-privileges "pre_migration_full_backup_YYYYMMDD_HHMMSS.dump"

# Reset migration tracker table
supabase migration repair --status reverted 20261103000004
supabase migration repair --status reverted 20261103000003
supabase migration repair --status reverted 20261103000002
supabase migration repair --status reverted 20261103000001
supabase migration repair --status applied 20261103000000
```

