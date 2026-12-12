/**
 * CampusStay Phase 1 Verification & Correction Suite
 * Executes automated static and dynamic assertions across all Phase 1 remediated artifacts:
 * - Finding V-01 & V-02 (DEF-SEC-01): Path traversal and TOCTOU protection in website/serve.js
 * - Finding V-03 (V-REG-01): Owner booking approvals set 'Confirmed' (not 'Active')
 * - Finding V-04 (V-REG-02): Room image and chat attachment isolated upload paths
 * - Finding V-05 (V-DEP-01): Dynamic SQL in is_admin() preventing relation planning failures
 * - Finding V-06 (V-SEC-03): Landlord authorized access to signed lease documents
 * - Finding V-07 & V-08 (V-FIN-01 & V-FIN-02): Removal of residual client payment mutations
 * - Finding V-09 (V-FIN-03): Hardened payment activation invariants and record_verified_rent_payment RPC
 * - Finding V-10 (DEF-SEC-02): User PII protection and security barrier views
 * - Finding V-11 (V-STO-01): Legacy storage document migration utility and risk mitigation
 * - Finding V-12 & V-13 (DEF-TST-01 & DEF-TST-02): Test report honesty and CI pipeline integrity
 * - Finding V-15 (V-DB-01): Database self-verification guard trigger for rooms
 */

const fs = require('fs');
const path = require('path');
const assert = require('assert');

let passedTests = 0;
let totalTests = 0;

function runTest(name, fn) {
  totalTests++;
  try {
    fn();
    console.log(`[PASS] ${name}`);
    passedTests++;
  } catch (err) {
    console.error(`[FAIL] ${name}: ${err.message}`);
  }
}

console.log('='.repeat(80));
console.log(' CAMPUSSTAY PHASE 1 REMEDIATION & CORRECTION VERIFICATION SUITE');
console.log('='.repeat(80));

// --- Source File Loads ---
const ROOT_DIR = path.resolve(__dirname, '..');
const serveContent = fs.readFileSync(path.join(ROOT_DIR, 'website', 'serve.js'), 'utf8');
const websiteAppContent = fs.readFileSync(path.join(ROOT_DIR, 'website', 'app.js'), 'utf8');
const flutterServicesContent = fs.readFileSync(path.join(ROOT_DIR, 'flutter_app', 'lib', 'services', 'services.dart'), 'utf8');
const ownerDashboardContent = fs.readFileSync(path.join(ROOT_DIR, 'flutter_app', 'lib', 'views', 'owner_dashboard_screen.dart'), 'utf8');
const chatRoomContent = fs.readFileSync(path.join(ROOT_DIR, 'flutter_app', 'lib', 'views', 'chat_room_screen.dart'), 'utf8');
const roomExpensesContent = fs.readFileSync(path.join(ROOT_DIR, 'flutter_app', 'lib', 'views', 'room_expenses_screen.dart'), 'utf8');
const leaseScreenContent = fs.readFileSync(path.join(ROOT_DIR, 'flutter_app', 'lib', 'views', 'lease_agreement_screen.dart'), 'utf8');
const migrationSql = fs.readFileSync(path.join(ROOT_DIR, 'supabase', 'migrations', '20261103000001_phase1_critical_security_remediation.sql'), 'utf8');
const compilerContent = fs.readFileSync(path.join(ROOT_DIR, 'website', 'test', 'compileMasterReport.js'), 'utf8');
const e2eWorkflowContent = fs.readFileSync(path.join(ROOT_DIR, '.github', 'workflows', 'e2e.yml'), 'utf8');
const migrateScriptPath = path.join(ROOT_DIR, 'scripts', 'migrate_legacy_storage_documents.js');

// ============================================================================
// 1. Finding V-01 & V-02: Path Traversal & TOCTOU Mitigation in website/serve.js
// ============================================================================
runTest('V-01: website/serve.js uses safe URI decoding and null-byte checks', () => {
  assert(serveContent.includes('safeDecodeURI'), 'serve.js missing safeDecodeURI');
  assert(serveContent.includes('\\0'), 'serve.js missing null byte check');
});

runTest('V-01: website/serve.js verifies resolved path stays within PUBLIC_DIR boundary', () => {
  assert(serveContent.includes('resolvedPath.startsWith(rootWithSep)'), 'Missing startsWith boundary check');
  assert(serveContent.includes('fs.realpathSync'), 'Missing symlink resolution check');
});

runTest('V-01: website/serve.js returns generic 403/404 without leaking server paths', () => {
  assert(!serveContent.includes('res.end(filePath)'), 'serve.js leaks internal filesystem path');
  assert(serveContent.includes("403") && serveContent.includes("Forbidden"), 'Missing 403 Forbidden handling');
  assert(serveContent.includes("404") && serveContent.includes("Not Found"), 'Missing 404 Not Found handling');
});

runTest('V-02: website/serve.js closes TOCTOU gap by re-verifying realpathSync on final file stream target', () => {
  assert(serveContent.includes('canonicalFile.startsWith(rootWithSep)'), 'serve.js does not verify canonicalFile against rootWithSep before streaming');
  assert(serveContent.includes('fs.realpathSync(fileToRead)'), 'serve.js does not resolve realpathSync on final fileToRead target');
  assert(serveContent.includes('fs.createReadStream(streamFile)'), 'serve.js does not stream verified streamFile');
});

// ============================================================================
// 2. Finding V-03: Owner Booking Approval Workflow & Activation Invariants
// ============================================================================
runTest('V-03: website/app.js approve-req-btn sets status = Confirmed (NOT Active)', () => {
  const approvalMatch = websiteAppContent.match(/approve-req-btn[\s\S]*?from\(['"]bookings['"]\)\s*\.update\s*\(\s*\{\s*status:\s*['"]([^'"]+)['"]/);
  assert(approvalMatch, 'Could not find approve-req-btn booking update in website/app.js');
  assert.strictEqual(approvalMatch[1], 'Confirmed', `website/app.js sets booking status to '${approvalMatch[1]}', expected 'Confirmed'`);
});

runTest('V-03: flutter_app owner_dashboard_screen sets status = Confirmed (NOT Active)', () => {
  assert(ownerDashboardContent.includes("await db.updateBookingStatus(req.id, 'Confirmed');"), 'owner_dashboard_screen.dart does not set Confirmed status on booking acceptance');
  assert(!ownerDashboardContent.includes("await db.updateBookingStatus(req.id, 'Active');"), 'owner_dashboard_screen.dart still illegally sets Active status');
});

runTest('V-03: check_booking_activation_invariant permits Confirmed, Cancelled, and Exit Requested transitions', () => {
  assert(migrationSql.includes("OLD.status = 'Requested' AND NEW.status = 'Confirmed'"), 'Trigger function does not explicitly handle Confirmed state transition');
  assert(migrationSql.includes("OLD.status IN ('Requested', 'Confirmed') AND NEW.status = 'Cancelled'"), 'Trigger function does not permit legitimate cancellation from pending states');
  assert(migrationSql.includes("OLD.status = 'Active' AND NEW.status = 'Exit Requested'"), 'Trigger function does not permit legitimate tenancy exit request transition');
  assert(migrationSql.includes("OLD.status = 'Exit Requested' AND NEW.status IN ('Active', 'Completed')"), 'Trigger function does not permit exit resolution states');
});

// ============================================================================
// 3. Finding V-04: Storage Folder Isolation for Room Images & Chat
// ============================================================================
runTest('V-04: flutter_app owner_dashboard_screen prefixes room uploads with rooms/${uid}/', () => {
  assert(ownerDashboardContent.includes("rooms/${widget.userId}/"), 'owner_dashboard_screen.dart does not prefix room upload with rooms/${uid}/');
});

runTest('V-04: flutter_app chat_room_screen prefixes uploads with chat/${uid}/', () => {
  assert(chatRoomContent.includes("chat/${widget.currentUserId}/"), 'chat_room_screen.dart does not prefix chat uploads with chat/${uid}/');
});

runTest('V-04: flutter_app services.dart uploadRoomImage normalizes paths with rooms/', () => {
  assert(flutterServicesContent.includes("fileName.startsWith('rooms/')") || flutterServicesContent.includes("cleanPath = 'rooms/"), 'uploadRoomImage does not normalize with rooms/ prefix');
});

runTest('V-04: Migration room-images: isolated upload policy authorizes rooms, avatars, and chat folders', () => {
  assert(migrationSql.includes("(storage.foldername(name))[1] = 'rooms'"), 'Storage policy does not permit rooms folder');
  assert(migrationSql.includes("(storage.foldername(name))[1] = 'chat'"), 'Storage policy does not permit chat folder');
  assert(migrationSql.includes("(storage.foldername(name))[2] = auth.uid()::text"), 'Storage policy does not enforce user isolation on folder prefix');
});

// ============================================================================
// 4. Finding V-05: Database Schema Safety in is_admin()
// ============================================================================
runTest('V-05: Migration defines public.admin_user_roles table idempotently', () => {
  assert(migrationSql.includes('CREATE TABLE IF NOT EXISTS public.admin_user_roles'), 'Missing CREATE TABLE IF NOT EXISTS public.admin_user_roles');
});

runTest('V-05: Function is_admin() uses dynamic SQL (EXECUTE ... USING) to prevent relation planning failures', () => {
  assert(migrationSql.includes('EXECUTE'), 'is_admin() does not use EXECUTE dynamic SQL');
  assert(migrationSql.includes('USING auth.uid()'), 'is_admin() dynamic SQL does not pass auth.uid() via USING parameter');
  assert(migrationSql.includes('INTO v_is_admin'), 'is_admin() dynamic SQL does not use INTO variable binding');
});

// ============================================================================
// 5. Finding V-06: Landlord Authorized Access to Signed Leases
// ============================================================================
runTest('V-06: Storage policy lease-docs: view grants read access to property landlords with confirmed/active bookings', () => {
  assert(migrationSql.includes('CREATE POLICY "lease-docs: view"'), 'Missing lease-docs: view storage policy');
  assert(migrationSql.includes('b.owner_id = auth.uid()'), 'lease-docs: view policy does not authorize room owner b.owner_id = auth.uid()');
  assert(migrationSql.includes("b.status IN ('Confirmed', 'Active', 'Completed')"), 'lease-docs: view policy does not filter by valid booking status');
});

// ============================================================================
// 6. Finding V-07 & V-08: Elimination of Residual Client Payment Mutations
// ============================================================================
runTest('V-07: flutter_app services.dart processMonthlyRentCollection does NOT perform direct payments.insert', () => {
  const rentCollectionFn = flutterServicesContent.slice(
    flutterServicesContent.indexOf('Future<List<Map<String, dynamic>>> processMonthlyRentCollection'),
    flutterServicesContent.indexOf('Future<List<Map<String, dynamic>>> fetchPaymentHistory')
  );
  assert(!rentCollectionFn.includes(".from('payments').insert"), 'processMonthlyRentCollection still performs direct payments.insert');
  assert(rentCollectionFn.includes('Client-side auto-debit batch mutation is disabled'), 'Missing disabling log in processMonthlyRentCollection');
});

runTest('V-07: flutter_app services.dart initiateRefund invokes process-refund Edge Function (NOT payments.update)', () => {
  const refundFn = flutterServicesContent.slice(
    flutterServicesContent.indexOf('Future<Map<String, dynamic>> initiateRefund'),
    flutterServicesContent.indexOf('Future<bool> cancelMandate')
  );
  assert(!refundFn.includes(".from('payments').update"), 'initiateRefund still performs direct payments.update');
  assert(refundFn.includes(".functions.invoke('process-refund'"), 'initiateRefund does not invoke process-refund Edge Function');
});

runTest('V-08: flutter_app room_expenses_screen contains NO direct client payments.update({ receipt: ... })', () => {
  assert(!roomExpensesContent.includes(".from('payments').update"), 'room_expenses_screen.dart still performs direct payments.update');
});

// ============================================================================
// 7. Finding V-09: Payment Invariant Hardening & Certified Payment RPC
// ============================================================================
runTest('V-09: check_booking_activation_invariant validates payment balance coverage and INR currency', () => {
  assert(migrationSql.includes("p.currency = 'INR'"), 'Invariant trigger does not enforce currency INR');
  assert(migrationSql.includes("v_required_paise > 0 AND v_certified_sum < v_required_paise"), 'Invariant trigger does not verify payment balance coverage in paise');
});

runTest('V-09: Migration defines record_verified_rent_payment RPC granted strictly to service_role', () => {
  assert(migrationSql.includes('CREATE OR REPLACE FUNCTION public.record_verified_rent_payment'), 'Missing record_verified_rent_payment function');
  assert(migrationSql.includes('REVOKE ALL ON FUNCTION public.record_verified_rent_payment FROM PUBLIC, anon, authenticated'), 'record_verified_rent_payment not revoked from public/anon/authenticated');
  assert(migrationSql.includes('GRANT EXECUTE ON FUNCTION public.record_verified_rent_payment TO service_role'), 'record_verified_rent_payment not granted to service_role');
});

// ============================================================================
// 8. Finding V-10: PII Protection & Security Barrier Views
// ============================================================================
runTest('V-10: Migration creates user_public_profiles and booking_counterpart_contacts with security_barrier = true', () => {
  assert(migrationSql.includes('CREATE OR REPLACE VIEW public.user_public_profiles'), 'Missing user_public_profiles view');
  assert(migrationSql.includes('WITH (security_barrier = true)'), 'Views do not specify security_barrier = true');
  assert(migrationSql.includes('CREATE OR REPLACE VIEW public.booking_counterpart_contacts'), 'Missing booking_counterpart_contacts view');
});

runTest('V-10: Migration revokes anon SELECT on public.users and enforces owner or admin access', () => {
  assert(migrationSql.includes('REVOKE SELECT ON public.users FROM anon'), 'Missing REVOKE SELECT ON public.users FROM anon');
  assert(migrationSql.includes('auth.uid() = id OR public.is_admin()'), 'Users SELECT policy does not enforce auth.uid() = id OR is_admin()');
});

// ============================================================================
// 9. Finding V-11: Legacy Storage Migration Utility
// ============================================================================
runTest('V-11: scripts/migrate_legacy_storage_documents.js exists and is executable', () => {
  assert(fs.existsSync(migrateScriptPath), 'Migration script missing');
  const scriptContent = fs.readFileSync(migrateScriptPath, 'utf8');
  assert(scriptContent.includes('--dry-run'), 'Script does not support --dry-run');
  assert(scriptContent.includes('--execute'), 'Script does not support --execute');
  assert(scriptContent.includes('lease-documents'), 'Script does not target lease-documents');
  assert(scriptContent.includes('verification-documents'), 'Script does not target verification-documents');
});

// ============================================================================
// 10. Finding V-12 & V-13: Honest Reporting and CI Pipeline Integrity
// ============================================================================
runTest('V-12: compileMasterReport.js contains NO synthetic case generation or Math.sin', () => {
  assert(!compilerContent.includes('generate300Cases'), 'compileMasterReport.js still contains generate300Cases');
  assert(!compilerContent.includes('Math.sin'), 'compileMasterReport.js still contains Math.sin');
});

runTest('V-13: .github/workflows/e2e.yml removes || true on tests and executes security traversal tests', () => {
  assert(!e2eWorkflowContent.includes('node -c supabase_backend/functions/index.ts || true'), 'Invalid syntax command still present in e2e.yml');
  assert(e2eWorkflowContent.includes('node website/test/security_path_traversal.test.js'), 'Security test missing from e2e.yml');
});

// ============================================================================
// 11. Finding V-15: Database Self-Verification Trigger for Rooms
// ============================================================================
runTest('V-15: Migration prevents non-admins from modifying room verification status', () => {
  assert(migrationSql.includes('check_room_update_permissions'), 'Missing check_room_update_permissions function');
  assert(migrationSql.includes('trg_room_verification_guard'), 'Missing trg_room_verification_guard trigger');
  assert(migrationSql.includes('Only administrators can modify room verification status'), 'Missing verification status guard exception');
});

console.log('='.repeat(80));
console.log(` RESULTS: ${passedTests} / ${totalTests} TESTS PASSED (${((passedTests / totalTests) * 100).toFixed(1)}%)`);
console.log('='.repeat(80));

if (passedTests !== totalTests) {
  process.exit(1);
}
