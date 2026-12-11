# CAMPUSSTAY — PHASE 1 INDEPENDENT IMPLEMENTATION VERIFICATION REPORT

**Auditor:** Independent Senior Security Auditor, PostgreSQL Architect, Supabase Engineer, and QA Auditor  
**Date:** November 3, 2026  
**Scope:** Independent Verification of Phase 1 Critical Security and Database Integrity Remediation  
**Authority Rule:** Verification Only — Zero Code Modification, Zero Database Execution, Zero Cloud Deployment.

---

## 1. EXECUTIVE SUMMARY & VERDICT

An independent, rigorous code and database architecture audit of the Phase 1 remediation artifacts was conducted across all modified files, migration definitions, frontends (Web & Flutter), and CI/CD workflows.

While the primary attack surface of **DEF-SEC-01 (Static Server Path Traversal)** and **DEF-TST-01 (Test Report Fabrication)** has been completely resolved, the implementation of **DEF-FIN-01 (Payment Integrity)**, **DEF-SEC-02 (PII Protection)**, and **DEF-SEC-03 (Storage Security)** introduced critical functional regressions, dependency mismatches, and logic gaps that would cause runtime failures in a live Supabase environment.

### Final Verdict:
**PHASE 1 PARTIALLY VERIFIED — Additional corrections required.**

*Justification:* Core vulnerabilities are architecturally addressed, but three severe functional regressions (Owner Move-In Approvals blocked by trigger, Owner Room Image uploads blocked by Storage RLS, and a PL/pgSQL static reference to a missing `admin_user_roles` table in `is_admin()`) prevent approving Phase 1 for production or Phase 2 deployment without remediation.

---

## 2. SUMMARY OF FINDINGS & METRICS

| Classification | Critical | High | Medium | Low / Informational | Total |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **VERIFIED FIXED** | 2 | 2 | 1 | 0 | **5** |
| **PARTIALLY FIXED** | 1 | 2 | 1 | 0 | **4** |
| **REGRESSION INTRODUCED** | 2 | 1 | 0 | 0 | **3** |
| **NOT FIXED** | 0 | 1 | 1 | 0 | **2** |
| **NOT VERIFIED** | 0 | 1 | 0 | 0 | **1** |
| **TOTAL** | **5** | **7** | **3** | **0** | **15** |

---

## 3. DETAILED AUDIT FINDINGS

### Finding V-01: Website Path Traversal Fully Mitigated
- **Finding ID:** `V-SEC-01`
- **File Path:** `website/serve.js`
- **Exact Function:** `resolveSafePath()`, `safeDecodeURI()`
- **Classification:** **VERIFIED FIXED**
- **Severity:** Critical (Original DEF-SEC-01)
- **Verification Method:** Dynamic HTTP test suite execution (`website/test/security_path_traversal.test.js`) and code inspection.
- **Evidence:** Tested 16 attack vectors including recursive URL encoding (`%252e%252e%252f`), directory traversal (`/../`), null byte injections (`/index.html%00.png`), absolute paths, and Windows drive references (`/C:/Windows/win.ini`). Confinement verified via `path.resolve(publicRoot, '.' + safeRelative).startsWith(rootWithSep)`.
- **Result:** Pass (16/16 tests passed).
- **Recommended Correction:** None. Remediation is complete and robust.

---

### Finding V-02: TOCTOU Race Condition in File Existence & Symlink Verification
- **Finding ID:** `V-SEC-02`
- **File Path:** `website/serve.js`
- **Exact Function:** `resolveSafePath()` (Lines 84–93) & request handler (Lines 112–144)
- **Classification:** **PARTIALLY FIXED**
- **Severity:** Medium
- **Verification Method:** Static code inspection.
- **Evidence:** `fs.existsSync(resolvedPath)` and `fs.realpathSync(resolvedPath)` verify the path synchronously inside `resolveSafePath()`. However, the file is subsequently opened asynchronously via `fs.readFile()` in a separate callback. In multi-tenant environments with local file write access, a symlink could theoretically be swapped between check and read. Furthermore, if `targetPath` is a directory, `path.join(targetPath, 'index.html')` is read without re-verifying `realpathSync`.
- **Result:** Vulnerability is practically mitigated for standard static hosting, but architectural race condition remains.
- **Recommended Correction:** Open files using file descriptors via `fs.open()` with `O_NOFOLLOW` (where supported) or perform `fs.realpath` on the final `fileToRead` path immediately prior to stream transmission.

---

### Finding V-03: Owner Booking Approval Blocked by Database Invariant Trigger
- **Finding ID:** `V-REG-01`
- **File Paths:**
  - `website/app.js` (Line 3500)
  - `flutter_app/lib/views/owner_dashboard_screen.dart` (Line 1449)
  - `supabase/migrations/20261103000001_phase1_critical_security_remediation.sql` (Lines 130–165)
- **Exact Object:** `check_booking_activation_invariant()` trigger function & `loadOwnerApprovals` handler
- **Classification:** **REGRESSION INTRODUCED**
- **Severity:** Critical
- **Verification Method:** Code inspection and state-machine flow analysis.
- **Evidence:**
  In `website/app.js` line 3500:
  ```javascript
  const { error } = await db.from('bookings').update({ status: 'Active' }).eq('id', btn.dataset.bid);
  ```
  In `owner_dashboard_screen.dart` line 1449:
  ```dart
  await db.updateBookingStatus(req.id, 'Active');
  ```
  Both frontends approve a pending booking request by attempting to set `status = 'Active'`.
  However, the new database trigger enforces:
  ```sql
  IF NEW.status = 'Active' AND OLD.status <> 'Active' THEN
    IF NOT public.is_admin() AND (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
      IF NOT EXISTS (
        SELECT 1 FROM public.payments p
        WHERE p.booking_id = NEW.id AND p.status = 'Successful' AND p.student_id = NEW.student_id
      ) THEN
        RAISE EXCEPTION 'Security Policy Violation: Booking cannot be activated without verified payment';
      END IF;
    END IF;
  END IF;
  ```
  Because the student has only *requested* the room and has not yet paid, the owner's attempt to approve the booking throws `Security Policy Violation: Booking cannot be activated without verified payment`.
- **Result:** **Total blockage of Owner Booking Approvals.** No landlord can approve any booking request in either the web portal or the mobile application.
- **Recommended Correction:**
  1. In the application state machine, owner approval must transition the booking from `'Requested'` to `'Confirmed'` (or `'Approved'`), NOT `'Active'`.
  2. The student must then sign the lease and pay rent. Only upon successful server-side payment verification should the booking transition to `'Active'`.
  3. Update `website/app.js:3500` and `owner_dashboard_screen.dart:1449` to update `status` to `'Confirmed'`.

---

### Finding V-04: Owner Room Image & Chat Attachment Uploads Blocked by Storage RLS
- **Finding ID:** `V-REG-02`
- **File Paths:**
  - `flutter_app/lib/views/owner_dashboard_screen.dart` (Line 181)
  - `flutter_app/lib/views/chat_room_screen.dart` (Line 93)
  - `supabase/migrations/20261103000001_phase1_critical_security_remediation.sql` (Lines 320–329)
- **Exact Object:** Storage policy `"room-images: isolated upload"`
- **Classification:** **REGRESSION INTRODUCED**
- **Severity:** Critical
- **Verification Method:** Code inspection and RLS evaluation.
- **Evidence:**
  In `owner_dashboard_screen.dart` line 181:
  ```dart
  final fileName = '${DateTime.now().millisecondsSinceEpoch}_${image.name}';
  final url = await db.uploadRoomImage(fileName, bytes);
  ```
  In `chat_room_screen.dart` line 93:
  ```dart
  final fileName = 'chat_${widget.chatRoomId}_${DateTime.now().millisecondsSinceEpoch}_${image.name}';
  final url = await db.uploadRoomImage(fileName, bytes);
  ```
  Both files upload directly to the bucket root without a folder prefix.
  However, the new storage policy specifies:
  ```sql
  CREATE POLICY "room-images: isolated upload"
    ON storage.objects FOR INSERT
    WITH CHECK (
      bucket_id = 'room-images' 
      AND auth.role() = 'authenticated'
      AND (
        (storage.foldername(name))[1] = auth.uid()::text 
        OR (storage.foldername(name))[1] IN ('rooms', 'avatars')
      )
    );
  ```
  For root uploads, `(storage.foldername(name))[1]` is `NULL`. `NULL` does not match `auth.uid()` and is not in `('rooms', 'avatars')`.
- **Result:** All owner room image uploads and chat photo uploads fail RLS check and are rejected.
- **Recommended Correction:**
  Update `uploadRoomImage()` in Flutter to prefix room images with `'rooms/'` and update `chat_room_screen.dart` to upload chat attachments to an isolated chat folder (e.g. `'chat/${widget.chatRoomId}/'`), or adjust the policy to allow verified owners to upload to the `'rooms/'` prefix and update client upload paths accordingly.

---

### Finding V-05: Runtime Compilation Failure in `is_admin()` Function
- **Finding ID:** `V-DEP-01`
- **File Path:** `supabase/migrations/20261103000001_phase1_critical_security_remediation.sql` (Lines 21–52)
- **Exact Object:** Function `public.is_admin()`
- **Classification:** **REGRESSION INTRODUCED**
- **Severity:** Critical
- **Verification Method:** Schema cross-reference and PL/pgSQL compilation analysis.
- **Evidence:**
  In `is_admin()` lines 33–45:
  ```sql
  IF EXISTS (
    SELECT 1 FROM information_schema.tables 
    WHERE table_schema = 'public' AND table_name = 'admin_user_roles'
  ) THEN
    IF EXISTS (
      SELECT 1 FROM public.admin_user_roles
      WHERE user_id = auth.uid() 
        AND is_active = true 
        AND role IN ('super_admin', 'finance_admin', 'operations_admin')
    ) THEN
      RETURN true;
    END IF;
  END IF;
  ```
  The table `public.admin_user_roles` exists ONLY in the unapplied root file `supabase_final_hardened_financial_migration.sql`. It does NOT exist in `supabase_backend/schema.sql` or `supabase_setup.sql`.
  In PostgreSQL PL/pgSQL, static SQL statements within a function body are planned and validated at function invocation time regardless of enclosing `IF` conditions. The static query `SELECT 1 FROM public.admin_user_roles` causes PostgreSQL to throw:
  `ERROR: relation "public.admin_user_roles" does not exist`.
  Because `public.is_admin()` is invoked across virtually every RLS policy (`users`, `rooms`, `bookings`, `payments`, `storage.objects`), this error breaks all database queries for authenticated users.
- **Result:** Migration failure and catastrophic RLS breakdown on baseline databases.
- **Recommended Correction:**
  Use dynamic SQL (`EXECUTE ... INTO ...`) for optional table inspection, or ensure `admin_user_roles` is defined deterministically as a prerequisite migration table:
  ```sql
  IF EXISTS (
    SELECT 1 FROM information_schema.tables 
    WHERE table_schema = 'public' AND table_name = 'admin_user_roles'
  ) THEN
    EXECUTE 'SELECT EXISTS (SELECT 1 FROM public.admin_user_roles WHERE user_id = $1 AND is_active = true AND role IN (''super_admin'', ''finance_admin'', ''operations_admin''))'
    INTO is_admin_role
    USING auth.uid();
    IF is_admin_role THEN RETURN true; END IF;
  END IF;
  ```

---

### Finding V-06: Property Landlord Cannot View Signed Lease Agreements
- **Finding ID:** `V-SEC-03`
- **File Path:** `supabase/migrations/20261103000001_phase1_critical_security_remediation.sql` (Lines 307–316)
- **Exact Object:** Storage policy `"lease-docs: view"`
- **Classification:** **PARTIALLY FIXED**
- **Severity:** High
- **Verification Method:** Policy logic review.
- **Evidence:**
  Policy definition:
  ```sql
  CREATE POLICY "lease-docs: view"
    ON storage.objects FOR SELECT
    USING (
      bucket_id = 'lease-documents'
      AND (
        (storage.foldername(name))[1] = auth.uid()::text 
        OR auth.uid() = owner 
        OR public.is_admin()
      )
    );
  ```
  When a student signs a digital lease, the file is uploaded to `lease-documents/${student.uid}/lease_...`.
  The `owner` column in `storage.objects` is the student UID.
  The folder name is the student UID.
  When the property landlord attempts to inspect or download the lease agreement for their room, their `auth.uid()` matches neither `(storage.foldername(name))[1]` nor `owner`. Unless the landlord is a platform admin (`is_admin()`), the landlord is denied SELECT access to their tenant's signed lease!
- **Result:** Landlords cannot view, verify, or download signed lease contracts for their properties.
- **Recommended Correction:**
  Join with `public.bookings` to authorize the room owner of the associated booking:
  ```sql
  CREATE POLICY "lease-docs: view"
    ON storage.objects FOR SELECT
    USING (
      bucket_id = 'lease-documents'
      AND (
        (storage.foldername(name))[1] = auth.uid()::text 
        OR auth.uid() = owner 
        OR public.is_admin()
        OR EXISTS (
          SELECT 1 FROM public.bookings b
          WHERE b.student_id::text = (storage.foldername(name))[1]
            AND b.owner_id = auth.uid()
            AND b.status IN ('Confirmed', 'Active', 'Completed')
        )
      )
    );
  ```

---

### Finding V-07: Residual Client-Side Payment Mutations in Flutter Services
- **Finding ID:** `V-FIN-01`
- **File Path:** `flutter_app/lib/services/services.dart` (Lines 1930 & 1995)
- **Exact Function:** `processMonthlyRentCollection()`, `initiateRefund()`
- **Classification:** **NOT FIXED**
- **Severity:** High
- **Verification Method:** Source search for `from('payments')` mutations.
- **Evidence:**
  In `services.dart` line 1930:
  ```dart
  await _client.from('payments').insert({
    'booking_id': mandate['booking_id'],
    'student_id': mandate['student_id'],
    'amount': mandate['amount'],
    'method': mandate['payment_method'],
    'status': success ? 'Successful' : 'Failed',
    'razorpay_id': transactionId,
  });
  ```
  In `services.dart` line 1995:
  ```dart
  await _client.from('payments').update({
    'status': 'Refunded',
  }).eq('id', paymentId);
  ```
  While `createRazorpayPayment()` was deprecated and blocked, simulated auto-debit collection and client-initiated refund functions still execute direct `payments.insert()` and `payments.update()` operations from the Flutter client.
  Because `REVOKE INSERT, UPDATE ON public.payments` is active in the migration, these operations will fail at runtime with RLS / permission denied exceptions.
- **Result:** Dead/broken client code; potential student confusion or unhandled errors during mandate simulation or refund requests.
- **Recommended Correction:**
  Redirect monthly rent collection and refund operations to invoke authorized server-side Edge Functions (`process-refund`, `payment-webhook-receiver`).

---

### Finding V-08: Residual Client-Side Payment Update Calls in Room Expenses View
- **Finding ID:** `V-FIN-02`
- **File Path:** `flutter_app/lib/views/room_expenses_screen.dart` (Lines 1126 & 1276)
- **Exact Function:** `RazorpayCheckoutSheet.onPaymentSuccess` callbacks
- **Classification:** **NOT FIXED**
- **Severity:** Medium
- **Verification Method:** Source code inspection.
- **Evidence:**
  ```dart
  await client.from('payments').update({
    'receipt': 'Monthly Rent - ${_getMonthName(DateTime.now().month)} ${DateTime.now().year}',
  }).eq('razorpay_id', txId);
  ```
  The client attempts to mutate payment receipt metadata directly on the database.
- **Result:** Under Phase 1 RLS, direct client updates are revoked, causing silent catch failures in the client UI.
- **Recommended Correction:**
  Include receipt metadata in the order generation and cryptographic verification Edge Function parameters so the receipt is written server-side by the `service_role`.

---

### Finding V-09: Booking Activation Invariant Lacks Amount and Balance Certification
- **Finding ID:** `V-FIN-03`
- **File Path:** `supabase/migrations/20261103000001_phase1_critical_security_remediation.sql` (Lines 143–155)
- **Exact Object:** Function `public.check_booking_activation_invariant()`
- **Classification:** **PARTIALLY FIXED**
- **Severity:** High
- **Verification Method:** Specification compliance inspection against Audit DEF-FIN-01 criteria.
- **Evidence:**
  The trigger verifies that a payment with `status = 'Successful'` exists for `(booking_id, student_id)`.
  However, it does NOT verify:
  1. That the payment `amount` equals or exceeds the booking rent / deposit balance.
  2. That the payment currency is `INR`.
  3. That the payment has not already been applied to an earlier term or another booking.
  4. An invoice ID match.
- **Result:** If an attacker or compromised client manages to record a certified payment of ₹1 for a booking, the invariant trigger would allow full activation of that booking.
- **Recommended Correction:**
  Enforce payment amount threshold checks in the trigger or ensure activation occurs strictly via the atomic RPC `record_verified_rent_payment()`.

---

### Finding V-10: View Security Barrier & PII Shielding Verified
- **Finding ID:** `V-SEC-04`
- **File Path:** `supabase/migrations/20261103000001_phase1_critical_security_remediation.sql` (Lines 184–224)
- **Exact Objects:** Views `public.user_public_profiles` and `public.booking_counterpart_contacts`
- **Classification:** **VERIFIED FIXED**
- **Severity:** Critical (Original DEF-SEC-02)
- **Verification Method:** Schema inspection and column auditing.
- **Evidence:**
  - `user_public_profiles` excludes `phone`, `email`, `verification_docs`, `upi_id`, and `blocked`.
  - Configured with `WITH (security_barrier = true)` to prevent leaky WHERE clause subquery optimization attacks.
  - Granted to `anon, authenticated`.
  - `booking_counterpart_contacts` strictly restricts counterpart contact info to bookings in `('Active', 'Confirmed', 'Completed')`.
- **Result:** Student PII is successfully shielded from global anonymous and authenticated scraping.
- **Recommended Correction:** None.

---

### Finding V-11: Legacy Sensitive Documents in Storage Not Verified Migrated
- **Finding ID:** `V-STO-01`
- **File Path:** Supabase Storage (`room-images` vs `verification-documents` / `lease-documents`)
- **Exact Bucket:** `room-images`
- **Classification:** **NOT VERIFIED**
- **Severity:** High (Audit Requirement 5)
- **Verification Method:** Repository artifact audit.
- **Evidence:**
  Requirement 5 dictates:
  > "Determine whether previously uploaded sensitive files still exist in the public room-images bucket. Determine whether their old public URLs remain accessible. Check whether a migration and cache invalidation process exists. If no actual migration evidence exists, report it as NOT VERIFIED."
  No SQL data migration, Node.js script, or execution log exists in the repository that iterates over existing objects in `room-images/leases/` or `room-images/verifications/` to move them to private storage and invalidate public CDN URLs.
- **Result:** Status is **NOT VERIFIED**. Existing production/staging documents previously uploaded under the legacy scheme remain exposed at their old public URLs.
- **Recommended Correction:**
  Provide an administrative migration script using the Supabase Service Role SDK to enumerate, copy, and purge legacy sensitive files from `room-images`.

---

### Finding V-12: Test Fabrication Purged & Honest Reporting Restored
- **Finding ID:** `V-TST-01`
- **File Path:** `website/test/compileMasterReport.js`
- **Exact Functions:** Entire compiler script
- **Classification:** **VERIFIED FIXED**
- **Severity:** High (Original DEF-TST-01)
- **Verification Method:** Static inspection, execution, and output validation.
- **Evidence:**
  The 100-line `generate300Cases()` pseudo-random generator and `Math.sin(seed++)` loops were completely excised. The compiler now only reads real files (`raw-web-results.json`, `raw-app-results.json`, `raw-unit-results.json`, `raw-security-results.json`, `k6-summary.json`). Unexecuted suites are honestly tagged `NOT EXECUTED`.
- **Result:** Test report fabrication is eliminated.
- **Recommended Correction:** None.

---

### Finding V-13: CI Workflow Failure Masking Removed
- **Finding ID:** `V-TST-02`
- **File Path:** `.github/workflows/e2e.yml` (Lines 98–145)
- **Exact Steps:** `unit` and `vulnerability` jobs
- **Classification:** **VERIFIED FIXED**
- **Severity:** High (Original DEF-TST-01)
- **Verification Method:** YAML syntax and step analysis.
- **Evidence:**
  - Removed `node -c supabase_backend/functions/index.ts || true`.
  - Added authentic Node syntax checks on production JS scripts.
  - Added execution of `website/test/security_path_traversal.test.js`.
  - Removed `|| true` on security audit checks. Real errors now fail the workflow.
- **Result:** CI pipeline integrity restored.
- **Recommended Correction:** None.

---

### Finding V-14: Verification Suite Relies Primarily on Static Code Inspection
- **Finding ID:** `V-TST-03`
- **File Path:** `test_phase1_verification.js`
- **Exact Script:** Verification test runner
- **Classification:** **PARTIALLY FIXED**
- **Severity:** Medium
- **Verification Method:** Code analysis of test methodology.
- **Evidence:**
  `test_phase1_verification.js` validates remediation by performing `fs.readFileSync` and testing regex patterns on `.js`, `.dart`, and `.sql` source text. It does not spin up a live PostgreSQL database instance or validate trigger execution semantics. Consequently, it missed the static relation error in `is_admin()` (Finding V-05) and the owner approval trigger block (Finding V-03).
- **Result:** Test suite verifies file contents but does not prove end-to-end database engine behavior.
- **Recommended Correction:**
  Complement static AST checks with pgTAP or local Supabase Docker test container tests executing actual SQL statements against PostgreSQL.

---

### Finding V-15: Database Self-Verification Trigger for Rooms Verified
- **Finding ID:** `V-DB-01`
- **File Path:** `supabase/migrations/20261103000001_phase1_critical_security_remediation.sql` (Lines 377–400)
- **Exact Function:** `public.check_room_update_permissions()` & `trg_room_verification_guard`
- **Classification:** **VERIFIED FIXED**
- **Severity:** High
- **Verification Method:** Trigger definition review.
- **Evidence:**
  Trigger disallows non-admins from modifying `verified` or `owner_id` on `public.rooms`. Any attempt by an owner to set `verified = true` throws `Security Policy Violation: Only administrators can modify room verification status`.
- **Result:** Room self-verification is blocked.
- **Recommended Correction:** None.

---

## 4. REGRESSION & WORKFLOW IMPACT MATRIX

| Workflow | Status | Technical Cause & Impact |
| :--- | :---: | :--- |
| **Student Registration & Login** | **VERIFIED** | Auth user creation trigger and profile default insertion intact. |
| **Owner Registration & Login** | **VERIFIED** | Default role handling works as expected. |
| **Public Room Browsing** | **VERIFIED** | `rooms` and `room-images` SELECT policies open for genuine listings. |
| **Roommate Matching** | **VERIFIED** | Matching engine runs against `user_public_profiles` without leaking PII. |
| **Profile Management** | **VERIFIED** | Students and owners can update their non-protected profile fields. |
| **Chat & Messaging (Text)** | **VERIFIED** | Message insertion, thread listing, and peer name lookup operate normally. |
| **Chat Photo Attachments** | **FAILED** | `chat_room_screen.dart` uploads to root `chat_...`, which is rejected by `room-images` storage RLS. |
| **Booking Creation (Student)** | **VERIFIED** | Students can submit booking requests in `'Requested'` state. |
| **Owner Booking Approval** | **FAILED** | Owner approval sets `status = 'Active'`, which is blocked by the payment invariant trigger because no payment exists yet. |
| **Digital Lease Signing** | **VERIFIED** | Student canvas signature uploads to `lease-documents/${uid}/` and transitions booking to `'Confirmed'`. |
| **Landlord Lease Viewing** | **FAILED** | Storage policy on `lease-documents` excludes the room owner from viewing the lease. |
| **Owner Room Image Upload** | **FAILED** | `owner_dashboard_screen.dart` uploads to root `${timestamp}_${name}`, which is rejected by `room-images` storage RLS. |
| **Payment Checkout (Web)** | **VERIFIED** | Replaced client forgery with authoritative `triggerRazorpayWebPayment()`. |
| **Admin Dashboard (on Fresh DB)** | **FAILED** | Function `is_admin()` crashes if `admin_user_roles` table is absent in the schema. |

---

## 5. MIGRATION COMPATIBILITY AUDIT

1. **Ordering & Determinism:**
   `20261103000001_phase1_critical_security_remediation.sql` is well-structured and uses standard transactional SQL idioms.
2. **Missing Dependencies:**
   - **Critical Failure:** Function `is_admin()` contains a static reference to `public.admin_user_roles` which does not exist in the baseline schema (`supabase_backend/schema.sql` or `supabase_setup.sql`).
   - Function `record_verified_rent_payment` is referenced by Edge Functions but was omitted from the migration file.
3. **Rollback Considerations:**
   The migration drops legacy triggers (`on_payment_success`) and revokes privileges. A clean, non-insecure rollback script is not included in the repository and should be documented.

---

## 6. REQUIRED CORRECTIONS PRIOR TO STAGING / PHASE 2

Before proceeding to Phase 2, the following engineering corrections must be addressed:

1. **Fix `is_admin()` in Phase 1 Migration:**
   Convert the static `admin_user_roles` query to dynamic SQL with `EXECUTE ... INTO ...` or remove the dependency so it compiles safely on baseline schemas.
2. **Fix Owner Approval Workflow in Web and Mobile Frontends:**
   Update `website/app.js:3500` and `owner_dashboard_screen.dart:1449` to update `status` to `'Confirmed'` (not `'Active'`). Update the invariant trigger to clarify that `'Confirmed'` represents owner approval, and `'Active'` represents completed payment.
3. **Fix Room Image & Chat Attachment Upload Paths in Mobile App:**
   - Update `owner_dashboard_screen.dart:181` to upload to `'rooms/${fileName}'`.
   - Update `chat_room_screen.dart:93` and the storage RLS policy to support an authorized chat attachment directory.
4. **Fix Lease Document Storage Policy for Landlords:**
   Update `"lease-docs: view"` RLS policy to permit property owners sharing a confirmed or active booking to read their tenant's signed lease agreement.
5. **Clean Residual Payment Mutations in `services.dart`:**
   Remove or refactor `processMonthlyRentCollection()` and `initiateRefund()` in `flutter_app/lib/services/services.dart` to use Edge Functions instead of direct database mutations.
6. **Execute One-Time Storage Migration for Existing Files:**
   Provide and execute an administrative script to move any legacy identity or lease documents from `room-images` to private storage.

---

## 7. FINAL VERDICT

# [!] PHASE 1 PARTIALLY VERIFIED — Additional corrections required.

The core security perimeter (static path traversal, PII discovery shielding, test report honesty, and client payment insertion revocation) has been successfully re-architected. However, because three critical operational workflows (Owner Approvals, Room Image Uploads, and Database Admin RLS Evaluation) are currently broken by policy/trigger regressions, Phase 1 cannot be certified as production-ready until the required corrections above are implemented and verified.

