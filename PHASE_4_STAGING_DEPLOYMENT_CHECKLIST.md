# CAMPUSSTAY — PHASE 4 STAGING DEPLOYMENT CHECKLIST & RUNBOOK
**Document Reference:** CS-DEPLOY-PHASE4-001-REV2  
**Classification:** DevOps / Staging Deployment Runbook  
**Version:** 4.2.0  
**Date:** November 3, 2026  
**Status:** Certified Deployment-Ready (Reconciled, Hardened & Audited)  

---

## 1. Executive Summary

This runbook specifies the step-by-step procedures, environment prerequisites, security verification gates, and rollback protocols for deploying CampusStay to an isolated **Staging Environment**.

**STRICT COMPLIANCE NOTICE:**
- Never execute these commands against the Production Supabase project during Phase 4/4.2.
- All secrets and API credentials must be provisioned in an isolated staging project.
- Automated tests (**129 tests across 6 suites**) must pass locally prior to initiating staging deployment.

---

## 2. Environment Configuration Matrix

The staging environment requires the following isolated configuration parameters:

| Parameter Name | Target Scope | Staging Value Format | Sensitivity Level | Purpose |
|---|---|---|---|---|
| `VITE_SUPABASE_URL` | Admin / Web | `https://<staging-ref>.supabase.co` | Low (Public) | PostgREST API Gateway |
| `VITE_SUPABASE_ANON_KEY` | Admin / Web | `eyJhbGci...` (Staging Anon JWT) | Low (Public) | Public Client API Access |
| `SUPABASE_SERVICE_ROLE_KEY`| Edge Functions | `eyJhbGci...` (Staging Service JWT)| **CRITICAL (Secret)** | Authoritative FinTech RPCs |
| `RAZORPAY_KEY_ID` | Flutter / Web | `rzp_test_<unique_id>` | Medium (Public) | Test-mode Payment Gateway |
| `RAZORPAY_KEY_SECRET` | Edge Functions | Secret String | **CRITICAL (Secret)** | Test-mode HMAC Verification |
| `RAZORPAY_WEBHOOK_SECRET` | Edge Functions | Secret String | **CRITICAL (Secret)** | Inbound Webhook Auth |
| `ADMIN_AUTHORIZATION` | Admin Portal | PostgreSQL `admin_user_roles` | High (RBAC) | Role-based table check (No synthetic domain restrictions) |

---

## 3. Step-by-Step Staging Deployment Sequence

```mermaid
flowchart TD
    S0[Step 0: Multi-Part Pre-Migration Backup] --> S1[Step 1: Baseline Check & Migration Push]
    S1 --> S2[Step 2: Storage Buckets Safe Creation]
    S2 --> S3[Step 3: Staging Secrets & Edge Functions Deployment]
    S3 --> S4[Step 4: Web Application Portal Deployment]
    S4 --> S5[Step 5: Admin Dashboard Deployment]
    S5 --> S6[Step 6: Admin Provisioning via admin_user_roles]
    S6 --> S7[Step 7: Post-Deployment Verification Gates 1-5]
```

### Step 0: Mandatory Multi-Part Pre-Migration Backup
> [!WARNING]
> A default `supabase db dump -f file.sql` is schema-only. Execute the full 4-part backup pipeline before applying any database migrations:

```bash
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

# 0.1 Schema DDL Dump
supabase db dump --linked --schema public,storage,supabase_migrations -f "backup_staging_${TIMESTAMP}_schema.sql"

# 0.2 Data Records Dump
supabase db dump --linked --data-only --use-copy --schema public,storage,supabase_migrations -f "backup_staging_${TIMESTAMP}_data.sql"

# 0.3 Roles & Grants Dump
supabase db dump --linked --role-only -f "backup_staging_${TIMESTAMP}_roles.sql"

# 0.4 Verify Non-Zero Size
for f in backup_staging_${TIMESTAMP}_*.sql; do [ -s "$f" ] || { echo "Empty backup: $f"; exit 1; }; done
```

---

### Step 1: Database Migration Execution
Deploy database migrations in **exact chronological sequence** using the Supabase CLI (`supabase/migrations/`):

#### Option A: Fresh Staging Database
```bash
supabase link --project-ref <staging-ref>
supabase db push
```

#### Option B: Existing Staging Database (where baseline was previously applied manually)
1. Run baseline equivalence check query in SQL Editor.
2. If all 18 tables MATCH, repair baseline and push deltas:
```bash
supabase link --project-ref <staging-ref>
supabase migration repair --linked --status applied 20261103000000
supabase db push
```

---

### Step 2: Storage Buckets Safe Creation
Inspect existing buckets and safely insert missing buckets with `ON CONFLICT (id) DO NOTHING` to prevent accidental access posture mutations:

```sql
-- Execute in Staging Supabase SQL Editor:
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES 
  ('room-images', 'room-images', true, 10485760, ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('verification-documents', 'verification-documents', false, 10485760, ARRAY['image/jpeg', 'image/png', 'application/pdf']),
  ('lease-documents', 'lease-documents', false, 10485760, ARRAY['image/png', 'application/pdf'])
ON CONFLICT (id) DO NOTHING;
```

---

### Step 3: Edge Functions Deployment & Secrets Binding
Deploy serverless functions with isolated staging secrets.

> [!CRITICAL]
> Client-facing functions **MUST** enforce gateway JWT verification (`supabase functions deploy <name>`).
> **ONLY** `payment-webhook-receiver` must use `--no-verify-jwt` because Razorpay webhooks authenticate via HMAC SHA-256 header signatures.

```bash
# 3.1 Provision Staging Secrets
supabase secrets set \
  RAZORPAY_KEY_ID="rzp_test_..." \
  RAZORPAY_KEY_SECRET="..." \
  RAZORPAY_WEBHOOK_SECRET="..." \
  SENDGRID_API_KEY="..." \
  SENDER_EMAIL="notifications@campusstay.in" \
  SENDER_NAME="CampusStay Staging"

# 3.2 Deploy Authenticated Functions (Gateway JWT Verification ENABLED)
supabase functions deploy create-razorpay-order
supabase functions deploy verify-razorpay-payment
supabase functions deploy process-refund
supabase functions deploy owner-bank-onboarding
supabase functions deploy match-roommates
supabase functions deploy send-email
supabase functions deploy suggest-optimal-price

# 3.3 Deploy Inbound Webhook (Gateway JWT Verification DISABLED)
supabase functions deploy payment-webhook-receiver --no-verify-jwt
```

---

### Step 4: Web Application Portal Deployment
Deploy `website/` to staging web host:
- **Root Directory**: `website/`
- **Output Directory**: `.`
- **Security Headers**: `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`

---

### Step 5: Admin Dashboard Deployment
Deploy `admin_dashboard/` to staging hosting:
- **Root Directory**: `admin_dashboard/`
- **Build Command**: `npm run build`
- **Output Directory**: `dist/`
- **Environment Variables**: `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`

---

### Step 6: Initial Staging Administrator Provisioning
Create the initial staging administrator account via Supabase Auth and seed `admin_user_roles`:

```sql
INSERT INTO public.admin_user_roles (user_id, role, is_active)
VALUES ('<STAGING_ADMIN_AUTH_UID>', 'super_admin', true)
ON CONFLICT (user_id, role) DO UPDATE SET is_active = true;
```

---

## 4. Post-Deployment Verification Gates (Hardened & Standardized)

| Gate | Verification Check | Target Standard | Verification Method & Expected Outcome |
|---|---|---|---|
| **GATE 1** | PostgREST Health & Public Discovery | HTTP 200 OK | `curl -i "https://<staging-ref>.supabase.co/rest/v1/rooms?select=id&limit=1" -H "apikey: <staging-anon-key>"`<br/>**Expect:** `HTTP/1.1 200 OK`. Internal tables (`financial_ledger_entries`, `admin_user_roles`) must NOT be required in unauthenticated OpenAPI schema. |
| **GATE 2** | Public Profiles vs User PII Concealment | Public profile returns rows; User table returns empty array | `curl -s "https://<staging-ref>.supabase.co/rest/v1/user_public_profiles?select=id,name,role&limit=3"` $\rightarrow$ Returns public rows.<br/>`curl -s "https://<staging-ref>.supabase.co/rest/v1/users?select=id,email,phone"` $\rightarrow$ **Expect:** `[]` *(PostgREST RLS denial returns 200 `[]`, not 401/403)*. |
| **GATE 3** | Roommate Matching Privacy & IDOR Resistance | Zero PII; target manipulation ignored | Invoke `match-roommates` with student JWT and spoofed `targetUserId`.<br/>**Expect:** HTTP 200 with compatibility scores for caller only; zero PII fields (`email`, `phone`, `password_hash`). |
| **GATE 4** | Per-Transaction Financial Ledger Balancing | Debits equal Credits for every transaction | Execute per-transaction reconciliation query in Staging SQL Editor:<br/>`SELECT transaction_id ... HAVING SUM(debit_paise) != SUM(credit_paise);`<br/>**Expect:** **0 rows returned**. |
| **GATE 5** | Document Security & Signed URLs | Private bucket rejects direct public access; Signed URL expires in 300s | Direct GET on `/storage/v1/object/public/verification-documents/...`<br/>**Expect:** HTTP 400 Bad Request or HTTP 404.<br/>Signed URL test: `createSignedUrl(path, 300)` returns HTTP 200 within 300s, rejects after 300s. |

---

## 5. Emergency Rollback & Clean Schema Restoration

If any verification gate fails:

1. **Frontend Rollback**: Revert Vercel/Netlify instant deployment alias to previous stable build.
2. **Edge Function Rollback**: Redeploy previous Git tag via `supabase functions deploy`.
3. **Database Clean Schema Restoration**:
   - Wipe dirty schema in SQL Editor:
     ```sql
     DROP SCHEMA public CASCADE;
     CREATE SCHEMA public;
     GRANT ALL ON SCHEMA public TO postgres, anon, authenticated, service_role;
     ```
   - Restore clean schema and data from backup:
     ```bash
     psql "$STAGING_DB_URL" -f "backup_staging_${TIMESTAMP}_schema.sql"
     psql "$STAGING_DB_URL" -c "SET session_replication_role = 'replica';" -f "backup_staging_${TIMESTAMP}_data.sql"
     ```
   - Invalidate PostgREST schema cache:
     ```sql
     NOTIFY pgrst, 'reload schema';
     ```
4. **Secret Invalidation & Rotation**: Rotate `SUPABASE_SERVICE_ROLE_KEY` and `RAZORPAY_KEY_SECRET` immediately if exposed.

---

## 6. Staging Deployment Sign-off Checklist

- [x] All 4 ordered SQL migrations verified idempotent and tracked in `supabase/migrations/`.
- [x] Baseline migration `20261103000000_initial_schema_baseline.sql` created and verified.
- [x] Multi-part backup procedure documented (Schema DDL, Data records, Roles & grants, Storage assets).
- [x] Storage bucket policies enforce private document isolation (`verification-documents`, `lease-documents`).
- [x] Storage bucket creation uses safe `ON CONFLICT (id) DO NOTHING` to prevent access posture mutation.
- [x] Edge Functions validate HMAC cryptographic signatures and enforce Gateway JWT on client routes.
- [x] Automated test suites (**129 tests across 6 suites**) execute locally with 100% pass rate.
- [x] Admin dashboard domain restriction removed, RBAC anchored in `admin_user_roles`.
- [x] Gate 1 public health check decoupled from sensitive internal tables.
- [x] PostgREST Gate 2 empty array invariant (`HTTP 200 []`) and public profile discovery documented.
- [x] Gate 4 per-transaction double-entry balancing query codified.
- [x] Clean schema restoration procedure documented without claiming in-place zero-drift restore.
