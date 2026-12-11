# CAMPUSSTAY — PHASE 4.1 FINAL STAGING SAFETY CHECKLIST & DEPLOYMENT RUNBOOK

**Document Reference:** CS-DEPLOY-PHASE4.1-HARDENED  
**Document Version:** 2.0.0 (Hardened with Phase 4.2 Security & Recovery Specifications)  
**Audit Date:** November 3, 2026  
**Auditor:** Senior Supabase DevOps Engineer, PostgreSQL Migration Specialist & Application Security Auditor  
**Status:** FULLY RECONCILED & CONDITIONALLY APPROVED FOR CONTROLLED STAGING  
**Target Environment:** Staging Infrastructure (Supabase, Vercel/Netlify, Razorpay Test Mode)  

---

## 1. Pre-Deployment Readiness Summary

| Component | Status | Details / Evidence |
|---|---|---|
| **Automated Test Suites** | **129 / 129 PASS (100%)** | 109 primary suite tests + 20 Phase 4.2 safety tests pass cleanly across all domains |
| **Database Migrations** | **4 Timestamped Migrations** | `20261103000000` to `20261103000003` ordered in `supabase/migrations/` |
| **Edge Function Auth** | **Gateway JWT Verified** | 7 functions enforce Gateway JWT; only `payment-webhook-receiver` uses `--no-verify-jwt` |
| **Admin Invitation** | **Domain Restriction Removed** | `LoginView.jsx` accepts any valid email; authorization tied strictly to `admin_user_roles` |
| **PostgREST RLS Posture** | **HTTP 200 `[]` Invariant Documented** | Gate 2 tests both public discovery and asserts empty array `[]` on private PII |
| **Storage Architecture** | **3 Buckets Configured** | `room-images` (public), `verification-documents` (private), `lease-documents` (private) |
| **Disaster Recovery** | **4-Part Backup Mandated** | Schema DDL, Data records, Roles & grants, and Storage assets backed up prior to migration |

---

## 2. End-to-End Staging Deployment Runbook

```mermaid
flowchart TD
    P0[Phase 0: Environment & CLI Pre-Flight] --> P1[Phase 1: Multi-Part Pre-Migration Backup]
    P1 --> P2[Phase 2: Baseline Equivalence & Migration Execution]
    P2 --> P3[Phase 3: Storage Bucket Inspection & Safe Binding]
    P3 --> P4[Phase 4: Staging Secrets & Edge Functions Deployment]
    P4 --> P5[Phase 5: Web Application Portal Deployment]
    P5 --> P6[Phase 6: React Admin Dashboard Deployment]
    P6 --> P7[Phase 7: Staging Administrator Provisioning]
    P7 --> P8[Phase 8: Hardened Verification Gates 1 to 5]
```

---

### Phase 0: Environment & CLI Pre-Flight Checks
Execute the following commands locally to verify tooling before touching staging infrastructure:

```bash
# 1. Verify Supabase CLI is installed and authenticated (v2.105.0+)
supabase --version
supabase projects list

# 2. Verify all local integration & safety tests pass (Must be 129/129)
node test_phase1_verification.js
node website/test/security_path_traversal.test.js
node test_phase2_fintech_verification.js
node test_phase3_full_application_verification.js
node test_phase4_system_integration.js
node test_phase4_2_safety_verification.js

# 3. Verify Admin Dashboard builds cleanly
npm --prefix admin_dashboard run build
```

---

### Phase 1: Multi-Part Pre-Migration Backup Pipeline
> [!CRITICAL]
> **Mandatory Rule**: A default `supabase db dump -f file.sql` is schema-only. To ensure full disaster recovery capability, execute the complete 4-part backup pipeline before applying any database migrations:

```bash
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

# Part 1: Schema DDL Dump (public, storage, supabase_migrations)
supabase db dump --linked --schema public,storage,supabase_migrations -f "backup_staging_${TIMESTAMP}_schema.sql"

# Part 2: Table Data Dump (public, storage, supabase_migrations)
supabase db dump --linked --data-only --use-copy --schema public,storage,supabase_migrations -f "backup_staging_${TIMESTAMP}_data.sql"

# Part 3: Roles & Grants Dump
supabase db dump --linked --role-only -f "backup_staging_${TIMESTAMP}_roles.sql"

# Part 4: Verify Non-Zero File Size & Generate Checksums
for f in backup_staging_${TIMESTAMP}_*.sql; do
  [ -s "$f" ] || { echo "CRITICAL: Backup file $f is empty!"; exit 1; }
done
sha256sum backup_staging_${TIMESTAMP}_*.sql > "backup_staging_${TIMESTAMP}_checksums.txt"
```

---

### Phase 2: Database Migrations Execution

#### Step 2.1: Schema Equivalence Check (For Existing Staging Databases)
If the database was previously initialized manually, run this check in SQL Editor before running `migration repair`:

```sql
WITH required_tables AS (
  SELECT unnest(ARRAY[
    'users', 'rooms', 'bookings', 'payments', 'payouts', 
    'chats', 'messages', 'maintenance', 'notifications', 
    'colleges', 'complaints', 'room_expenses', 'room_bills', 
    'room_reviews', 'roommate_friends', 'deletion_requests', 
    'room_exit_requests', 'payment_mandates'
  ]) AS table_name
),
existing_tables AS (
  SELECT table_name FROM information_schema.tables WHERE table_schema = 'public'
)
SELECT r.table_name, CASE WHEN e.table_name IS NOT NULL THEN 'MATCH' ELSE 'MISSING' END AS status
FROM required_tables r LEFT JOIN existing_tables e ON r.table_name = e.table_name;
```

#### Step 2.2: Apply Migrations
- **If Fresh Database**:
  ```bash
  supabase link --project-ref <STAGING_PROJECT_REF>
  supabase db push
  ```
- **If Existing Database (All 18 tables MATCH)**:
  ```bash
  supabase link --project-ref <STAGING_PROJECT_REF>
  supabase migration repair --linked --status applied 20261103000000
  supabase db push
  ```

---

### Phase 3: Storage Bucket Inspection & Safe Binding

Inspect existing buckets and safely insert missing buckets with `ON CONFLICT (id) DO NOTHING` to prevent accidental posture alteration:

```sql
-- 1. Inspect existing bucket privacy:
SELECT id, name, public, file_size_limit FROM storage.buckets;

-- 2. Safely insert only if missing:
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES 
  ('room-images', 'room-images', true, 10485760, ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('verification-documents', 'verification-documents', false, 10485760, ARRAY['image/jpeg', 'image/png', 'application/pdf']),
  ('lease-documents', 'lease-documents', false, 10485760, ARRAY['image/png', 'application/pdf'])
ON CONFLICT (id) DO NOTHING;
```

---

### Phase 4: Staging Secrets & Edge Functions Deployment

#### Step 4.1: Bind Staging Secrets
```bash
supabase secrets set \
  RAZORPAY_KEY_ID="rzp_test_..." \
  RAZORPAY_KEY_SECRET="..." \
  RAZORPAY_WEBHOOK_SECRET="..." \
  SENDGRID_API_KEY="..." \
  SENDER_EMAIL="notifications@campusstay.in" \
  SENDER_NAME="CampusStay Staging"
```

#### Step 4.2: Deploy Serverless Edge Functions
Deploy the 7 authenticated client-facing functions with Gateway JWT verification enabled, and the 1 public webhook with gateway JWT verification disabled:

```bash
# Authenticated Functions (Gateway JWT Verification ENABLED)
supabase functions deploy create-razorpay-order
supabase functions deploy verify-razorpay-payment
supabase functions deploy process-refund
supabase functions deploy owner-bank-onboarding
supabase functions deploy match-roommates
supabase functions deploy send-email
supabase functions deploy suggest-optimal-price

# External Inbound Webhook (Gateway JWT Verification DISABLED)
supabase functions deploy payment-webhook-receiver --no-verify-jwt
```

---

### Phase 5: Web Application Portal Deployment
Deploy `website/` to staging static host:
- **Root Directory**: `website/`
- **Output Directory**: `.`
- **Security Headers**: `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`

---

### Phase 6: React Admin Dashboard Deployment
Deploy `admin_dashboard/` to staging host:
- **Root Directory**: `admin_dashboard/`
- **Build Command**: `npm run build`
- **Output Directory**: `dist/`
- **Environment Variables**: `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`

---

### Phase 7: Initial Staging Administrator Provisioning
Invite the staging administrator via Supabase Auth, then grant the `super_admin` role in `admin_user_roles`:

```sql
INSERT INTO public.admin_user_roles (user_id, role, is_active)
VALUES ('<STAGING_ADMIN_AUTH_UID>', 'super_admin', true)
ON CONFLICT (user_id, role) DO UPDATE SET is_active = true;
```

---

## 3. Post-Deployment Verification Gates (Corrected & Standardized)

```mermaid
flowchart LR
    G1["GATE 1<br/>Public Health & Cache<br/>(HTTP 200 OK)"] --> G2["GATE 2<br/>Public Discovery vs PII<br/>(200 OK & [])"]
    G2 --> G3["GATE 3<br/>Roommate Privacy<br/>(Zero PII & IDOR Immunity)"]
    G3 --> G4["GATE 4<br/>Per-Tx Ledger Balance<br/>(0 Discrepant Rows)"]
    G4 --> G5["GATE 5<br/>Document Security<br/>(400/404 Direct & 300s TTL)"]
```

---

### GATE 1: Public Gateway Health & Schema Cache Verification
**Objective:** Confirm PostgREST is online and responding without requiring sensitive internal tables in the unauthenticated OpenAPI spec.

- **Curl Test Command:**
  ```bash
  curl -i -s "https://<staging-ref>.supabase.co/rest/v1/rooms?select=id&limit=1" \
       -H "apikey: <staging-anon-key>"
  ```
- **Expected Status Code:** `HTTP/1.1 200 OK`
- **Authenticated Schema Check:** Query internal tables using the service-role key to confirm schema cache:
  ```bash
  curl -i -s "https://<staging-ref>.supabase.co/rest/v1/financial_ledger_entries?select=entry_number&limit=1" \
       -H "apikey: <staging-anon-key>" \
       -H "Authorization: Bearer <staging-service-role-key>"
  ```
  - **Expected Status Code:** `HTTP/1.1 200 OK`

---

### GATE 2: Public Profile Discovery vs User PII Concealment
**Objective:** Confirm that public profile fields are discoverable while private user PII is strictly concealed with empty arrays.

- **Test 2A: Public Profile Discovery**:
  ```bash
  curl -s "https://<staging-ref>.supabase.co/rest/v1/user_public_profiles?select=id,name,role&limit=3" \
       -H "apikey: <staging-anon-key>"
  ```
  - **Expected Status Code:** `HTTP/1.1 200 OK`
  - **Assertion:** Returns non-empty JSON array with `id`, `name`, `role`. Contains no `email` or `phone`.

- **Test 2B: Private PII Concealment (Empty Array Invariant)**:
  ```bash
  curl -s "https://<staging-ref>.supabase.co/rest/v1/users?select=id,email,phone" \
       -H "apikey: <staging-anon-key>"
  ```
  - **Expected Status Code:** `HTTP/1.1 200 OK`
  - **Assertion:** Response body literally equals `[]`.

---

### GATE 3: Roommate Matching Privacy & IDOR Resistance
**Objective:** Confirm `match-roommates` pins identity to JWT `user.id`, ignores spoofed target parameters, and omits PII.

- **Curl Test Command:**
  ```bash
  curl -s -X POST "https://<staging-ref>.supabase.co/functions/v1/match-roommates" \
       -H "Authorization: Bearer <staging-student-jwt>" \
       -H "apikey: <staging-anon-key>" \
       -H "Content-Type: application/json" \
       -d '{"targetUserId": "00000000-0000-0000-0000-000000000000"}'
  ```
- **Expected Status Code:** `HTTP/1.1 200 OK`
- **Assertion:** Matches calculated for authenticated caller. Body contains zero occurrences of `"email"` or `"phone"`.

---

### GATE 4: Financial Reconciliation & Per-Transaction Balancing
**Objective:** Confirm paise conversion, HMAC verification, and balanced debits/credits per transaction.

- **Transaction-Level Reconciliation Query (Execute in Staging SQL Editor):**
  ```sql
  WITH journal_lines AS (
    SELECT transaction_id, debit_account AS account_name, amount_paise AS debit_paise, 0::bigint AS credit_paise
    FROM public.financial_ledger_entries
    UNION ALL
    SELECT transaction_id, credit_account AS account_name, 0::bigint AS debit_paise, amount_paise AS credit_paise
    FROM public.financial_ledger_entries
  )
  SELECT transaction_id,
         SUM(debit_paise) AS total_debits_paise,
         SUM(credit_paise) AS total_credits_paise,
         (SUM(debit_paise) - SUM(credit_paise)) AS imbalance_paise
  FROM journal_lines
  GROUP BY transaction_id
  HAVING SUM(debit_paise) != SUM(credit_paise);
  ```
- **Target Standard:** **`0 rows returned`**.

---

### GATE 5: Document Storage Security & 300s Signed URL Expiry
**Objective:** Confirm private buckets reject public downloads and verified signed URLs expire within 300 seconds.

- **Step 5.1: Direct Public Download Denial**:
  ```bash
  curl -i -s "https://<staging-ref>.supabase.co/storage/v1/object/public/verification-documents/kyc/sample.pdf"
  ```
  - **Expected Status Code:** `HTTP/1.1 400 Bad Request` or `HTTP/1.1 404 Not Found`.

- **Step 5.2: Signed URL Generation & Server-Side TTL**:
  - Request signed URL with 300s expiry using an authenticated compliance admin token.
  - Test download within 300s: Returns `HTTP 200 OK`.
  - Verify expiration after 305s: Returns `HTTP 400 Bad Request` (`Signature has expired`).

---

## 4. Emergency Recovery Protocol (Clean Schema Restoration)

If any verification gate fails or an unexpected critical defect is discovered:

1. **Frontend Instant Rollback**: Revert Vercel/Netlify staging domain alias to previous stable build.
2. **Edge Functions Rollback**: Redeploy previous Git tag via `supabase functions deploy`.
3. **Database Clean Schema Restoration**:
   ```sql
   -- 1. Wipe dirty schema in Staging SQL Editor:
   DROP SCHEMA public CASCADE;
   CREATE SCHEMA public;
   GRANT ALL ON SCHEMA public TO postgres, anon, authenticated, service_role;
   ```
   ```bash
   # 2. Restore clean schema and data from backup:
   psql "$STAGING_DB_URL" -f "backup_staging_${TIMESTAMP}_schema.sql"
   psql "$STAGING_DB_URL" -c "SET session_replication_role = 'replica';" -f "backup_staging_${TIMESTAMP}_data.sql"
   ```
   ```sql
   -- 3. Reload PostgREST schema cache:
   NOTIFY pgrst, 'reload schema';
   ```
4. **Secret Rotation**: Rotate `SUPABASE_SERVICE_ROLE_KEY` and `RAZORPAY_KEY_SECRET` immediately if exposed.
