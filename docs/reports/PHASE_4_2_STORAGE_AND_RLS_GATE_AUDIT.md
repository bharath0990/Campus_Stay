# CAMPUSSTAY — PHASE 4.2 STORAGE SECURITY & POSTGREST GATE AUDIT

**Document Reference:** CS-AUDIT-PHASE4.2-003  
**Audit Date:** November 3, 2026  
**Auditor:** Application Security Auditor & PostgreSQL RLS Specialist  
**Status:** AUTHORITATIVE AUDIT & GATE SPECIFICATION  
**Target Environment:** Staging Supabase Storage & PostgREST API  

---

## 1. Executive Summary & Audit Scope

This audit addresses critical security risks identified in earlier deployment runbooks regarding:
1. **The `storage.buckets` `ON CONFLICT` Hazard**: Previous deployment guides recommended running an idempotent bucket insert with `ON CONFLICT (id) DO UPDATE SET public = EXCLUDED.public`. If executed without pre-flight inspection, this statement can silently overwrite an existing bucket's access posture, potentially exposing private verification files or leases to public unauthenticated download.
2. **Signed URL Authorization & Server-Side TTL**: Clarifying whether signed URLs validate caller authorization before generation, and establishing that a client-supplied expiry argument (e.g. 300 seconds in `UserManagement.jsx`) is a client preference, **not** a server-enforced security control.
3. **PostgREST Security Gate Corrections (Gates 1 & 2)**:
   - **Gate 1**: Removing the erroneous expectation that sensitive internal tables (`financial_ledger_entries`, `razorpay_orders`, `admin_user_roles`) should appear in the anonymous OpenAPI discovery schema.
   - **Gate 2**: Rigorously testing permitted public profile fields versus private PII fields, distinguishing HTTP status codes from body content assertions, and testing against the PostgREST RLS empty array `[]` invariant.

---

## 2. Storage Bucket Configuration & The `ON CONFLICT` Hazard

In Phase 4.1, the following SQL snippet was provided for staging bucket setup:
```sql
-- DANGEROUS SNIPPET IN PREVIOUS RUNBOOK:
INSERT INTO storage.buckets (id, name, public)
VALUES 
  ('room-images', 'room-images', true),
  ('verification-documents', 'verification-documents', false),
  ('lease-documents', 'lease-documents', false)
ON CONFLICT (id) DO UPDATE SET public = EXCLUDED.public;
```

### Technical Threat Analysis:
- In Supabase Storage, the `storage.buckets.public` boolean column controls whether files inside the bucket can be directly downloaded without authentication via `/storage/v1/object/public/<bucket>/<path>`.
- If an existing staging database has custom configuration flags (e.g. file size limits, specific allowed MIME types, custom encryption keys), running `DO UPDATE SET public = EXCLUDED.public` can unintentionally mutate bucket metadata.
- Even worse, if an operator misplaces a bucket name or copies an inverted snippet, an existing private bucket holding sensitive Aadhaar KYC documents could be converted to `public = true` in a single unmonitored transaction!

### Authoritative Hardened Bucket Provisioning Procedure:
Before applying any bucket configuration changes, staging engineers **must perform an explicit pre-flight inspection**:

```sql
-- 1. Inspect existing bucket configuration in Staging SQL Editor:
SELECT id, name, public, file_size_limit, allowed_mime_types 
FROM storage.buckets 
ORDER BY id;

-- 2. Verify expected configuration:
-- 'room-images'            -> public: true
-- 'verification-documents' -> public: false
-- 'lease-documents'        -> public: false

-- 3. Idempotently insert ONLY if missing (DO NOTHING on conflict):
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES 
  ('room-images', 'room-images', true, 10485760, ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('verification-documents', 'verification-documents', false, 10485760, ARRAY['image/jpeg', 'image/png', 'application/pdf']),
  ('lease-documents', 'lease-documents', false, 10485760, ARRAY['image/png', 'application/pdf'])
ON CONFLICT (id) DO NOTHING;
```
By utilizing `DO NOTHING`, existing bucket access postures and custom configurations are strictly preserved against accidental corruption.

---

## 3. Storage Bucket Policy & Access Control Matrix

The three CampusStay storage buckets are isolated according to the following security policy matrix:

```mermaid
flowchart TD
    subgraph Public Bucket
        B1["room-images<br/>(public = true)"]
        B1 --> P1["listings/{room_id}/*<br/>Public Read | Owner Upload"]
        B1 --> P2["avatars/{user_id}/*<br/>Public Read | User Upload"]
        B1 --> P3["chat/{chat_id}/*<br/>Participant Read | Participant Upload"]
    end

    subgraph Private Buckets
        B2["verification-documents<br/>(public = false)"]
        B2 --> P4["kyc/{user_id}/*<br/>Direct Public GET: 400/404 BLOCKED<br/>Access: Signed URL (Max 300s) OR Compliance Admin"]
        
        B3["lease-documents<br/>(public = false)"]
        B3 --> P5["agreements/{lease_id}/*<br/>Direct Public GET: 400/404 BLOCKED<br/>Access: Signed URL (Max 300s) to Lease Signers"]
    end
```

### Policy Audit Verification:
1. **`room-images` Public Read vs Isolated Upload**:
   - `SELECT`: Allowed publicly without authentication (`bucket_id = 'room-images'`).
   - `INSERT`: Enforces folder path isolation (`(storage.foldername(name))[1] IN ('rooms', 'chat', 'avatars')`). A student uploading an avatar can only upload to `avatars/<uid>/`. An owner can only upload to `rooms/<uid>/`. Cross-tenant overwrites are blocked by RLS `UPDATE` policies checking `auth.uid() = owner` or folder prefix.
2. **`verification-documents` Strict Privacy**:
   - `SELECT`: Blocked for anonymous users. Only authenticated callers whose `auth.uid()` matches `(storage.foldername(name))[1]` or users possessing `compliance_admin`/`super_admin` in `admin_user_roles` can select rows.
   - Direct GET requests to `/storage/v1/object/public/verification-documents/...` fail with `HTTP 400 Bad Request` or `HTTP 404 Not Found`.
3. **`lease-documents` Strict Privacy**:
   - `SELECT`: Restricted strictly to parties named in the corresponding lease agreement (student tenant or room landlord) or administrators. Direct public access fails closed.

---

## 4. Signed URL Generation & Server-Side TTL Enforcement

In [`admin_dashboard/src/views/UserManagement.jsx`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/admin_dashboard/src/views/UserManagement.jsx), signed URLs are requested via:
```javascript
const { data, error } = await supabase.storage
  .from('verification-documents')
  .createSignedUrl(docPath, 300);
```

### Architectural Findings:
1. **Authorization Verification**:
   When the client calls `createSignedUrl()`, the Supabase Storage API (`POST /storage/v1/object/sign/<bucket>/<path>`) verifies the caller's JWT against the `storage.objects` table using Row Level Security (RLS).
   - If an unauthorized student or anonymous user requests a signed URL for another user's KYC document (`kyc/victim-uid/aadhaar.pdf`), Supabase Storage evaluates the `storage.objects` SELECT policy, finds no matching permission, and rejects the request with `HTTP 403 Forbidden` (or `404 Object Not Found`).
   - Only authorized compliance administrators or the document owner pass RLS and receive a signed URL.
2. **Server-Side TTL Enforcement Requirement**:
   In client JavaScript, the second argument (`300`) represents the caller's *requested* time-to-live in seconds.
   > [!CRITICAL]
   > A client-supplied expiry argument cannot be considered a security boundary. A malicious or compromised client could call `createSignedUrl(docPath, 31536000)` (1 year).
   
   To enforce a strict 300-second maximum TTL across all staging and production environments:
   - **Infrastructure Configuration**: The Supabase Storage service environment variable `STORAGE_SIGNED_URL_EXPIRATION_LIMIT` must be configured to `300` in the Supabase deployment settings.
   - **Serverless Wrapper (Defense-in-Depth)**: When signed URLs are generated via Edge Functions, the function must enforce:
     $$\text{effective\_expiry} = \min(\text{requested\_expiry}, 300)$$

---

## 5. Corrected PostgREST Security Gates

### Correction of Gate 1: Public Health Check vs Authenticated Schema Verification
In Phase 4.1 Gate 1, the runbook erroneously expected unauthenticated OpenAPI discovery to describe `financial_ledger_entries`, `razorpay_orders`, and `admin_user_roles`.

**Why this was wrong:** In PostgREST, OpenAPI output reflects the permissions of the calling role. If an anonymous user could discover internal financial ledgers or admin roles in OpenAPI schema documentation, it would indicate an information disclosure flaw or excessive schema grants.

#### Corrected Gate 1 Standards:
- **Public Gateway Health Check**:
  ```bash
  curl -i -s "https://<staging-ref>.supabase.co/rest/v1/rooms?select=id&limit=1" \
       -H "apikey: <staging-anon-key>"
  ```
  - **Target Standard**: `HTTP/1.1 200 OK`
  - Verifies that PostgREST is online, connected to PostgreSQL, and serving public listings.
- **Authenticated Schema & Internal Table Check**:
  ```bash
  curl -i -s "https://<staging-ref>.supabase.co/rest/v1/financial_ledger_entries?select=entry_number&limit=1" \
       -H "apikey: <staging-anon-key>" \
       -H "Authorization: Bearer <staging-service-role-key>"
  ```
  - **Target Standard**: `HTTP/1.1 200 OK` with valid JSON array.
  - Confirms that financial tables exist in the schema cache and are queryable by authorized services.

---

### Correction of Gate 2: Public Profile Discovery vs PII Concealment
Gate 2 must verify both that public profile fields are discoverable by the public, AND that private PII fields are concealed.

#### Test 2A: Permitted Public Profile Discovery
```bash
curl -s "https://<staging-ref>.supabase.co/rest/v1/user_public_profiles?select=id,name,role,profile_pic&limit=5" \
     -H "apikey: <staging-anon-key>"
```
- **Target Standard**: `HTTP/1.1 200 OK`
- **Content Assertion**: Response must be a non-empty JSON array `[...]` where each item contains `id`, `name`, `role`, and `profile_pic`. Response must **NOT** contain `email`, `phone`, or `password_hash`.

#### Test 2B: Private PII Concealment (Empty Array Invariant)
```bash
curl -s "https://<staging-ref>.supabase.co/rest/v1/users?select=id,email,phone" \
     -H "apikey: <staging-anon-key>"
```
- **Target Standard**: `HTTP/1.1 200 OK`
- **Content Assertion**: Response body must literally equal `[]`.
- **Scripted Check**:
  ```bash
  RESPONSE=$(curl -s "https://<staging-ref>.supabase.co/rest/v1/users?select=id,email,phone" -H "apikey: <staging-anon-key>")
  if [ "$RESPONSE" != "[]" ]; then
    echo "GATE 2B FAILED: Leak detected! Response: $RESPONSE"
    exit 1
  else
    echo "GATE 2B PASSED: PostgREST RLS effectively concealed user table PII."
  fi
  ```

#### Test 2C: Administrative Roles Table Denial
```bash
curl -s "https://<staging-ref>.supabase.co/rest/v1/admin_user_roles?select=user_id,role" \
     -H "apikey: <staging-anon-key>"
```
- **Target Standard**: `HTTP/1.1 200 OK` with body `[]`.
- Confirms that unauthenticated visitors cannot inspect administrative role assignments.

