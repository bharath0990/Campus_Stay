# CAMPUSSTAY — PHASE 4.2 DATABASE BACKUP & RECOVERY AUDIT

**Document Reference:** CS-AUDIT-PHASE4.2-001  
**Audit Date:** November 3, 2026  
**Auditor:** Senior Supabase DevOps Engineer & Database Recovery Specialist  
**Status:** AUTHORITATIVE AUDIT & STAGING RECOVERY SPECIFICATION  
**Target Environment:** Staging Supabase PostgreSQL Instance (CLI v2.105.0)  

---

## 1. Executive Summary & Purpose

Earlier Phase 4 runbooks documented a single-line database backup command:
```bash
supabase db dump --project-ref <staging-ref> -f pre_migration_backup.sql
```
and claimed that if a migration failed, running `psql -f pre_migration_backup.sql` would guarantee a "zero-drift restoration."

This independent audit conducted with the installed Supabase CLI (version `2.105.0`) identifies **two major architectural risks** with that approach:
1. **The Default Dump is Schema-Only**: Supabase CLI's `supabase db dump` command defaults to dumping PostgreSQL DDL (table schemas, types, functions, views, triggers). It **does not export table data records** unless the `--data-only` flag is provided, nor does it export cluster roles unless `--role-only` is provided. Claiming that a default dump represents a "complete database backup" is false and creates catastrophic data loss exposure.
2. **Database Rows vs Storage Binaries**: A database backup exports the metadata catalog (`storage.buckets`, `storage.objects`), but **never exports the actual binary files** (e.g. room photos, Aadhaar cards, KYC verification PDFs, lease contracts) stored in the object storage backing store (S3/GCS/MinIO).
3. **In-Place `psql` Restore Limitations**: Executing `psql -f dump.sql` into an existing database that has already undergone partial migration changes does **not** drop newly created tables, can trigger foreign key collisions, and causes database triggers to execute during insertion.

This document establishes an authoritative, multi-part backup and recovery protocol for CampusStay staging.

---

## 2. Supabase CLI v2.105.0 `db dump` Capability Analysis

An inspection of `supabase db dump --help` on Supabase CLI v2.105.0 reveals the supported flags:

```text
FLAGS
  --data-only              Dumps only data records.
  --role-only              Dumps only cluster roles.
  --schema, -s string      Comma separated list of schema to include.
  --exclude, -x string     List of schema.tables to exclude from data-only dump.
  --use-copy               Use copy statements in place of inserts.
  --dry-run                Prints the pg_dump script that would be executed.
  --file, -f string        File path to save the dumped contents.
  --db-url string          Dumps from connection string.
  --linked                 Dumps from the linked project.
  --local                  Dumps from local database.
```

### Critical Findings:
| Backup Type | CLI Command | Output Contents | Does It Include Table Data? | Does It Include Storage Files? |
|---|---|---|---|---|
| **Default Dump** | `supabase db dump -f schema.sql` | DDL schemas (tables, views, types, triggers) | ❌ **NO** (Zero rows) | ❌ **NO** |
| **Data Dump** | `supabase db dump --data-only -f data.sql` | `INSERT` / `COPY` statements for table rows | ✅ **YES** | ❌ **NO** |
| **Role Dump** | `supabase db dump --role-only -f roles.sql` | Cluster users, roles, and global grants | ❌ **NO** | ❌ **NO** |
| **Storage Binaries** | None (CLI does not dump S3) | S3 / MinIO / GCS binary blobs | ❌ **NO** | ✅ **YES** (via S3 CLI / Storage API) |

> [!CAUTION]
> A backup plan that only runs `supabase db dump -f file.sql` will capture zero user records, zero bookings, zero payments, and zero ledgers. A valid staging backup must explicitly capture both schema, data, roles, and migration history across all relevant schemas (`public`, `storage`, `supabase_migrations`).

---

## 3. Storage Database Records vs Physical Storage Files

To prevent false confidence during rollback drills, DevOps and QA engineers must distinguish between:
1. **Storage Metadata (`storage` PostgreSQL schema)**:
   - `storage.buckets`: Table containing bucket names, IDs, public flags, file size limits, and allowed MIME types.
   - `storage.objects`: Table containing object paths, bucket IDs, file sizes, MIME types, owner UUIDs, and creation timestamps.
   - *These rows are stored inside PostgreSQL and are captured by `--schema storage` database dumps.*
2. **Physical Storage Binaries (Backing Object Store)**:
   - The actual JPEG, PNG, and PDF byte streams stored in Supabase's S3-compatible object storage infrastructure.
   - *These binary files are completely decoupled from PostgreSQL. If a migration or operator deletes storage files or updates metadata without syncing binaries, the storage system enters an unrecoverable split-brain state.*

---

## 4. Multi-Part Reliable Staging Backup Procedure

Before executing any schema migration against the staging Supabase project, execute the following 4-part backup pipeline:

```mermaid
flowchart TD
    B0[Initiate Staging Backup] --> B1[Part 1: Schema DDL Dump<br/>public, storage, supabase_migrations]
    B0 --> B2[Part 2: Table Data Dump<br/>--data-only --use-copy]
    B0 --> B3[Part 3: Cluster Roles & Grants Dump<br/>--role-only]
    B0 --> B4[Part 4: Storage Bucket Binary Snapshot<br/>Supabase Storage API / S3 Sync]
    B1 --> B5[Verify Artifacts: Non-Zero Size & Checksums]
    B2 --> B5
    B3 --> B5
    B4 --> B5
    B5 --> B6[Backup Verified & Cleared for Migration]
```

### Step 4.1: Part 1 — Schema DDL Dump
Dumps all table structures, custom enum types, security barrier views, stored procedures, triggers, and the migration history table:

```bash
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

supabase db dump \
  --linked \
  --schema public,storage,supabase_migrations \
  -f "backup_staging_${TIMESTAMP}_schema.sql"
```

### Step 4.2: Part 2 — Table Data Records Dump
Dumps all application records (users, rooms, bookings, payments, ledgers, storage object metadata, and migration history rows) using efficient `COPY` semantics:

```bash
supabase db dump \
  --linked \
  --data-only \
  --use-copy \
  --schema public,storage,supabase_migrations \
  -f "backup_staging_${TIMESTAMP}_data.sql"
```

### Step 4.3: Part 3 — Cluster Roles & Permissions Dump
Dumps database roles, ownership, and schema permission grants:

```bash
supabase db dump \
  --linked \
  --role-only \
  -f "backup_staging_${TIMESTAMP}_roles.sql"
```

### Step 4.4: Part 4 — Storage Binaries Backup
Backs up physical image and document files using the Supabase Storage REST API or S3 CLI:

```bash
# Export all bucket files to local directory using authenticated backup script:
node scripts/backup_storage_assets.js \
  --url "$STAGING_SUPABASE_URL" \
  --service-key "$STAGING_SERVICE_ROLE_KEY" \
  --out "./backup_storage_${TIMESTAMP}/"
```

---

## 5. Backup Validation & Integrity Verification

A backup file must not be considered valid simply because a command exited with code 0. Execute validation before any migration is attempted:

```bash
# 1. Verify all 3 SQL dump files exist and have non-zero size (> 1KB)
for file in backup_staging_${TIMESTAMP}_*.sql; do
  size=$(wc -c < "$file")
  if [ "$size" -lt 1024 ]; then
    echo "CRITICAL: Backup file $file is suspiciously small ($size bytes)! Aborting."
    exit 1
  else
    echo "VALID: $file ($size bytes)"
  fi
done

# 2. Verify schema dump contains key table definitions
grep -q "CREATE TABLE public.financial_ledger_entries" "backup_staging_${TIMESTAMP}_schema.sql" || echo "NOTE: Fresh DB or pre-Phase 2 schema"
grep -q "CREATE TABLE public.users" "backup_staging_${TIMESTAMP}_schema.sql" || { echo "ERROR: users table missing from schema dump!"; exit 1; }

# 3. Generate SHA-256 Checksums
sha256sum backup_staging_${TIMESTAMP}_*.sql > "backup_staging_${TIMESTAMP}_checksums.txt"
```

---

## 6. The Myth of Zero-Drift SQL Restoration into Existing Databases

Previous runbooks suggested that in case of error, running:
```bash
psql -f pre_migration_backup.sql
```
guarantees "zero-drift restoration." **This claim is architecturally invalid.**

### Why In-Place `psql` Restore Fails on a Dirty Database:
1. **Schema Residue**: If a failed migration created new tables (e.g. `admin_user_roles`, `financial_accounts`) or added columns, running `psql -f backup.sql` does **not** drop those new tables or columns unless the backup explicitly contains `DROP TABLE` statements for every object created in the future.
2. **Foreign Key & Primary Key Collisions**: Inserting dumped data into an existing database without dropping existing records causes immediate duplicate key violations (`duplicate key value violates unique constraint`).
3. **Trigger Execution Side Effects**: During an ordinary data restore, active database triggers (e.g. `on_booking_status_change`, `sync_chat_last_message`) will fire for every inserted row, generating duplicate notifications or executing unwanted side effects.
4. **Storage Split-Brain**: If the database is rolled back to a state before a document was uploaded, but the physical file remains in S3, storage contains unreferenced orphan files. Conversely, if metadata references a file deleted during testing, users receive HTTP 404 errors on signed URLs.

---

## 7. Authoritative Staging Recovery Protocol

To achieve a genuine, zero-drift recovery if a staging migration fails:

### Method A: Supabase Branch / Clean Instance Recreation (Recommended)
1. Delete the corrupted staging preview branch or project.
2. Provision a clean staging instance or reset via `supabase db reset --linked`.
3. Apply:
   ```bash
   psql "$STAGING_DB_URL" -f "backup_staging_${TIMESTAMP}_schema.sql"
   psql "$STAGING_DB_URL" -f "backup_staging_${TIMESTAMP}_roles.sql"
   psql "$STAGING_DB_URL" -c "SET session_replication_role = 'replica';" -f "backup_staging_${TIMESTAMP}_data.sql"
   ```
   *(Setting `session_replication_role = 'replica'` disables triggers during restore, preventing cascade side effects).*

### Method B: Clean Schema Wipe Prior to In-Place Restoration
If a fresh project cannot be provisioned:
```sql
-- 1. Wipe current dirty schema in Staging SQL Editor:
DROP SCHEMA public CASCADE;
CREATE SCHEMA public;
GRANT ALL ON SCHEMA public TO postgres, anon, authenticated, service_role;

-- 2. Restore clean schema and data from backup artifacts:
-- (Execute via terminal connection to db.<staging-ref>.supabase.co:5432)
psql "$STAGING_DB_URL" -f "backup_staging_${TIMESTAMP}_schema.sql"
psql "$STAGING_DB_URL" -c "SET session_replication_role = 'replica';" -f "backup_staging_${TIMESTAMP}_data.sql"

-- 3. Invalidate PostgREST cache:
NOTIFY pgrst, 'reload schema';
```

