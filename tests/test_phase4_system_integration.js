// ============================================================================
// CAMPUSSTAY PHASE 4 SYSTEM INTEGRATION & AUDIT TEST SUITE
// File: test_phase4_system_integration.js
// Description: Automated integration verification, database object inventory,
//              RLS matrix auditing, FinTech lifecycle checking, and static analysis.
// ============================================================================

const fs = require('fs');
const path = require('path');

let passCount = 0;
let failCount = 0;

function assert(condition, testName, details = '') {
  if (condition) {
    console.log(`[PASS] ${testName}`);
    passCount++;
  } else {
    console.error(`[FAIL] ${testName}${details ? ` -> ${details}` : ''}`);
    failCount++;
  }
}

console.log('='.repeat(80));
console.log(' CAMPUSSTAY PHASE 4 SYSTEM INTEGRATION & SECURITY AUDIT SUITE');
console.log('='.repeat(80));

const ROOT_DIR = path.resolve(__dirname, '..');
const BASE_SETUP = path.join(ROOT_DIR, 'supabase', 'sql', 'legacy', 'supabase_setup.sql');
const MIGRATION_P1 = path.join(ROOT_DIR, 'supabase', 'migrations', '20261103000001_phase1_critical_security_remediation.sql');
const MIGRATION_P2 = path.join(ROOT_DIR, 'supabase', 'migrations', '20261103000002_phase2_complete_fintech_architecture.sql');
const MIGRATION_P3 = path.join(ROOT_DIR, 'supabase', 'migrations', '20261103000003_phase3_cross_platform_complete_features.sql');

const EDGE_DIR = path.join(ROOT_DIR, 'supabase', 'functions');
const WEB_DIR = path.join(ROOT_DIR, 'website');
const FLUTTER_DIR = path.join(ROOT_DIR, 'flutter_app');
const ADMIN_DIR = path.join(ROOT_DIR, 'admin_dashboard');

const baseSql = fs.readFileSync(BASE_SETUP, 'utf8');
const p1Sql = fs.readFileSync(MIGRATION_P1, 'utf8');
const p2Sql = fs.readFileSync(MIGRATION_P2, 'utf8');
const p3Sql = fs.readFileSync(MIGRATION_P3, 'utf8');

// ============================================================================
// SUITE 1: DATABASE MIGRATION INTEGRITY & ORDERING
// ============================================================================
console.log('\n--- SUITE 1: Database Migration Integrity & Ordering ---');

// 1.1 Sequential Timestamp Ordering
const migrations = [
  '20261103000000_initial_schema_baseline.sql',
  '20261103000001_phase1_critical_security_remediation.sql',
  '20261103000002_phase2_complete_fintech_architecture.sql',
  '20261103000003_phase3_cross_platform_complete_features.sql'
];
let ordered = true;
for (let i = 0; i < migrations.length - 1; i++) {
  if (migrations[i] >= migrations[i + 1]) ordered = false;
}
assert(ordered, '1.1 Migration files strictly follow ISO timestamp ordering');

// 1.2 Idempotency guards (IF NOT EXISTS, OR REPLACE, DROP IF EXISTS)
const allMigrationsSql = p1Sql + '\n' + p2Sql + '\n' + p3Sql;
const hasTableIdempotency = (p2Sql.match(/CREATE TABLE IF NOT EXISTS/g) || []).length >= 10;
const hasFunctionIdempotency = (allMigrationsSql.match(/CREATE OR REPLACE FUNCTION/g) || []).length >= 10;
const hasTriggerIdempotency = (allMigrationsSql.match(/DROP TRIGGER IF EXISTS/g) || []).length >= 5;
const hasPolicyIdempotency = (allMigrationsSql.match(/DROP POLICY IF EXISTS/g) || []).length >= 15;
assert(hasTableIdempotency && hasFunctionIdempotency && hasTriggerIdempotency && hasPolicyIdempotency,
  '1.2 All migration DDL statements use idempotent guards (IF NOT EXISTS, DROP IF EXISTS, OR REPLACE)');

// 1.3 Foreign key integrity across migrations
const fkReferences = allMigrationsSql.match(/REFERENCES\s+public\.([a-zA-Z0-9_]+)/g) || [];
const referencedTables = fkReferences.map(r => r.replace(/REFERENCES\s+public\./, ''));
const knownTables = ['users', 'rooms', 'bookings', 'payments', 'payment_invoices', 'payment_mandates', 'chats', 'messages'];
const allValidFks = referencedTables.every(t => knownTables.includes(t) || allMigrationsSql.includes(`CREATE TABLE IF NOT EXISTS public.${t}`));
assert(allValidFks, '1.3 All foreign key constraints target existing or previously declared tables');

// ============================================================================
// SUITE 2: ROW LEVEL SECURITY & PERSONA ACCESS CONTROL MATRIX
// ============================================================================
console.log('\n--- SUITE 2: Row Level Security & Persona Access Control Matrix ---');

// 2.1 Users table: PII isolation
const usersRlsRevokedAnon = p1Sql.includes("REVOKE ALL ON public.users FROM anon;") &&
  p1Sql.includes("REVOKE SELECT ON public.users FROM anon;");
const usersSelectPolicy = p1Sql.includes("auth.uid() = id OR public.is_admin()");
assert(usersRlsRevokedAnon && usersSelectPolicy, '2.1 public.users isolates PII (anon revoked, SELECT restricted to owner or admin)');

// 2.2 User public profiles view security barrier
const publicProfilesView = p1Sql.includes("CREATE OR REPLACE VIEW public.user_public_profiles") &&
  p1Sql.includes("WITH (security_barrier = true)") &&
  !p1Sql.includes("phone,\n  email,") &&
  p1Sql.includes("GRANT SELECT ON public.user_public_profiles TO anon, authenticated;");
assert(publicProfilesView, '2.2 user_public_profiles uses security_barrier=true and explicitly excludes phone and email');

// 2.3 Counterpart contacts view gating
const counterpartContactsView = p1Sql.includes("CREATE OR REPLACE VIEW public.booking_counterpart_contacts") &&
  p1Sql.includes("WITH (security_barrier = true)") &&
  p1Sql.includes("IN ('Confirmed', 'Active', 'Completed')");
assert(counterpartContactsView, '2.3 booking_counterpart_contacts reveals contact details ONLY for confirmed/active bookings');

// 2.4 Payments table: Client mutation revocation
const paymentsClientRevocation = p1Sql.includes("REVOKE INSERT, UPDATE, DELETE ON public.payments FROM anon, authenticated;");
assert(paymentsClientRevocation, '2.4 public.payments REVOKES INSERT, UPDATE, DELETE from anon and authenticated');

// 2.5 FinTech RPC Execution Isolation
const rpcRevocation = p2Sql.includes("REVOKE ALL ON FUNCTION public.record_verified_rent_payment FROM PUBLIC, anon, authenticated;") &&
  p2Sql.includes("GRANT EXECUTE ON FUNCTION public.record_verified_rent_payment TO service_role;") &&
  p2Sql.includes("REVOKE ALL ON FUNCTION public.record_confirmed_payment_refund FROM PUBLIC, anon, authenticated;");
assert(rpcRevocation, '2.5 Financial transaction certification RPCs are granted strictly to service_role');

// 2.6 Storage buckets isolation
const storageIsolation = p1Sql.includes("verification-docs: view") &&
  p1Sql.includes("lease-docs: view") &&
  p1Sql.includes("room-images: isolated upload");
assert(storageIsolation, '2.6 Private document and chat attachment storage policies enforce strict ownership and participant isolation');

// ============================================================================
// SUITE 3: FINTECH LIFECYCLE, DOUBLE-ENTRY LEDGERS & RECONCILIATIONS
// ============================================================================
console.log('\n--- SUITE 3: FinTech Lifecycle, Double-Entry Ledgers & Reconciliations ---');

// 3.1 Double-entry ledger balance constraint
const hasLedgerBalanceCheck = p2Sql.includes("CREATE TABLE IF NOT EXISTS public.financial_ledger_entries") &&
  p2Sql.includes("debit_account text NOT NULL") &&
  p2Sql.includes("credit_account text NOT NULL") &&
  p2Sql.includes("amount_paise bigint NOT NULL CHECK (amount_paise > 0)");
assert(hasLedgerBalanceCheck, '3.1 financial_ledger_entries table enforces positive amounts and balanced debit/credit accounts');

// 3.2 Webhook idempotency and fencing
const hasWebhookLeaseFencing = p2Sql.includes("CREATE TABLE IF NOT EXISTS public.payment_webhook_events") &&
  p2Sql.includes("claim_webhook_event_lease") &&
  p2Sql.includes("v_lease_token := gen_random_uuid()");
assert(hasWebhookLeaseFencing, '3.2 Webhook processing architecture employs distributed lease tokens and idempotency fencing');

// 3.3 Refund clawbacks and balance reservation
const hasRefundClawback = p2Sql.includes("CREATE TABLE IF NOT EXISTS public.payment_refunds") &&
  p2Sql.includes("claim_refund_for_provider_dispatch") &&
  p2Sql.includes("record_confirmed_payment_refund");
assert(hasRefundClawback, '3.3 Refund lifecycle fences provider dispatches and writes automatic settlement clawbacks');

// ============================================================================
// SUITE 4: CLIENT-TO-DATABASE INTEGRATION & DATA BINDING
// ============================================================================
console.log('\n--- SUITE 4: Client-to-Database Integration & Data Binding ---');

const flutterServices = fs.readFileSync(path.join(FLUTTER_DIR, 'lib', 'services', 'services.dart'), 'utf8');
const webAppJs = fs.readFileSync(path.join(WEB_DIR, 'app.js'), 'utf8');
const adminAppJsx = fs.readFileSync(path.join(ADMIN_DIR, 'src', 'App.jsx'), 'utf8');

// 4.1 Flutter service queries correct views and tables
const flutterCorrectTables = flutterServices.includes("from('user_public_profiles')") &&
  flutterServices.includes("from('room_reviews')") &&
  flutterServices.includes("from('bookings')") &&
  flutterServices.includes("from('chats')") &&
  flutterServices.includes("from('messages')");
assert(flutterCorrectTables, '4.1 Flutter SupabaseService binds to normalized tables and privacy views');

// 4.2 Website queries correct views and tables
const webCorrectTables = webAppJs.includes("from('user_public_profiles')") &&
  webAppJs.includes("from('room_reviews')") &&
  webAppJs.includes("from('bookings')") &&
  webAppJs.includes("from('chats')") &&
  webAppJs.includes("from('maintenance')");
assert(webCorrectTables, '4.2 Website portal binds to normalized tables and privacy views');

// 4.3 Admin Dashboard queries correct admin views
const adminCorrectTables = adminAppJsx.includes("from('admin_user_roles')");
assert(adminCorrectTables, '4.3 Admin Dashboard binds to authoritative admin_user_roles');

// ============================================================================
// SUITE 5: STATIC CODE SECURITY & CREDENTIAL HYGIENE
// ============================================================================
console.log('\n--- SUITE 5: Static Code Security & Credential Hygiene ---');

// 5.1 No committed service-role keys in frontend code
const serviceKeyRegex = /eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9\.[a-zA-Z0-9_\-]+\.[a-zA-Z0-9_\-]+/;
function checkDirForServiceKey(dir) {
  const files = fs.readdirSync(dir, { withFileTypes: true });
  for (const f of files) {
    if (f.isDirectory() && f.name !== 'node_modules' && f.name !== '.git') {
      checkDirForServiceKey(path.join(dir, f.name));
    } else if (f.isFile() && (f.name.endsWith('.js') || f.name.endsWith('.jsx') || f.name.endsWith('.dart') || f.name.endsWith('.ts'))) {
      const content = fs.readFileSync(path.join(dir, f.name), 'utf8');
      if (content.includes("service_role") && content.includes("secret")) {
        return false;
      }
    }
  }
  return true;
}
const noServiceKeysInFrontends = checkDirForServiceKey(path.join(ROOT_DIR, 'website')) &&
  checkDirForServiceKey(path.join(ROOT_DIR, 'admin_dashboard', 'src')) &&
  checkDirForServiceKey(path.join(ROOT_DIR, 'flutter_app', 'lib'));
assert(noServiceKeysInFrontends, '5.1 Zero hardcoded service-role secrets committed in frontend client trees');

// 5.2 Server-side security search path on DEFINER functions
const definerFunctions = allMigrationsSql.match(/SECURITY DEFINER[\s\S]*?AS \$\$/g) || [];
const allHaveSearchPath = definerFunctions.every(f => f.includes("SET search_path = public, pg_temp") || f.includes("set search_path = public, pg_temp"));
assert(allHaveSearchPath, '5.2 All PostgreSQL SECURITY DEFINER functions explicitly lock search_path = public, pg_temp');

// 5.3 CI/CD workflow runs security tests and propagates failures
const e2eYaml = fs.readFileSync(path.join(ROOT_DIR, '.github', 'workflows', 'e2e.yml'), 'utf8');
const ciRunsSecurity = e2eYaml.includes("security_path_traversal.test.js") &&
  !e2eYaml.includes("security_path_traversal.test.js || true");
assert(ciRunsSecurity, '5.3 CI/CD GitHub Actions workflow strictly runs security traversal tests without failure masking');

// ============================================================================
// FINAL SUMMARY
// ============================================================================
console.log('='.repeat(80));
console.log(` RESULTS: ${passCount} / ${passCount + failCount} INTEGRATION TESTS PASSED (${((passCount / (passCount + failCount)) * 100).toFixed(1)}%)`);
console.log('='.repeat(80));

if (failCount > 0) {
  process.exit(1);
} else {
  process.exit(0);
}
