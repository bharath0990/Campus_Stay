# CAMPUSSTAY — FINAL SUPABASE DEPLOYMENT ORDER & EXECUTION RUNBOOK

**Audit Date:** November 6, 2026  
**Auditor Roles:** Senior Supabase DevOps Engineer, PostgreSQL Database Administrator, Application Security Auditor  
**Workspace:** `c:\Users\padak\.gemini\antigravity\scratch\campus_stay`  
**Deployment Target:** Supabase PostgreSQL Database (Staging / Production)  
**Status:** `READY FOR REVIEW & USER APPROVAL (DO NOT AUTO-EXECUTE)`

---

## 1. EXECUTIVE DEPLOYMENT STRATEGY

The SQL consolidation audit established that the project repository contains 19 SQL files, creating severe risk of deployment collisions, policy overwrites, and migration failures if run haphazardly.

The authoritative deployment strategy resolves this complexity through **strict consolidation**:
- **Only the canonical migration sequence (`supabase/migrations/`) must be deployed.**
- All standalone, historical, and modular scripts must be **strictly skipped** to protect existing database records, preserve hardened RLS policies, and avoid syntax collisions.
- Legitimate standalone features (admin invitations, audit logs, commission credit notes) are deployed safely via **forward-only Migration 4**.

---

## 2. DEPLOYMENT MATRIX: FILES TO DEPLOY VS FILES TO SKIP

### 2.1 The 5 Files to Deploy (Canonical Sequence)

| Order | Migration File Path | Description | Safety Rationale |
|---|---|---|---|
| **1** | [`supabase/migrations/20261103000000_initial_schema_baseline.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/supabase/migrations/20261103000000_initial_schema_baseline.sql) | Baseline Schema: 18 tables, users, rooms, bookings, deletion requests, room exits | Establishes foundational schema with clean foreign keys. |
| **2** | [`supabase/migrations/20261103000001_phase1_critical_security_remediation.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/supabase/migrations/20261103000001_phase1_critical_security_remediation.sql) | Phase 1 Security: `admin_user_roles`, PII views, RLS revocation on `payments`, private storage | Hardens security, eliminates client payment forgery, establishes admin RBAC. |
| **3** | [`supabase/migrations/20261103000002_phase2_complete_fintech_architecture.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/supabase/migrations/20261103000002_phase2_complete_fintech_architecture.sql) | Phase 2 FinTech: Double-entry ledger, webhook deduplication, commission rules, settlements | Establishes financial integrity down to the paise. Fixes Error 42703 defensively. |
| **4** | [`supabase/migrations/20261103000003_phase3_cross_platform_complete_features.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/supabase/migrations/20261103000003_phase3_cross_platform_complete_features.sql) | Phase 3 Cross-Platform: 7-state booking constraint, verified review invariant, chat sync triggers | Enforces verified tenant reviews and canonical booking lifecycles. |
| **5** | [`proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql) *(Promoted to `supabase/migrations/`)* | Enterprise Extensions: `admin_invitations`, `admin_audit_logs`, commission credit notes, `get_current_user_role()` | Forward-only consolidation of all orphaned features from `supabase_final_hardened_financial_migration.sql`. |

---

### 2.2 The 14 Files to Strictly Skip (Do Not Deploy)

| File Name | File Path | Risk / Conflict Identified if Deployed |
|---|---|---|
| `supabase_setup.sql` | `supabase_setup.sql` | **Redundant:** Byte-for-byte duplicate of Migration 0. Re-executing creates duplicate object warnings. |
| `supabase_setup_updates.sql` | `supabase_setup_updates.sql` | **CRITICAL SECURITY RISK:** Contains older permissive storage upload policies that would overwrite Migration 1 private storage security hardening. |
| `supabase_user_block.sql` | `supabase_user_block.sql` | **Redundant:** `users.blocked` and Realtime registration are already in Migration 0. |
| `supabase_deletion_requests.sql` | `supabase_deletion_requests.sql` | **Redundant:** `deletion_requests` table, RLS policies, and triggers are already in Migration 0. |
| `room_exit_migration.sql` | `room_exit_migration.sql` | **Redundant:** `room_exit_requests` is in Migration 0, and 7-state booking constraint is in Migration 3. |
| `room_verification_and_security_policy_updates.sql` | `room_verification_and_security_policy_updates.sql` | **Redundant:** Geolocation columns are in Migration 0; room verification guard trigger is in Section 5 of Migration 1. |
| `supabase_payment_architecture_migration.sql` | `supabase_payment_architecture_migration.sql` | **DANGEROUS / FAILING:** Outdated prototype lacking `priority` column (causes Error 42703) and lacking double-entry ledger. |
| `supabase_final_hardened_financial_migration.sql` | `supabase_final_hardened_financial_migration.sql` | **Redundant & Conflicting:** Monolithic script that re-declares tables from Migration 2. Its unique missing features are safely captured in proposed Migration 4. |
| `supabase_backend/schema.sql` | `supabase_backend/schema.sql` | **Redundant:** Merged into Migration 0. |
| `supabase_backend/policies.sql` | `supabase_backend/policies.sql` | **SECURITY RISK:** Contains early permissive policies superseded by Migration 1. |
| `supabase_backend/triggers.sql` | `supabase_backend/triggers.sql` | **Redundant:** Merged into Migrations 0 and 3. |
| `proposed_fixes/corrected_room_exit_migration.sql` | `proposed_fixes/` | **Reference Only:** Fixes are already applied to the canonical files. |
| `proposed_fixes/recovered_room_verification_...sql` | `proposed_fixes/` | **Reference Only:** Fixes are already applied to the canonical files. |
| `proposed_fixes/corrected_supabase_final_...sql` | `proposed_fixes/` | **Reference Only:** Replaced by proposed Migration 4. |

---

## 3. STEP-BY-STEP DEPLOYMENT RUNBOOK

### Step 1: Pre-Deployment Four-Part Backup
Before touching remote Supabase, execute all 4 backup commands:

```bash
# 1. Schema DDL Dump
supabase db dump --schema public --schema auth --schema storage -f backups/staging_pre_deploy_schema.sql

# 2. Data Dump
supabase db dump --data-only --schema public -f backups/staging_pre_deploy_data.sql

# 3. Migration History Snapshot
psql "$STAGING_DB_URL" -c "COPY (SELECT * FROM supabase_migrations.schema_migrations ORDER BY version) TO STDOUT WITH CSV HEADER;" > backups/staging_schema_migrations_snapshot.csv

# 4. Storage Metadata Snapshot
psql "$STAGING_DB_URL" -c "COPY (SELECT id, name, bucket_id, owner, created_at FROM storage.objects) TO STDOUT WITH CSV HEADER;" > backups/staging_storage_objects_snapshot.csv
```

---

### Step 2: Promote Proposed Migration 4 into Canonical Folder
Upon user approval, move the prepared forward-only migration into `supabase/migrations/`:

```powershell
Copy-Item "proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql" "supabase/migrations/"
```

---

### Step 3: Execute Migrations via Supabase CLI
Push the 5 canonical migrations in order:

```bash
supabase db push
```

*Note on Pre-Existing Databases:*  
If any earlier migration was partially applied in the past via the Supabase Dashboard, record it in the tracking table without re-executing:
```bash
supabase migration repair --status applied 20261103000000
supabase migration repair --status applied 20261103000001
supabase db push
```

---

### Step 4: Configure Edge Function Secrets
```bash
supabase secrets set RAZORPAY_KEY_ID="<your_test_key_id>"
supabase secrets set RAZORPAY_KEY_SECRET="<your_test_key_secret>"
supabase secrets set RAZORPAY_WEBHOOK_SECRET="<your_test_webhook_secret>"
```

---

### Step 5: Deploy Edge Functions
```bash
supabase functions deploy create-razorpay-order
supabase functions deploy verify-razorpay-payment
supabase functions deploy payment-webhook-receiver --no-verify-jwt
supabase functions deploy process-refund
supabase functions deploy owner-bank-onboarding
supabase functions deploy match-roommates
```

---

## 4. POST-DEPLOYMENT VERIFICATION & INTEGRITY CHECKS

Execute the following SQL verification queries against the deployed database:

```sql
-- 1. Verify all 23 application tables exist
SELECT count(*) FROM information_schema.tables 
WHERE table_schema = 'public' 
  AND table_name IN (
    'users', 'rooms', 'bookings', 'payments', 'payouts', 'chats', 'messages',
    'maintenance', 'notifications', 'colleges', 'complaints', 'room_expenses',
    'room_bills', 'room_reviews', 'roommate_friends', 'deletion_requests',
    'room_exit_requests', 'payment_mandates', 'admin_user_roles', 'rent_invoices',
    'financial_ledger_entries', 'platform_commission_rules', 'owner_settlements'
  );
-- Expected: 23

-- 2. Verify priority column exists on commission rules (Fixes Error 42703)
SELECT column_name, data_type 
FROM information_schema.columns 
WHERE table_schema = 'public' AND table_name = 'platform_commission_rules' AND column_name = 'priority';
-- Expected: priority | integer

-- 3. Verify security barrier views exist
SELECT table_name, is_insertable_into 
FROM information_schema.views 
WHERE table_schema = 'public' 
  AND table_name IN ('user_public_profiles', 'booking_counterpart_contacts');
-- Expected: 2 rows

-- 4. Verify financial RPC privileges are restricted
SELECT routine_name, grantee, privilege_type 
FROM information_schema.routine_privileges 
WHERE specific_schema = 'public' 
  AND routine_name = 'record_verified_rent_payment';
-- Expected: GRANTED strictly to service_role (REVOKED from PUBLIC, anon, authenticated)
```

---

## 5. EMERGENCY ROLLBACK PROCEDURE

If any migration step encounters an unexpected error:
1. Immediately abort the transaction (`ROLLBACK;`).
2. Restore the pre-deployment database state:
   ```bash
   psql "$STAGING_DB_URL" < backups/staging_pre_deploy_schema.sql
   ```
3. Reconcile the migration history:
   ```bash
   supabase migration repair --status reverted <failing_version>
   ```

---

## 6. AUDIT SIGN-OFF

- **Status:** `AUDIT COMPLETE — AWAITING USER APPROVAL`
- **Safety Directive Compliance:** Zero SQL executed remotely, zero remote connections established, zero credentials exposed.
- **Recommended Action:** Await user confirmation before promoting `20261103000004` to `supabase/migrations/` and running `supabase db push`.

