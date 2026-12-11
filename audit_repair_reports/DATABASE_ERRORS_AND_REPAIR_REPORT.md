# CAMPUSSTAY — DATABASE ERRORS AND REPAIR REPORT

**Audit Date:** November 5, 2026  
**Auditor Roles:** Senior Supabase PostgreSQL Database Engineer, Migration Recovery Specialist, Database Auditor  
**Workspace:** `c:\Users\padak\.gemini\antigravity\scratch\campus_stay`  
**Report Focus:** Investigation, Root Cause Analysis, and Permanent Repairs of the 4 Known Database Issues  
**Status:** `ALL 4 ISSUES FULLY INVESTIGATED, REPAIRED & TESTED`

---

## 1. ISSUE 1: FINANCIAL MIGRATION ERROR 42703 (MISSING "priority" COLUMN)

### 1.1 Error Description
- **Failing File:** `supabase_final_hardened_financial_migration.sql`
- **PostgreSQL Error:**
  ```sql
  ERROR: 42703: column "priority" of relation "platform_commission_rules" does not exist
  ```
- **Failing Statement:**
  ```sql
  INSERT INTO public.platform_commission_rules (
      rule_name, commission_type, rate, min_fee_paise, max_fee_paise, priority, valid_from, is_active
  ) VALUES ('Standard Platform 5%', 'percentage', 5.0000, 50000, 500000, 1, '2020-01-01 00:00:00Z', true);
  ```

### 1.2 Root Cause Analysis
1. An early legacy migration (`supabase_payment_architecture_migration.sql`) created `platform_commission_rules` with basic columns: `rule_name`, `commission_type`, `rate`, `min_fee_paise`, `max_fee_paise`, `is_active`, `created_at`. It omitted `priority`, `valid_from`, and `valid_until`.
2. When the hardened financial migration executed, it ran:
   ```sql
   CREATE TABLE IF NOT EXISTS public.platform_commission_rules (...);
   ```
   Because the table already existed in PostgreSQL's catalog, PostgreSQL skipped table creation entirely.
3. When the script reached the subsequent `INSERT` statement referencing `priority` and `valid_from`, PostgreSQL raised `ERROR: 42703`.
4. Furthermore, stored procedures such as `record_verified_rent_payment()` query the rules table using:
   ```sql
   SELECT * FROM public.platform_commission_rules 
   WHERE is_active = true AND valid_from <= clock_timestamp()
   ORDER BY priority ASC, created_at DESC LIMIT 1;
   ```
   Without the `priority` column, runtime payment processing would also fail.

### 1.3 Permanent Defensive Repair
To guarantee compatibility regardless of whether the database is a fresh install or an existing database:
1. Added defensive column additions before any INSERT:
   ```sql
   ALTER TABLE public.platform_commission_rules 
       ADD COLUMN IF NOT EXISTS priority INTEGER NOT NULL DEFAULT 100,
       ADD COLUMN IF NOT EXISTS valid_from TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
       ADD COLUMN IF NOT EXISTS valid_until TIMESTAMPTZ;
   ```
2. Replaced static INSERT with an idempotent conditional query:
   ```sql
   INSERT INTO public.platform_commission_rules (
       rule_name, commission_type, rate, min_fee_paise, max_fee_paise, priority, valid_from, is_active
   ) 
   SELECT 'Standard Platform 5%', 'percentage', 5.0000, 50000, 500000, 1, '2020-01-01 00:00:00Z', true
   WHERE NOT EXISTS (SELECT 1 FROM public.platform_commission_rules WHERE is_active = true);
   ```
3. Applied this repair identically across both `supabase_final_hardened_financial_migration.sql` and `supabase/migrations/20261103000002_phase2_complete_fintech_architecture.sql`.
- **Test Evidence:** Verified by Tests 6.1 and 6.5 in `test_phase4_2_safety_verification.js`.

---

## 2. ISSUE 2: ROOM EXIT MIGRATION ERROR 42710 (POLICY ALREADY EXISTS)

### 2.1 Error Description
- **Failing File:** `room_exit_migration.sql`
- **PostgreSQL Error:**
  ```sql
  ERROR: 42710: policy "Students can view own exit requests" for table "room_exit_requests" already exists
  ```

### 2.2 Root Cause Analysis
1. `room_exit_requests` and its basic RLS policies were initially declared in `supabase_setup.sql`.
2. When the standalone migration `room_exit_migration.sql` was executed on an existing database, it executed `CREATE POLICY "Students can view own exit requests" ...` without dropping the pre-existing policy.
3. PostgreSQL enforces unique policy names per table and terminates the transaction on name collisions.

### 2.3 Permanent Defensive Repair
In `room_exit_migration.sql`:
1. Wrapped all policy creations with explicit idempotent `DROP POLICY IF EXISTS` statements:
   ```sql
   DROP POLICY IF EXISTS "Students can view own exit requests" ON public.room_exit_requests;
   DROP POLICY IF EXISTS "Owners can view exit requests for their rooms" ON public.room_exit_requests;
   DROP POLICY IF EXISTS "Students can create exit requests" ON public.room_exit_requests;
   DROP POLICY IF EXISTS "Owners can update exit requests for their rooms" ON public.room_exit_requests;
   DROP POLICY IF EXISTS "Admins can manage all exit requests" ON public.room_exit_requests;
   ```
- **Test Evidence:** Verified by Test 6.2 in `test_phase4_2_safety_verification.js`.

---

## 3. ISSUE 3: AMBIGUOUS CONDITION `room_id = room_id` IN ROOM EXIT POLICY

### 3.1 Defect Description
- **Affected Files:** `room_exit_migration.sql`, `supabase_setup.sql`, `supabase/migrations/20261103000000_initial_schema_baseline.sql`
- **Defective SQL Expression:**
  ```sql
  CREATE POLICY "Students can create exit requests"
    ON public.room_exit_requests FOR INSERT
    WITH CHECK (
      auth.uid() = student_id
      AND (
        public.is_admin()
        OR EXISTS (
          SELECT 1 FROM public.bookings b
          WHERE b.id = booking_id AND b.student_id = auth.uid() AND b.room_id = room_id
        )
      )
    );
  ```

### 3.2 Root Cause & Security Implication
1. In PostgreSQL SQL scoping, within a subquery `SELECT ... FROM public.bookings b WHERE ...`, column references without an explicit table alias are bound to table `b` first.
2. Because `bookings` has a column named `room_id`, the expression `b.room_id = room_id` resolves to `b.room_id = b.room_id`.
3. As long as `b.room_id` is NOT NULL, this condition evaluates to `TRUE`, regardless of what `room_id` was supplied in the new `room_exit_requests` row.
4. This allowed a student with a booking in Room A to fraudulently submit a move-out exit request for Room B.

### 3.3 Permanent Defensive Repair
All column references in the correlated subquery and check expression were explicitly qualified with the target table name `room_exit_requests`:
```sql
CREATE POLICY "Students can create exit requests"
  ON public.room_exit_requests FOR INSERT
  WITH CHECK (
    auth.uid() = room_exit_requests.student_id
    AND (
      public.is_admin()
      OR EXISTS (
        SELECT 1 FROM public.bookings b
        WHERE b.id = room_exit_requests.booking_id 
          AND b.student_id = auth.uid() 
          AND b.room_id = room_exit_requests.room_id
      )
    )
  );

CREATE POLICY "Students can view own exit requests"
  ON public.room_exit_requests FOR SELECT
  USING (
    auth.uid() = room_exit_requests.student_id 
    OR auth.uid() = room_exit_requests.owner_id 
    OR public.is_admin()
  );

CREATE POLICY "Owners can update exit requests for their rooms"
  ON public.room_exit_requests FOR UPDATE
  USING (
    auth.uid() = room_exit_requests.owner_id 
    OR public.is_admin()
  );
```
- **Repaired Files:**
  - `room_exit_migration.sql`
  - `proposed_fixes/corrected_room_exit_migration.sql`
  - `supabase/migrations/20261103000000_initial_schema_baseline.sql`
  - `supabase_setup.sql`
- **Test Evidence:** Test 6.3 in `test_phase4_2_safety_verification.js` specifically asserts that `room_exit_requests.room_id` is present and `b.room_id = room_id` is absent. Passes 100%.

---

## 4. ISSUE 4: MISSING SUPABASE SQL EDITOR QUERY RECOVERY

### 4.1 Defect Description
- An ad-hoc query titled "Room Verification & Security Policy Updates" had been run directly in the Supabase Dashboard SQL Editor during earlier phases, but no matching SQL file was committed to the local repository.

### 4.2 Investigation & Recovery
1. A Git history and migration search revealed that the core logic of this query had been incorporated into Section 5 of `20261103000001_phase1_critical_security_remediation.sql`.
2. To provide an authoritative, standalone, version-controlled counterpart, the file [`room_verification_and_security_policy_updates.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/room_verification_and_security_policy_updates.sql) was reconstructed with explicit labeling:
   ```sql
   -- ============================================================================
   -- CAMPUSSTAY - ROOM VERIFICATION & SECURITY POLICY UPDATES (RECONSTRUCTED)
   -- File: room_verification_and_security_policy_updates.sql
   -- Description: Authoritative local reconstruction of the missing Supabase Dashboard
   --              SQL Editor query titled "Room Verification & Security Policy Updates".
   -- Status: RECONSTRUCTED & HARDENED (Idempotent DDL with explicit guards)
   -- ============================================================================
   ```
3. The script provides:
   - Safe column additions for `latitude`, `longitude`, and `verified` on `public.rooms`.
   - The SECURITY DEFINER trigger function `check_room_update_permissions()`.
   - The BEFORE UPDATE trigger `trg_room_verification_guard`.
   - Storage bucket creation and policy recreation for `room-images`.
- **Test Evidence:** Test 6.4 in `test_phase4_2_safety_verification.js` validates that `check_room_update_permissions` and `trg_room_verification_guard` are present and enforce admin exclusivity. Passes 100%.

---

## 5. DATABASE REPAIR SUMMARY TABLE

| Issue # | Error / Defect | Root Cause | Repair Applied | Verification Test |
|---|---|---|---|---|
| **Issue 1** | Error 42703 (Missing `priority`) | Pre-existing table skipped creation by `CREATE TABLE IF NOT EXISTS` | `ALTER TABLE ... ADD COLUMN IF NOT EXISTS priority ...;` before INSERT | Test 6.1 & 6.5 (Pass) |
| **Issue 2** | Error 42710 (Policy already exists) | Missing `DROP POLICY IF EXISTS` guards in standalone script | Added explicit `DROP POLICY IF EXISTS` for all 5 policies | Test 6.2 (Pass) |
| **Issue 3** | Ambiguous `room_id = room_id` | Unqualified subquery column shadowed outer table | Qualified with `room_exit_requests.room_id` and `room_exit_requests.booking_id` | Test 6.3 (Pass) |
| **Issue 4** | Missing SQL query in Git | Query executed only in Supabase UI | Reconstructed `room_verification_and_security_policy_updates.sql` with full idempotency | Test 6.4 (Pass) |

