# CAMPUSSTAY — MISSING DATABASE FEATURES & ORPHANED SQL REPORT

**Audit Date:** November 6, 2026  
**Auditor Roles:** Senior Supabase Architect, PostgreSQL Database Engineer, Application Security Engineer  
**Workspace:** `c:\Users\padak\.gemini\antigravity\scratch\campus_stay`  
**Purpose:** Comprehensive analysis of database functionality that exists in standalone SQL scripts but was omitted from the four canonical migrations (`20261103000000` through `20261103000003`).

---

## 1. EXECUTIVE SUMMARY

The audit of all 19 SQL files revealed that the four canonical migrations provide **100% of the database objects required for current production functionality across Flutter mobile, Website, Admin Dashboard, and Edge Functions**.

However, a detailed comparison with [`supabase_final_hardened_financial_migration.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/supabase_final_hardened_financial_migration.sql) identified **5 enterprise database tables, 3 payment metadata columns, and 1 security procedure** that exist only in that standalone script.

To preserve complete backward compatibility and avoid modifying the existing four canonical migrations, a new forward-only migration has been prepared in [`proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql).

---

## 2. DETAILED BREAKDOWN OF ORPHANED DATABASE OBJECTS

### 2.1 Enterprise Administrator Invitations (`public.admin_invitations`)
- **Found In:** `supabase_final_hardened_financial_migration.sql` (lines 33-43)
- **Object Schema:**
  ```sql
  CREATE TABLE IF NOT EXISTS public.admin_invitations (
      id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      email varchar(255) NOT NULL UNIQUE,
      role varchar(32) NOT NULL CHECK (role IN ('super_admin', 'finance_admin', 'operations_admin', 'support_agent', 'verification_admin')),
      token uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
      invited_by uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
      expires_at timestamptz NOT NULL DEFAULT (timezone('utc'::text, now()) + INTERVAL '7 days'),
      accepted_at timestamptz,
      created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
  );
  ```
- **Why It Exists:** Enables existing super-administrators to invite operational team members (finance admins, support agents) via email invitation tokens with 7-day expiration windows.
- **Current App Dependency:** Not currently queried by the React Admin Dashboard (which provisions administrators directly into `admin_user_roles`).
- **Deployment Recommendation:** Deploy via forward-only Migration 4 to support future automated administrator onboarding.

---

### 2.2 Administrator Bootstrap State (`public.admin_bootstrap_state`)
- **Found In:** `supabase_final_hardened_financial_migration.sql` (lines 44-51)
- **Object Schema:**
  ```sql
  CREATE TABLE IF NOT EXISTS public.admin_bootstrap_state (
      id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
      is_bootstrapped boolean NOT NULL DEFAULT false,
      bootstrapped_at timestamptz,
      super_admin_id uuid REFERENCES public.users(id) ON DELETE SET NULL
  );
  ```
- **Why It Exists:** Enforces a single-row singleton flag (`CHECK (id = 1)`) indicating whether the initial super-admin account has been claimed during first-time platform installation.
- **Current App Dependency:** The current platform relies on manual SQL role assignment or seeding.
- **Deployment Recommendation:** Deploy via forward-only Migration 4 for deployment automation pipelines.

---

### 2.3 Administrator Action Audit Logs (`public.admin_audit_logs`)
- **Found In:** `supabase_final_hardened_financial_migration.sql` (lines 52-69)
- **Object Schema:**
  ```sql
  CREATE TABLE IF NOT EXISTS public.admin_audit_logs (
      id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      admin_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
      action varchar(64) NOT NULL,
      target_entity varchar(64) NOT NULL,
      target_id uuid,
      details jsonb NOT NULL DEFAULT '{}'::jsonb,
      ip_address varchar(45),
      created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
  );
  ```
- **Why It Exists:** Provides an immutable audit trail of administrative actions (e.g. blocking users, approving listings, initiating manual refunds, adjusting ledger rules).
- **Difference from Canonical Migrations:** Canonical Migration 2 includes `public.payment_audit_logs` (tracking payment-specific RPC actions). `admin_audit_logs` covers broader platform administration.
- **Deployment Recommendation:** Deploy via forward-only Migration 4 to satisfy enterprise SOC2 / ISO compliance requirements.

---

### 2.4 Commission Adjustments / Credit Notes Ledger (`public.platform_commission_adjustments`)
- **Found In:** `supabase_final_hardened_financial_migration.sql` (lines 187-196)
- **Object Schema:**
  ```sql
  CREATE TABLE IF NOT EXISTS public.platform_commission_adjustments (
      id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      commission_id uuid NOT NULL REFERENCES public.platform_commissions(id) ON DELETE RESTRICT,
      refund_id uuid NOT NULL REFERENCES public.payment_refunds(id) ON DELETE RESTRICT,
      reversed_commission_paise bigint NOT NULL CHECK (reversed_commission_paise >= 0),
      reversed_gst_paise bigint NOT NULL CHECK (reversed_gst_paise >= 0),
      credit_note_number varchar(64) NOT NULL UNIQUE,
      created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
  );
  ```
- **Why It Exists:** When a student refund is confirmed, platform commission earned on the original rent transaction must legally be reversed via a GST-compliant credit note.
- **Difference from Canonical Migrations:** Migration 2 tracks landlord settlement clawbacks via `owner_settlement_adjustments`. `platform_commission_adjustments` tracks the platform revenue reversal side.
- **Deployment Recommendation:** Deploy via forward-only Migration 4 to complete financial tax reconciliation.

---

### 2.5 Overpayment & Late Capture Reconciliation Queue (`public.payment_reconciliation_queue`)
- **Found In:** `supabase_final_hardened_financial_migration.sql` (lines 198-212)
- **Object Schema:**
  ```sql
  CREATE TABLE IF NOT EXISTS public.payment_reconciliation_queue (
      id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      payment_id uuid NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
      checkout_attempt_id uuid REFERENCES public.payment_checkout_attempts(id) ON DELETE RESTRICT,
      reconciliation_type varchar(32) NOT NULL CHECK (reconciliation_type IN ('overpayment', 'late_capture_refund', 'unassigned_funds')),
      excess_amount_paise bigint NOT NULL CHECK (excess_amount_paise > 0),
      status varchar(32) NOT NULL DEFAULT 'Queued' CHECK (status IN ('Queued', 'Refund_Authorized', 'Reconciled', 'Ignored')),
      target_refund_id uuid REFERENCES public.payment_refunds(id) ON DELETE SET NULL,
      notes text,
      created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
      updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
  );
  ```
- **Why It Exists:** Handles edge cases where a student pays after reservation expiration or overpays an invoice balance.
- **Difference from Canonical Migrations:** Migration 2 creates `payment_reconciliation_jobs` (generic job queue). `payment_reconciliation_queue` specializes in discrepancy classifications.
- **Deployment Recommendation:** Deploy via forward-only Migration 4.

---

### 2.6 Payments Table Forward Metadata Columns
- **Found In:** `supabase_final_hardened_financial_migration.sql` (lines 214-220)
- **Columns:**
  ```sql
  ALTER TABLE public.payments 
      ADD COLUMN IF NOT EXISTS checkout_attempt_id uuid REFERENCES public.payment_checkout_attempts(id) ON DELETE SET NULL,
      ADD COLUMN IF NOT EXISTS used_for_activation boolean NOT NULL DEFAULT false,
      ADD COLUMN IF NOT EXISTS provider_payment_status varchar(32) DEFAULT 'captured';
  ```
- **Why They Exist:** 
  - `checkout_attempt_id`: Direct foreign key linking captured payment to initial checkout attempt.
  - `used_for_activation`: Boolean flag indicating whether this specific payment triggered booking activation.
  - `provider_payment_status`: Raw status reported by Razorpay gateway (passed by `verify-razorpay-payment` and `payment-webhook-receiver`).
- **Deployment Recommendation:** Deploy via forward-only Migration 4.

---

### 2.7 Current User Role Helper Procedure (`public.get_current_user_role()`)
- **Found In:** `supabase_final_hardened_financial_migration.sql` (lines 1380-1411)
- **Function Definition:**
  ```sql
  CREATE OR REPLACE FUNCTION public.get_current_user_role()
  RETURNS text
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
  AS $$
  DECLARE
      v_admin_role record;
      v_user_role text;
  BEGIN
      IF auth.uid() IS NULL THEN
          RETURN 'anon';
      END IF;

      SELECT role INTO v_admin_role
      FROM public.admin_user_roles
      WHERE user_id = auth.uid() AND is_active = true
      LIMIT 1;

      IF FOUND THEN
          RETURN v_admin_role.role;
      END IF;

      SELECT role INTO v_user_role
      FROM public.users
      WHERE id = auth.uid();

      RETURN COALESCE(v_user_role, 'student');
  END;
  $$;
  ```
- **Why It Exists:** Utility procedure allowing PostgREST clients and RPCs to dynamically query the caller's active role without joining `admin_user_roles` manually.
- **Deployment Recommendation:** Deploy via forward-only Migration 4.

---

## 3. SUMMARY OF PROPOSED FORWARD-ONLY MIGRATION

All 7 items described above have been assembled into a single, clean, forward-only migration:

**File:** [`proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql)

### Safety Guarantees of Proposed Migration 4:
1. **Preserves Existing Data:** All tables use `CREATE TABLE IF NOT EXISTS`, and columns use `ADD COLUMN IF NOT EXISTS`.
2. **Strict RLS:** All 5 new tables have RLS enabled with explicit `DROP POLICY IF EXISTS` guards.
3. **Foreign Key Integrity:** All foreign keys reference tables previously created in Migrations 0, 1, and 2.
4. **Security Definer Isolation:** Function `get_current_user_role()` explicitly sets `search_path = public, pg_temp`.
5. **No Migration History Rewrite:** Applying this file as Migration 4 requires zero edits to Migrations 0, 1, 2, or 3.

