# CAMPUSSTAY — DATABASE MIGRATION ERROR ANALYSIS

**Document Reference:** CS-MIG-AUDIT-2026-001  
**Audit Date:** November 5, 2026  
**Auditor:** Senior Supabase PostgreSQL Database Engineer & Migration Recovery Specialist  
**Status:** COMPLETE INVESTIGATION & ROOT CAUSE ANALYSIS  
**Target Files:**
- `supabase_final_hardened_financial_migration.sql`
- `room_exit_migration.sql`
- Supabase Dashboard Snippet: "Room Verification & Security Policy Updates"

---

## 1. Executive Summary

During database management operations on CampusStay, three critical database migration and recovery issues were reported:
1. **Issue 1 (Financial Migration Failure)**: `supabase_final_hardened_financial_migration.sql` failed with:
   ```text
   ERROR: 42703: column "priority" of relation "platform_commission_rules" does not exist
   ```
2. **Issue 2 (Room Exit Migration Failure)**: `room_exit_migration.sql` failed with:
   ```text
   ERROR: 42710: policy "Students can view own exit requests" for table "room_exit_requests" already exists
   ```
3. **Issue 3 (Missing SQL File)**: Supabase dashboard displays a migration or saved query titled `"Room Verification & Security Policy Updates"`, but no matching `.sql` file existed under that exact filename in the local workspace.

This report delivers the comprehensive forensic investigation, root cause determination, and architectural relationship mapping across all database scripts in the repository.

---

## 2. Root Cause Analysis: Issue 1 (Financial Migration Failure)

### 2.1 Failing Statement & Exact Context
In `supabase_final_hardened_financial_migration.sql` (lines 69–89):

```sql
-- 3. HARDEN COMMISSION RULES SCHEMA
CREATE TABLE IF NOT EXISTS public.platform_commission_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    rule_name VARCHAR(64) NOT NULL,
    commission_type VARCHAR(16) NOT NULL CHECK (commission_type IN ('percentage', 'fixed')),
    rate NUMERIC(10, 4) NOT NULL CHECK (rate >= 0),
    min_fee_paise BIGINT NOT NULL DEFAULT 0 CHECK (min_fee_paise >= 0),
    max_fee_paise BIGINT NOT NULL DEFAULT 0 CHECK (max_fee_paise >= 0),
    priority INTEGER NOT NULL DEFAULT 100,
    valid_from TIMESTAMPTZ NOT NULL,
    valid_until TIMESTAMPTZ,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

-- Seed default standard platform rule if none exists
INSERT INTO public.platform_commission_rules (
    rule_name, commission_type, rate, min_fee_paise, max_fee_paise, priority, valid_from, is_active
) 
SELECT 'Standard Platform 5%', 'percentage', 5.0000, 50000, 500000, 1, '2020-01-01 00:00:00Z', true
WHERE NOT EXISTS (SELECT 1 FROM public.platform_commission_rules WHERE is_active = true);
```

### 2.2 Forensic Mechanism
1. **Prior Schema Creation**: An earlier migration file, `supabase_payment_architecture_migration.sql` (dated October 30, 2026), originally created `public.platform_commission_rules` with this structure:
   ```sql
   CREATE TABLE IF NOT EXISTS public.platform_commission_rules (
     id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
     rule_name text NOT NULL,
     is_active boolean DEFAULT true,
     commission_type text NOT NULL CHECK (commission_type IN ('percentage', 'fixed')),
     rate numeric(5,2) NOT NULL DEFAULT 5.00 CHECK (rate >= 0),
     min_fee_paise bigint DEFAULT 0,
     max_fee_paise bigint DEFAULT 0,
     applicable_role text DEFAULT 'owner',
     created_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
     created_at timestamp with time zone ...,
     updated_at timestamp with time zone ...
   );
   ```
   **Crucially, this earlier table definition did NOT include `priority`, `valid_from`, or `valid_until` columns.**
2. **Behavior of `CREATE TABLE IF NOT EXISTS`**: When `supabase_final_hardened_financial_migration.sql` executed against a database where `supabase_payment_architecture_migration.sql` had already run, PostgreSQL encountered `CREATE TABLE IF NOT EXISTS`. Because the relation `platform_commission_rules` already existed, PostgreSQL **silently skipped table creation without adding the missing columns**.
3. **Column Absence on INSERT**: Immediately following, the script attempted to insert rows referencing `priority` and `valid_from`. Because the existing table lacked those columns, PostgreSQL halted with:
   `ERROR: 42703: column "priority" of relation "platform_commission_rules" does not exist`.

### 2.3 Partial Execution State
Because `supabase_final_hardened_financial_migration.sql` was not wrapped in an explicit `BEGIN ... COMMIT` transaction block:
- **Steps 1 & 2 Executed**: The storage policy drops (Step 1) and the creation of `public.admin_user_roles` table (Step 2) succeeded and remained committed in the database.
- **Step 3 Failed**: The script aborted at line 84, leaving subsequent FinTech objects (invoices, ledgers, checkout attempts, refund triggers) unexecuted.

---

## 3. Root Cause Analysis: Issue 2 (Room Exit Migration Failure)

### 3.1 Failing Statement & Exact Context
In `room_exit_migration.sql` (lines 28–33):

```sql
-- Step 4: RLS Policies
CREATE POLICY "Students can view own exit requests"
  ON public.room_exit_requests FOR SELECT
  USING (auth.uid() = student_id);
```

### 3.2 Forensic Mechanism
1. **Pre-Existing Policy in Baseline Schema**: The main baseline schema (`supabase_setup.sql` and `supabase/migrations/20261103000000_initial_schema_baseline.sql`, lines 652–655) already defines:
   ```sql
   DROP POLICY IF EXISTS "Students can view own exit requests" ON public.room_exit_requests;
   CREATE POLICY "Students can view own exit requests"
     ON public.room_exit_requests FOR SELECT
     USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());
   ```
2. **Missing `DROP POLICY IF EXISTS` in Standalone File**: `room_exit_migration.sql` is a legacy standalone script (dated August 8, 2026) that used bare `CREATE POLICY` statements without `DROP POLICY IF EXISTS` guards.
3. **PostgreSQL Invariant**: When an operator executes `CREATE POLICY <name>` on a table where a policy of that exact name already exists, PostgreSQL raises:
   `ERROR: 42710: policy "Students can view own exit requests" for table "room_exit_requests" already exists`.
4. **Security Model Regression in Standalone Script**:
   Furthermore, the policy in `room_exit_migration.sql` is strictly weaker than the baseline:
   - Baseline INSERT policy requires that the student hold an active booking for that room (`EXISTS (SELECT 1 FROM public.bookings b WHERE b.id = booking_id AND b.student_id = auth.uid() AND b.room_id = room_id)`).
   - `room_exit_migration.sql` omitted the booking validation check entirely, which would allow unauthorized exit requests to be created.

---

## 4. Root Cause Analysis: Issue 3 (Missing "Room Verification & Security Policy Updates" SQL File)

### 4.1 Exhaustive Repository & Git Forensic Findings
A complete search of all Git commits, tree diffs, reflogs, and files revealed:
1. **No Standalone File Ever Existed in Git**: No file named `room_verification_and_security_policy_updates.sql` or similar was ever committed or deleted in the Git history.
2. **Origin of the Name in Supabase**: In Supabase Cloud and Supabase Studio, user-executed queries in the **SQL Editor** are saved in Supabase project metadata as named snippets (e.g. "Room Verification & Security Policy Updates"). When queries are run in the web dashboard, they are not saved to the local repository.
3. **The Exact Logic Exists Across Two Repository Files**:
   - In [`supabase/migrations/20261103000001_phase1_critical_security_remediation.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/supabase/migrations/20261103000001_phase1_critical_security_remediation.sql) (Section 5, lines 573–594):
     ```sql
     -- 5. DEF-DB-03: PREVENT PROPERTY OWNERS FROM SELF-VERIFYING ROOMS
     CREATE OR REPLACE FUNCTION public.check_room_update_permissions()
     RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER AS $$
     BEGIN
       IF NOT public.is_admin() THEN
         IF OLD.verified <> NEW.verified THEN
           RAISE EXCEPTION 'Security Policy Violation: Only administrators can modify room verification status';
         END IF;
         IF OLD.owner_id <> NEW.owner_id THEN
           RAISE EXCEPTION 'Security Policy Violation: Cannot reassign room ownership';
         END IF;
       END IF;
       RETURN NEW;
     END;
     $$;

     DROP TRIGGER IF EXISTS trg_room_verification_guard ON public.rooms;
     CREATE TRIGGER trg_room_verification_guard
       BEFORE UPDATE ON public.rooms
       FOR EACH ROW EXECUTE PROCEDURE public.check_room_update_permissions();
     ```
   - In [`supabase_setup_updates.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/supabase_setup_updates.sql) (Sections 5, 7, 8):
     Contains the storage policies for `room-images` and `verification-documents`, open SELECT policies on `public.rooms`, and update restrictions.

---

## 5. Architectural Inconsistency & Migration Hierarchy Audit

```mermaid
flowchart TD
    subgraph Legacy Ad-Hoc Root Scripts (Prone to Collisions)
        L1[room_exit_migration.sql<br/>Aug 2026 - Bare CREATE POLICY]
        L2[supabase_payment_architecture_migration.sql<br/>Oct 30, 2026 - Commission rules without priority]
        L3[supabase_final_hardened_financial_migration.sql<br/>Oct 31, 2026 - Expects priority column]
        L4[supabase_setup_updates.sql<br/>Nov 3, 2026 - Ad-hoc patches]
    end

    subgraph Canonical Ordered Supabase Migration Pipeline (Recommended)
        M0[20261103000000_initial_schema_baseline.sql<br/>Full core schema & exit policies]
        M1[20261103000001_phase1_critical_security_remediation.sql<br/>Room verification guard & RLS]
        M2[20261103000002_phase2_complete_fintech_architecture.sql<br/>Platform commission rules with priority]
        M3[20261103000003_phase3_cross_platform_complete_features.sql<br/>Review invariants & lease tokens]
    end

    M0 --> M1 --> M2 --> M3
```

### Crucial Architectural Discovery:
The project contains two divergent migration paradigms:
1. **Ad-Hoc Root Scripts**: Legacy scripts (`supabase_payment_architecture_migration.sql`, `supabase_final_hardened_financial_migration.sql`, `room_exit_migration.sql`) created at different points during early development. Running them piecemeal causes out-of-order schema collisions and missing column errors.
2. **Canonical Versioned Migrations (`supabase/migrations/`)**: The 4 ordered migrations (`20261103000000` through `20261103000003`) created in Phase 4 already consolidate, resolve, and properly sequence all room exit requests, room verification guards, and commission rules with priority!

Detailed reports and the remediation plan are documented in the companion reports.

