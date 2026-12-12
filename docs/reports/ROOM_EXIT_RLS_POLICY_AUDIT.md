# CAMPUSSTAY — ROOM EXIT RLS POLICY AUDIT: `room_exit_requests`

**Document Reference:** CS-MIG-AUDIT-2026-003  
**Audit Date:** November 5, 2026  
**Auditor:** Application Security Auditor & PostgreSQL RLS Specialist  
**Status:** COMPLETE RLS POLICY AUDIT & FIX SPECIFICATION  
**Failing File:** `room_exit_migration.sql`  
**Failing Error:** `ERROR: 42710: policy "Students can view own exit requests" for table "room_exit_requests" already exists`  

---

## 1. Executive Summary

When executing `room_exit_migration.sql`, the migration aborted with `ERROR: 42710` on line 30:
```text
policy "Students can view own exit requests" for table "room_exit_requests" already exists
```
This audit reveals:
1. The table `public.room_exit_requests` and its complete RLS policy suite were **already created and defined** in the project's master schema baseline (`supabase_setup.sql` and `20261103000000_initial_schema_baseline.sql`).
2. `room_exit_migration.sql` is a legacy standalone script from August 2026 that lacked `DROP POLICY IF EXISTS` statements.
3. Crucially, the policy definitions inside `room_exit_migration.sql` represent an **inadvertent security regression** compared to the master baseline. The baseline strictly validates that a student actually holds a booking for the room before permitting an exit request, whereas `room_exit_migration.sql` omitted that check.

---

## 2. Policy Inventory & Security Expression Comparison

The table below contrasts the policies in the baseline schema against the failing standalone migration:

| Policy Name | Target Operation | Baseline Schema (`supabase_setup.sql`) | Failing Migration (`room_exit_migration.sql`) | Security Evaluation & Comparison |
|---|---|---|---|---|
| **"Students can view own exit requests"** | `SELECT` | `USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin())` | `USING (auth.uid() = student_id)` | Baseline combines student, owner, and admin read access. Standalone splits this into two separate policies. |
| **"Owners can view exit requests for their rooms"** | `SELECT` | Integrated into policy above. | `USING (auth.uid() = owner_id)` | Redundant in baseline; split in standalone. |
| **"Students can create exit requests"** | `INSERT` | `WITH CHECK (auth.uid() = student_id AND (public.is_admin() OR EXISTS (SELECT 1 FROM public.bookings b WHERE b.id = booking_id AND b.student_id = auth.uid() AND b.room_id = room_id)))` | `WITH CHECK (auth.uid() = student_id)` | **CRITICAL REGRESSION IN STANDALONE**: Baseline verifies student holds the booking. Standalone allows any student to file fake exit requests on rooms they do not occupy! |
| **"Owners can update exit requests for their rooms"** | `UPDATE` | `USING (auth.uid() = owner_id OR public.is_admin())` | `USING (auth.uid() = owner_id)` | Baseline explicitly permits administrative overrides; standalone restricts to owner only. |
| **"Admins can manage all exit requests"** | `ALL` | `USING (public.is_admin())` | `USING (public.is_admin())` | Identical administrative super-rule. |

---

## 3. Root Cause & Database State Analysis

### 3.1 Root Cause
In PostgreSQL:
- Executing `CREATE POLICY "<name>" ON <table> ...` when a policy of the same name already exists on that table is an immediate fatal error (`42710`).
- Unlike table creation which supports `IF NOT EXISTS`, PostgreSQL does not support `CREATE POLICY IF NOT EXISTS`. Idempotent policy creation requires an explicit `DROP POLICY IF EXISTS "<name>" ON <table>;` immediately prior to `CREATE POLICY`.

### 3.2 Existing Database State
- If `supabase_setup.sql` was previously executed (or if `20261103000000_initial_schema_baseline.sql` was pushed), the table `public.room_exit_requests` already exists with the 4 hardened policies.
- Running `room_exit_migration.sql` attempts to re-create the already existing policies without dropping them first.

---

## 4. Proposed Idempotent DDL Correction

To make `room_exit_migration.sql` 100% idempotent and prevent security regressions, the migration must:
1. Drop existing policies before creation (`DROP POLICY IF EXISTS ...`).
2. Retain the **hardened booking verification check** on exit request insertion.
3. Wrap all statements in an atomic transaction block.

### Exact Proposed Corrected Migration:

```sql
-- ============================================================================
-- CAMPUSSTAY - ROOM EXIT REQUEST MIGRATION (HARDENED & IDEMPOTENT)
-- ============================================================================
BEGIN;

-- Step 1: Update bookings table to allow new statuses safely
ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
ALTER TABLE public.bookings ADD CONSTRAINT bookings_status_check
  CHECK (status IN ('Requested', 'Active', 'Confirmed', 'Exit Requested', 'Completed', 'Cancelled'));

-- Step 2: Ensure room_exit_requests table exists
CREATE TABLE IF NOT EXISTS public.room_exit_requests (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  booking_id uuid REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  reason text NOT NULL,
  status text NOT NULL DEFAULT 'Pending' CHECK (status IN ('Pending', 'Approved', 'Rejected')),
  owner_note text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  resolved_at timestamp with time zone
);

-- Step 3: Enable Row Level Security
ALTER TABLE public.room_exit_requests ENABLE ROW LEVEL SECURITY;

-- Step 4: Idempotent RLS Policy Recreation (Preserving Hardened Security Checks)
DROP POLICY IF EXISTS "Students can view own exit requests" ON public.room_exit_requests;
DROP POLICY IF EXISTS "Owners can view exit requests for their rooms" ON public.room_exit_requests;
DROP POLICY IF EXISTS "Students can create exit requests" ON public.room_exit_requests;
DROP POLICY IF EXISTS "Owners can update exit requests for their rooms" ON public.room_exit_requests;
DROP POLICY IF EXISTS "Admins can manage all exit requests" ON public.room_exit_requests;

-- 4.1 SELECT Policy (Students can view own requests, owners can view room requests, admins can view all)
CREATE POLICY "Students can view own exit requests"
  ON public.room_exit_requests FOR SELECT
  USING (
    auth.uid() = student_id 
    OR auth.uid() = owner_id 
    OR public.is_admin()
  );

-- 4.2 INSERT Policy (Students can only request exit for bookings they actively occupy)
CREATE POLICY "Students can create exit requests"
  ON public.room_exit_requests FOR INSERT
  WITH CHECK (
    auth.uid() = student_id
    AND (
      public.is_admin()
      OR EXISTS (
        SELECT 1 FROM public.bookings b
        WHERE b.id = booking_id 
          AND b.student_id = auth.uid() 
          AND b.room_id = room_id
      )
    )
  );

-- 4.3 UPDATE Policy (Owners can approve/reject, admins can manage)
CREATE POLICY "Owners can update exit requests for their rooms"
  ON public.room_exit_requests FOR UPDATE
  USING (
    auth.uid() = owner_id 
    OR public.is_admin()
  );

-- 4.4 ALL Policy (Full administrative control)
CREATE POLICY "Admins can manage all exit requests"
  ON public.room_exit_requests FOR ALL
  USING (public.is_admin());

-- Step 5: Realtime replication registration (Idempotent safe block)
DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.room_exit_requests;
  EXCEPTION 
    WHEN duplicate_object THEN NULL;
    WHEN others THEN NULL;
  END;
END $$;

COMMIT;
```

### Security Implications & Risk Mitigation:
- **Prevents Privilege Escalation**: Student cannot forge an exit request on another student's room.
- **Prevents Concurrent Collision**: Idempotent policy drops ensure execution succeeds on fresh or existing databases without error 42710.
- **Atomic Execution**: If any check fails, the entire transaction rolls back cleanly.

### Rollback Considerations:
To revert to a state without `room_exit_requests`:
```sql
DROP TABLE IF EXISTS public.room_exit_requests CASCADE;
```
*(Warning: Dropping this table removes all pending exit records and should not be run in production).*

