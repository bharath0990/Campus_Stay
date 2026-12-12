# CAMPUSSTAY — PHASE 4.1 DATABASE MIGRATION DEPLOYMENT GUIDE

**Document Version:** 1.0.0  
**Audit Date:** November 3, 2026  
**Status:** AUTHORITATIVE & APPROVED FOR STAGING DEPLOYMENT  
**Target Environment:** Staging Supabase PostgreSQL Instance  

---

## 1. Overview & Migration Architecture

CampusStay database migrations follow the standard Supabase timestamped migration format (`<timestamp>_<name>.sql`) located in `supabase/migrations/`. 

Prior to Phase 4.1, the repository contained a root setup script `supabase_setup.sql` alongside numbered delta migrations (Phases 1, 2, and 3) in `supabase/migrations/`. This created a critical operational hazard: if a developer ran standard `supabase db push` on a fresh staging environment, the Supabase CLI would attempt to execute `20261103000001_phase1_...` first, causing immediate SQL failure because base tables (`users`, `rooms`, `bookings`) did not yet exist. Furthermore, previous documentation referenced a non-existent CLI flag `supabase db push --file <filename>`.

In Phase 4.1:
1. `supabase_setup.sql` has been baseline-codified into `supabase/migrations/20261103000000_initial_schema_baseline.sql`.
2. All 4 migrations are strictly ordered and tracked by the Supabase CLI schema migration engine (`supabase_migrations.schema_migrations`).

---

## 2. Migration Inventory & Dependency Graph

```mermaid
flowchart TD
    M0["20261103000000_initial_schema_baseline.sql<br/>(Core Schema, Enums, Base RLS, Booking/Room Tables)"]
    M1["20261103000001_phase1_critical_security_remediation.sql<br/>(RLS Hardening, PII Views, Document Storage Policies, Safe Roles)"]
    M2["20261103000002_phase2_complete_fintech_architecture.sql<br/>(Razorpay Ledger, Double-Entry Bookkeeping, Invoicing, Escrow Settlements)"]
    M3["20261103000003_phase3_cross_platform_complete_features.sql<br/>(Verified Reviews, Digital Lease Tokens, Push Triggers, Admin Overrides)"]

    M0 --> M1
    M1 --> M2
    M2 --> M3
```

### Migration Breakdown:
1. **`20261103000000_initial_schema_baseline.sql`**:
   - Creates custom types: `user_role`, `room_type`, `booking_status`, `payment_status`.
   - Creates core tables: `users`, `rooms`, `room_images`, `bookings`, `reviews`, `favorites`, `messages`.
   - Enables initial Row-Level Security (RLS) on all base tables.
2. **`20261103000001_phase1_critical_security_remediation.sql`**:
   - Patches storage bucket policies (`room-images`, `verification-documents`, `lease-documents`).
   - Introduces `user_public_profiles` view to prevent PII harvesting (email, phone).
   - Introduces `admin_user_roles` table for granular RBAC.
   - Prevents client-side role privilege escalation in `users` table via strict triggers.
3. **`20261103000002_phase2_complete_fintech_architecture.sql`**:
   - Establishes double-entry financial accounting ledgers (`financial_ledger_entries`, `financial_accounts`).
   - Creates `razorpay_orders`, `razorpay_payments`, `invoices`, `refund_requests`, `owner_payout_accounts`.
   - Implements atomic stored procedures: `record_verified_payment`, `create_ledger_entry`, `process_owner_settlement`.
4. **`20261103000003_phase3_cross_platform_complete_features.sql`**:
   - Implements review verification invariants: only tenants with completed bookings can review a property.
   - Establishes digital lease agreements (`lease_agreements`) with unique verification tokens.
   - Creates support dispute handling (`dispute_tickets`) and notification dispatch triggers.

---

## 3. Mandatory Pre-Migration Safety Backup

> [!WARNING]
> **DO NOT ASSUME POINT-IN-TIME RECOVERY (PITR) IS AVAILABLE ON STAGING.**
> PITR is typically an enterprise or paid tier feature and is frequently unavailable or disabled on staging environments. You MUST execute a physical logical backup before executing migrations.

### Step 3.1: Generate Logical Database Dump
Execute from your authenticated terminal:

```bash
# Using Supabase CLI:
supabase db dump -f backup_campusstay_staging_pre_migration.sql

# Alternatively, using native PostgreSQL pg_dump:
pg_dump --host=db.<staging-ref>.supabase.co \
        --port=5432 \
        --username=postgres \
        --clean \
        --if-exists \
        --format=plain \
        --file=backup_campusstay_staging_pre_migration.sql \
        postgres
```

Store this backup artifact securely in a staging backup vault prior to proceeding.

---

## 4. Staging Deployment Pathways

Choose the deployment pathway that matches the current state of your staging Supabase database.

### Pathway A: Fresh Staging Database Initialization (Recommended)
Use this pathway when provisioning a newly created Supabase staging project or performing a clean reset.

1. **Link Staging Project**:
   ```bash
   supabase link --project-ref <staging-project-ref>
   ```

2. **Execute Chronological Migrations**:
   ```bash
   # Supabase CLI detects all 4 unapplied migrations in supabase/migrations/
   # and applies them in strict timestamp order:
   supabase db push
   ```

3. **Verify Migration Status**:
   ```bash
   supabase migration list
   ```
   **Expected Output:**
   ```text
   LOCAL   REMOTE  NAME
   --------------------------------------------------------------
   YES     YES     20261103000000_initial_schema_baseline.sql
   YES     YES     20261103000001_phase1_critical_security_remediation.sql
   YES     YES     20261103000002_phase2_complete_fintech_architecture.sql
   YES     YES     20261103000003_phase3_cross_platform_complete_features.sql
   ```

---

### Pathway B: Existing Staging Database Upgrade
Use this pathway if your staging database **already had `supabase_setup.sql` executed manually in the past**, but does not have the subsequent security, fintech, and cross-platform migrations.

If you run `supabase db push` on an existing database without baseline repair, it will attempt to rerun `20261103000000_initial_schema_baseline.sql` and fail with table/type collision errors.

1. **Mark Baseline Migration as Applied**:
   ```bash
   supabase migration repair --status applied 20261103000000
   ```
   *This informs Supabase CLI that the baseline schema already exists in the remote database without re-executing it.*

2. **Push Remaining Delta Migrations**:
   ```bash
   supabase db push
   ```
   *This applies migrations 1, 2, and 3 cleanly on top of the existing baseline.*

3. **Verify Status**:
   ```bash
   supabase migration list
   ```
   All 4 migrations should now display `YES | YES`.

---

### Pathway C: Manual Web Dashboard SQL Editor Deployment
If your staging environment does not have Supabase CLI network access or if team policy mandates execution via Supabase Web Dashboard:

1. Open **Supabase Dashboard** $\rightarrow$ **Project Settings** $\rightarrow$ **SQL Editor**.
2. **Step 1 (If Fresh DB Only)**: Copy contents of `supabase/migrations/20261103000000_initial_schema_baseline.sql` and click **Run**.
3. **Step 2**: Copy contents of `supabase/migrations/20261103000001_phase1_critical_security_remediation.sql` and click **Run**.
4. **Step 3**: Copy contents of `supabase/migrations/20261103000002_phase2_complete_fintech_architecture.sql` and click **Run**.
5. **Step 4**: Copy contents of `supabase/migrations/20261103000003_phase3_cross_platform_complete_features.sql` and click **Run**.

> [!NOTE]
> Every individual migration file begins with `BEGIN;` and ends with `COMMIT;`. If any syntax, permission, or constraint error occurs, the entire migration block will automatically roll back without leaving the database in an inconsistent state.

---

## 5. Storage Buckets Initialization

Following database migrations, verify that the three required storage buckets exist and have the proper visibility flags set in Supabase Dashboard $\rightarrow$ **Storage**:

```sql
-- Verify storage bucket configuration in Staging SQL Editor:
INSERT INTO storage.buckets (id, name, public)
VALUES 
  ('room-images', 'room-images', true),
  ('verification-documents', 'verification-documents', false),
  ('lease-documents', 'lease-documents', false)
ON CONFLICT (id) DO UPDATE SET public = EXCLUDED.public;
```

### Storage Bucket Directory Architecture:
- `room-images`:
  - `listings/{room_id}/*` $\rightarrow$ Public read
  - `avatars/{user_id}/*` $\rightarrow$ Public read, upload restricted to `{user_id}`
- `verification-documents`:
  - `kyc/{user_id}/*` $\rightarrow$ Strictly private; accessible ONLY via signed URLs (300s expiry) or by authenticated `super_admin`/`compliance_admin`
- `lease-documents`:
  - `agreements/{lease_id}/*` $\rightarrow$ Strictly private; accessible ONLY via signed URLs to the tenant, owner, or legal admin

---

## 6. Post-Migration Verification Queries

Execute these smoke queries in the Staging SQL Editor to verify complete schema integrity:

```sql
-- 1. Verify RLS is enabled on all tables:
SELECT tablename, rowsecurity 
FROM pg_tables 
WHERE schemaname = 'public' 
  AND rowsecurity = false;
-- Expected Result: 0 rows (all public tables must have rowsecurity = true)

-- 2. Verify Ledger Accounts Seeding:
SELECT account_number, account_name, account_type 
FROM public.financial_accounts 
ORDER BY account_number;
-- Expected Result: 6 rows (1000 Cash Clearing, 1010 Bank Escrow, 2000 Owner Payables, 2010 Refund Payables, 4000 Platform Commission, 5000 Payment Gateway Fees)

-- 3. Verify Admin User Roles Table:
SELECT column_name, data_type 
FROM information_schema.columns 
WHERE table_name = 'admin_user_roles';
-- Expected Result: user_id (uuid), role (admin_role), is_active (boolean), created_at (timestamptz)
```

---

## 7. Migration Rollback Procedure

If a migration fails or a critical regression is discovered during post-deployment verification:

1. **Restore Pre-Migration Dump**:
   ```bash
   psql --host=db.<staging-ref>.supabase.co \
        --port=5432 \
        --username=postgres \
        --dbname=postgres \
        -f backup_campusstay_staging_pre_migration.sql
   ```
2. **Reload PostgREST Schema Cache**:
   ```sql
   NOTIFY pgrst, 'reload schema';
   ```
3. **DO NOT** attempt to write ad-hoc SQL drop statements in real time. Full restoration from the pre-migration dump guarantees zero drift and restores 100% database state consistency.

