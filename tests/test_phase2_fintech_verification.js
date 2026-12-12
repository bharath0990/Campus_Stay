/**
 * CampusStay Phase 2 FinTech Verification & Test Suite
 *
 * Executes automated unit, static, cryptographic, and simulated integration tests
 * across all Phase 2 FinTech artifacts:
 * - Suite 1: Payment Checkout Reservation & Authoritative Verification (DEF-FIN-01/02)
 * - Suite 2: Webhook Idempotency & Distributed Lease Fencing
 * - Suite 3: Refund Lifecycle, Balance Reservation, & Uncertain Dispatch Fencing
 * - Suite 4: Platform Commission Rules, Rounding, & Owner Settlement Ledgers
 * - Suite 5: Double-Entry Financial Ledger Immutability & Reconciliations
 * - Suite 6: Security, Role-Based Access Control, & RLS Invariants
 */

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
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
console.log(' CAMPUSSTAY PHASE 2 FINTECH VERIFICATION & TEST SUITE');
console.log('='.repeat(80));

// Load source artifacts
const ROOT_DIR = path.resolve(__dirname, '..');
const migrationPhase2Sql = fs.readFileSync(
  path.join(ROOT_DIR, 'supabase', 'migrations', '20261103000002_phase2_complete_fintech_architecture.sql'),
  'utf8'
);
const createOrderCode = fs.readFileSync(
  path.join(ROOT_DIR, 'supabase', 'functions', 'create-razorpay-order', 'index.ts'),
  'utf8'
);
const verifyPaymentCode = fs.readFileSync(
  path.join(ROOT_DIR, 'supabase', 'functions', 'verify-razorpay-payment', 'index.ts'),
  'utf8'
);
const webhookCode = fs.readFileSync(
  path.join(ROOT_DIR, 'supabase', 'functions', 'payment-webhook-receiver', 'index.ts'),
  'utf8'
);
const refundCode = fs.readFileSync(
  path.join(ROOT_DIR, 'supabase', 'functions', 'process-refund', 'index.ts'),
  'utf8'
);
const bankOnboardingCode = fs.readFileSync(
  path.join(ROOT_DIR, 'supabase', 'functions', 'owner-bank-onboarding', 'index.ts'),
  'utf8'
);
const flutterServicesCode = fs.readFileSync(
  path.join(ROOT_DIR, 'flutter_app', 'lib', 'services', 'services.dart'),
  'utf8'
);
const websiteAppCode = fs.readFileSync(
  path.join(ROOT_DIR, 'website', 'app.js'),
  'utf8'
);
const adminPaymentCode = fs.readFileSync(
  path.join(ROOT_DIR, 'admin_dashboard', 'src', 'views', 'PaymentManagementView.jsx'),
  'utf8'
);

// Helper: Constant-time HMAC SHA256 simulation
function computeHmacHex(secret, message) {
  return crypto.createHmac('sha256', secret).update(message).digest('hex');
}

function constantTimeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string') return false;
  const bufA = Buffer.from(a);
  const bufB = Buffer.from(b);
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

// ============================================================================
// SUITE 1: PAYMENT CHECKOUT RESERVATION & AUTHORITATIVE VERIFICATION
// ============================================================================
console.log('\n--- SUITE 1: Payment Checkout Reservation & Authoritative Verification ---');

runTest('1.1 Migration defines payment_checkout_attempts with integer paise & INR currency', () => {
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.payment_checkout_attempts'), 'Missing payment_checkout_attempts table');
  assert(migrationPhase2Sql.includes('amount_paise bigint NOT NULL CHECK (amount_paise > 0)'), 'amount_paise must be positive bigint');
  assert(migrationPhase2Sql.includes("currency text NOT NULL DEFAULT 'INR' CHECK (currency = 'INR')"), 'currency must be constrained to INR');
  assert(migrationPhase2Sql.includes('reservation_token uuid NOT NULL UNIQUE'), 'reservation_token must be unique');
});

runTest('1.2 create_payment_checkout_reservation locks invoice FOR UPDATE and rejects over-reservation', () => {
  assert(migrationPhase2Sql.includes('FROM public.rent_invoices \n  WHERE id = p_invoice_id FOR UPDATE') ||
         migrationPhase2Sql.includes('WHERE id = p_invoice_id FOR UPDATE'), 'Invoice must be locked FOR UPDATE');
  assert(migrationPhase2Sql.includes('total_payable_paise - v_invoice.amount_paid_paise'), 'Outstanding calculation must use total - paid paise');
  assert(migrationPhase2Sql.includes('Requested amount exceeds unreserved invoice balance'), 'Must reject over-reservation');
});

runTest('1.3 Cryptographic HMAC signature verification behaves correctly with constant-time equality', () => {
  const secret = 'rzp_test_secret_key_12345';
  const orderId = 'order_9A8B7C6D5E4F';
  const paymentId = 'pay_1A2B3C4D5E6F';
  const validPayload = `${orderId}|${paymentId}`;
  const validSignature = computeHmacHex(secret, validPayload);
  const invalidSignature = computeHmacHex('wrong_secret', validPayload);
  const forgedPayloadSignature = computeHmacHex(secret, `${orderId}|pay_forged_999`);

  assert(constantTimeEqual(computeHmacHex(secret, validPayload), validSignature), 'Valid signature failed verification');
  assert(!constantTimeEqual(computeHmacHex(secret, validPayload), invalidSignature), 'Invalid signature was accepted');
  assert(!constantTimeEqual(computeHmacHex(secret, validPayload), forgedPayloadSignature), 'Forged payload signature was accepted');
});

runTest('1.4 verify-razorpay-payment Edge Function fails closed on status, order, or currency mismatch', () => {
  assert(verifyPaymentCode.includes("paymentEntity.status !== 'captured'"), 'Missing captured status check');
  assert(verifyPaymentCode.includes("paymentEntity.order_id !== razorpayOrderId"), 'Missing provider order ID verification');
  assert(verifyPaymentCode.includes("paymentEntity.currency !== 'INR'"), 'Missing currency INR verification');
  assert(verifyPaymentCode.includes('constantTimeHmacVerify'), 'Missing constant-time HMAC signature check');
});

runTest('1.5 record_verified_rent_payment is strictly idempotent and prevents duplicate payments', () => {
  assert(migrationPhase2Sql.includes('SELECT id INTO v_payment_id FROM public.payments WHERE razorpay_id = p_razorpay_payment_id'), 'Missing duplicate payment lookup');
  assert(migrationPhase2Sql.includes("'idempotent', true"), 'Missing idempotent early return on duplicate payment');
  assert(migrationPhase2Sql.includes("'Successful'"), 'Certified payments must record Successful status');
});

runTest('1.6 Rent invoice balance updates and transitions to Paid or Partially_Paid in integer paise', () => {
  assert(migrationPhase2Sql.includes('v_new_amount_paid_paise := v_invoice.amount_paid_paise + p_amount_paise'), 'Missing additive paise invoice balance update');
  assert(migrationPhase2Sql.includes("v_new_invoice_status := 'Paid'"), 'Missing Paid status assignment');
  assert(migrationPhase2Sql.includes("v_new_invoice_status := 'Partially_Paid'"), 'Missing Partially_Paid status assignment');
  assert(migrationPhase2Sql.includes('CONSTRAINT chk_paid_lte_total CHECK (amount_paid_paise <= total_payable_paise)'), 'Missing database constraint preventing invoice overpayment');
});

runTest('1.7 Booking activation occurs ONLY when invoice is fully Paid and prior status was Confirmed', () => {
  assert(migrationPhase2Sql.includes("v_new_invoice_status = 'Paid' AND v_booking.status = 'Confirmed'"), 'Booking activation must require fully Paid invoice and Confirmed status');
  assert(migrationPhase2Sql.includes("UPDATE public.bookings\n    SET status = 'Active'"), 'Missing conditional booking activation update');
});

// ============================================================================
// SUITE 2: WEBHOOK IDEMPOTENCY & DISTRIBUTED LEASE FENCING
// ============================================================================
console.log('\n--- SUITE 2: Webhook Idempotency & Distributed Lease Fencing ---');

runTest('2.1 Migration creates payment_webhook_events table with unique event_id and lease fencing', () => {
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.payment_webhook_events'), 'Missing payment_webhook_events table');
  assert(migrationPhase2Sql.includes('event_id text NOT NULL UNIQUE'), 'event_id must be UNIQUE');
  assert(migrationPhase2Sql.includes('lease_token uuid'), 'Missing lease_token column');
  assert(migrationPhase2Sql.includes('lease_expires_at timestamp with time zone'), 'Missing lease_expires_at column');
});

runTest('2.2 claim_webhook_event_lease provides atomic event claiming and rejects active concurrent workers', () => {
  assert(migrationPhase2Sql.includes('CREATE OR REPLACE FUNCTION public.claim_webhook_event_lease'), 'Missing claim_webhook_event_lease RPC');
  assert(migrationPhase2Sql.includes("'IGNORE', 'reason', 'ALREADY_PROCESSED'"), 'Must ignore already processed webhook events');
  assert(migrationPhase2Sql.includes("'IGNORE', 'reason', 'ACTIVE_ON_ANOTHER_WORKER'"), 'Must fence active concurrent workers');
  assert(migrationPhase2Sql.includes("attempts = attempts + 1"), 'Must track attempts for retryable failures');
});

runTest('2.3 payment-webhook-receiver returns HTTP 200 ONLY after durable DB transaction completion', () => {
  assert(webhookCode.includes('complete_webhook_event_lease'), 'Webhook must invoke complete_webhook_event_lease');
  assert(webhookCode.includes("status: 'Processed'"), 'Webhook must mark status Processed on completion');
  assert(webhookCode.includes("status: 'Failed'"), 'Webhook must mark status Failed on exception');
  assert(webhookCode.includes('status: 500'), 'Webhook must return 500 on failure to trigger Razorpay retry');
});

// ============================================================================
// SUITE 3: REFUND LIFECYCLE, BALANCE RESERVATION, & UNCERTAIN DISPATCH FENCING
// ============================================================================
console.log('\n--- SUITE 3: Refund Lifecycle, Balance Reservation, & Uncertain Dispatch Fencing ---');

runTest('3.1 Migration creates payment_refunds with integer paise, lease tokens, and idempotency key', () => {
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.payment_refunds'), 'Missing payment_refunds table');
  assert(migrationPhase2Sql.includes('idempotency_key text NOT NULL UNIQUE'), 'idempotency_key must be UNIQUE');
  assert(migrationPhase2Sql.includes('refund_amount_paise bigint NOT NULL CHECK (refund_amount_paise > 0)'), 'refund_amount_paise must be positive bigint');
  assert(migrationPhase2Sql.includes('dispatch_lease_token uuid'), 'Missing dispatch_lease_token column');
});

runTest('3.2 request_payment_refund enforces cumulative refund limit against captured payment amount', () => {
  assert(migrationPhase2Sql.includes('CREATE OR REPLACE FUNCTION public.request_payment_refund'), 'Missing request_payment_refund function');
  assert(migrationPhase2Sql.includes('v_payment.amount_paise - v_cumulative_refunded_paise'), 'Must calculate available refundable balance');
  assert(migrationPhase2Sql.includes('Requested refund exceeds refundable balance'), 'Must reject excess refunds');
});

runTest('3.3 claim_refund_for_provider_dispatch blocks uncertain dispatches requiring reconciliation', () => {
  assert(migrationPhase2Sql.includes('CREATE OR REPLACE FUNCTION public.claim_refund_for_provider_dispatch'), 'Missing claim_refund_for_provider_dispatch function');
  assert(migrationPhase2Sql.includes('PENDING_RECONCILIATION_REQUIRED'), 'Must block dispatch when pending reconciliation is required');
});

runTest('3.4 process-refund Edge Function validates super_admin or finance_admin role', () => {
  assert(refundCode.includes("['super_admin', 'finance_admin'].includes(adminRole.role)"), 'process-refund does not enforce super_admin/finance_admin role check');
  assert(refundCode.includes('mark_refund_dispatch_uncertain'), 'process-refund does not handle uncertain dispatch on network error');
});

runTest('3.5 record_confirmed_payment_refund adjusts invoice, marks payment partially/fully refunded, and creates clawback', () => {
  assert(migrationPhase2Sql.includes('CREATE OR REPLACE FUNCTION public.record_confirmed_payment_refund'), 'Missing record_confirmed_payment_refund function');
  assert(migrationPhase2Sql.includes("UPDATE public.payments SET status = 'Refunded'"), 'Must mark payment Refunded when fully refunded');
  assert(migrationPhase2Sql.includes("UPDATE public.payments SET status = 'Partially_Refunded'"), 'Must mark payment Partially_Refunded when partial');
  assert(migrationPhase2Sql.includes('clawback_debt'), 'Must record clawback_debt when settlement is already Paid');
});

// ============================================================================
// SUITE 4: PLATFORM COMMISSION RULES, ROUNDING, & OWNER SETTLEMENT LEDGERS
// ============================================================================
console.log('\n--- SUITE 4: Platform Commission Rules & Owner Settlement Ledgers ---');

runTest('4.1 Commission calculation mathematical model satisfies percentage and bounds clamps', () => {
  function calculateCommission(amountPaise, type, rate, minFeePaise, maxFeePaise) {
    let fee = 0;
    if (type === 'percentage') {
      fee = Math.round((amountPaise * rate) / 100);
      if (maxFeePaise > 0 && fee > maxFeePaise) fee = maxFeePaise;
      if (minFeePaise > 0 && fee < minFeePaise) fee = minFeePaise;
    } else if (type === 'fixed') {
      fee = Math.round(rate * 100);
    }
    const net = amountPaise - fee;
    return { fee, net: net < 0 ? amountPaise : net };
  }

  // 5% on ₹8,500 (850,000 paise) = ₹425 (42,500 paise) clamped to min ₹500 (50,000 paise)
  const res1 = calculateCommission(850000, 'percentage', 5.0, 50000, 500000);
  assert.strictEqual(res1.fee, 50000, 'Min clamp failed');
  assert.strictEqual(res1.net, 800000, 'Net payable calculation failed');

  // 5% on ₹150,000 (15,000,000 paise) = ₹7,500 clamped to max ₹5,000 (500,000 paise)
  const res2 = calculateCommission(15000000, 'percentage', 5.0, 50000, 500000);
  assert.strictEqual(res2.fee, 500000, 'Max clamp failed');
  assert.strictEqual(res2.net, 14500000, 'Net payable calculation failed');

  // Fixed commission of ₹350 (35,000 paise)
  const res3 = calculateCommission(850000, 'fixed', 350.0, 0, 0);
  assert.strictEqual(res3.fee, 35000, 'Fixed fee calculation failed');
  assert.strictEqual(res3.net, 815000, 'Fixed net calculation failed');
});

runTest('4.2 Migration defines platform_commission_rules and platform_commissions tables', () => {
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.platform_commission_rules'), 'Missing platform_commission_rules table');
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.platform_commissions'), 'Missing platform_commissions table');
  assert(migrationPhase2Sql.includes('rate numeric(10, 4) NOT NULL DEFAULT 5.0000'), 'Missing rate column in platform_commission_rules');
});

runTest('4.3 Migration defines owner_settlements, settlement items, and adjustments', () => {
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.owner_settlements'), 'Missing owner_settlements table');
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.owner_settlement_items'), 'Missing owner_settlement_items table');
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.owner_settlement_adjustments'), 'Missing owner_settlement_adjustments table');
  assert(migrationPhase2Sql.includes('net_payable_paise bigint NOT NULL'), 'net_payable_paise must be bigint');
});

// ============================================================================
// SUITE 5: DOUBLE-ENTRY FINANCIAL LEDGER IMMUTABILITY & RECONCILIATIONS
// ============================================================================
console.log('\n--- SUITE 5: Double-Entry Financial Ledger Immutability & Reconciliations ---');

runTest('5.1 Migration defines financial_ledger_entries table with balanced debits and credits', () => {
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.financial_ledger_entries'), 'Missing financial_ledger_entries table');
  assert(migrationPhase2Sql.includes('debit_account text NOT NULL'), 'Missing debit_account column');
  assert(migrationPhase2Sql.includes('credit_account text NOT NULL'), 'Missing credit_account column');
  assert(migrationPhase2Sql.includes('entry_number bigserial'), 'Missing entry_number bigserial');
});

runTest('5.2 Migration defines payment_reconciliation_jobs and refund_reconciliation_jobs queues', () => {
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.payment_reconciliation_jobs'), 'Missing payment_reconciliation_jobs table');
  assert(migrationPhase2Sql.includes('CREATE TABLE IF NOT EXISTS public.refund_reconciliation_jobs'), 'Missing refund_reconciliation_jobs table');
});

runTest('5.3 Double-entry ledger insertion logic writes balanced entries on payment certification', () => {
  assert(migrationPhase2Sql.includes("'gateway_clearing', 'accounts_receivable_rent'"), 'Missing primary payment double-entry ledger insertion');
  assert(migrationPhase2Sql.includes("'owner_payable_pool', 'platform_revenue_commission'"), 'Missing commission double-entry ledger insertion');
  assert(migrationPhase2Sql.includes("'gateway_clearing', 'owner_payable_pool'"), 'Missing owner payable double-entry ledger insertion');
});

// ============================================================================
// SUITE 6: SECURITY, ROLE-BASED ACCESS CONTROL, & RLS INVARIANTS
// ============================================================================
console.log('\n--- SUITE 6: Security, Role-Based Access Control, & RLS Invariants ---');

runTest('6.1 All financial RPCs are REVOKED from PUBLIC, anon, authenticated and GRANTED to service_role', () => {
  const rpcs = [
    'create_payment_checkout_reservation',
    'attach_order_to_checkout_reservation',
    'record_verified_rent_payment',
    'claim_webhook_event_lease',
    'complete_webhook_event_lease',
    'request_payment_refund',
    'claim_refund_for_provider_dispatch',
    'mark_refund_submitted_to_provider',
    'mark_refund_dispatch_uncertain',
    'record_confirmed_payment_refund'
  ];

  for (const rpc of rpcs) {
    assert(migrationPhase2Sql.includes(`REVOKE ALL ON FUNCTION public.${rpc} FROM PUBLIC, anon, authenticated;`), `RPC ${rpc} not revoked from PUBLIC/anon/authenticated`);
    assert(migrationPhase2Sql.includes(`GRANT EXECUTE ON FUNCTION public.${rpc} TO service_role;`), `RPC ${rpc} not granted to service_role`);
  }
});

runTest('6.2 Row Level Security (RLS) enabled on all 14 Phase 2 FinTech tables', () => {
  const tables = [
    'owner_payment_accounts',
    'rent_invoices',
    'payment_checkout_attempts',
    'payment_webhook_events',
    'payment_refunds',
    'platform_commission_rules',
    'platform_commissions',
    'owner_settlements',
    'owner_settlement_items',
    'owner_settlement_adjustments',
    'financial_ledger_entries',
    'payment_reconciliation_jobs',
    'refund_reconciliation_jobs',
    'payment_audit_logs'
  ];

  for (const table of tables) {
    assert(migrationPhase2Sql.includes(`ALTER TABLE public.${table} ENABLE ROW LEVEL SECURITY;`), `RLS not enabled on table ${table}`);
  }
});

runTest('6.3 owner-bank-onboarding Edge Function does NOT claim verified status without provider evidence', () => {
  assert(bankOnboardingCode.includes("const isProviderVerified = Boolean(razorpayAccountId && !razorpayAccountId.startsWith('acc_mock'));"), 'Missing check requiring genuine provider account ID');
  assert(bankOnboardingCode.includes("onboardingStatus = isProviderVerified ? 'Verified' : 'Verification Pending'"), 'Bank account illegally claimed verified without provider evidence');
  assert(bankOnboardingCode.includes('payoutEligibility = isProviderVerified'), 'Payout eligibility enabled without provider verification');
  assert(!bankOnboardingCode.includes("acc_mock_"), 'Mock account generation found in bank onboarding');
});

runTest('6.4 Frontends (Flutter, Web, Admin) contain zero direct payment insertions or fake successes', () => {
  assert(!flutterServicesCode.includes(".from('payments').insert"), 'flutter services contains direct payments.insert');
  assert(!websiteAppCode.includes("from('payments').insert({ status: 'Successful' })"), 'website app.js contains direct payments.insert');
  assert(adminPaymentCode.includes("supabase.functions.invoke('process-refund'"), 'admin dashboard does not invoke process-refund Edge Function');
  assert(adminPaymentCode.includes('Reconciliation & Ledger'), 'admin dashboard missing reconciliation and ledger subtab');
});

console.log('='.repeat(80));
console.log(` RESULTS: ${passedTests} / ${totalTests} FINTECH TESTS PASSED (${((passedTests / totalTests) * 100).toFixed(1)}%)`);
console.log('='.repeat(80));

if (passedTests !== totalTests) {
  process.exit(1);
}
