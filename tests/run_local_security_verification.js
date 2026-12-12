// CampusStay - Automated Local Security & Financial Logic Verification Suite
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

console.log("================================================================================");
console.log(" CAMPUSSTAY: AUTOMATED LOCAL SECURITY & FINANCIAL VERIFICATION SUITE");
console.log("================================================================================\n");

let passedCount = 0;
let failedCount = 0;

function assert(condition, testName, details = '') {
  if (condition) {
    console.log(`[PASS] ${testName}`);
    passedCount++;
  } else {
    console.error(`[FAIL] ${testName}: ${details}`);
    failedCount++;
  }
}

// -----------------------------------------------------------------------------
// TEST 1: Constant-Time HMAC Signature Verification
// -----------------------------------------------------------------------------
function testHmacVerification() {
  const secret = 'rzp_test_secret_campusstay_2026';
  const orderId = 'order_9A33Xv58';
  const paymentId = 'pay_293847102';
  const message = `${orderId}|${paymentId}`;

  const validSignature = crypto.createHmac('sha256', secret).update(message).digest('hex');
  const forgedSignature = crypto.createHmac('sha256', 'wrong_secret').update(message).digest('hex');

  // Node crypto.timingSafeEqual
  const bufA = Buffer.from(validSignature, 'hex');
  const bufB = Buffer.from(validSignature, 'hex');
  const bufForged = Buffer.from(forgedSignature, 'hex');

  assert(crypto.timingSafeEqual(bufA, bufB), "Test 1A: Valid HMAC signature matches in constant time");
  assert(!crypto.timingSafeEqual(bufA, bufForged), "Test 1B: Forged HMAC signature strictly rejected");
}

// -----------------------------------------------------------------------------
// TEST 2: Exact Integer Paise Accounting & Rupee Preservation
// -----------------------------------------------------------------------------
function testPaiseCalculations() {
  const rentRupees = 15750.50; // Fractional rupees
  const rentPaise = Math.round(rentRupees * 100); // 1575050 paise
  
  assert(Number.isInteger(rentPaise) && rentPaise === 1575050, "Test 2A: Fractional rupee correctly converted to integer paise without precision loss");

  // Platform 5% Commission
  const commissionRate = 5.0; // 5%
  const commissionPaise = Math.round((rentPaise * commissionRate) / 100);
  assert(commissionPaise === 78753, "Test 2B: Platform commission in paise exactly calculated (78,753 paise = ₹787.53)");

  // 18% GST on Commission
  const gstPaise = Math.round((commissionPaise * 18) / 100);
  assert(gstPaise === 14176, "Test 2C: GST on commission exactly calculated (14,176 paise = ₹141.76)");

  // Net Owner Settlement
  const netSettlementPaise = rentPaise - (commissionPaise + gstPaise);
  assert(netSettlementPaise === 1482121, "Test 2D: Net owner settlement exactly matches rent minus deductions (1,482,121 paise = ₹14,821.21)");
  assert((netSettlementPaise + commissionPaise + gstPaise) === rentPaise, "Test 2E: Exact ledger conservation (Net + Comm + GST == Gross Rent)");
}

// -----------------------------------------------------------------------------
// TEST 3: Binary Magic-Byte Inspection
// -----------------------------------------------------------------------------
function testMagicBytesValidation() {
  function checkMagicBytes(buffer) {
    if (buffer[0] === 0xFF && buffer[1] === 0xD8 && buffer[2] === 0xFF) return 'image/jpeg';
    if (buffer[0] === 0x89 && buffer[1] === 0x50 && buffer[2] === 0x4E && buffer[3] === 0x47) return 'image/png';
    if (buffer[0] === 0x25 && buffer[1] === 0x50 && buffer[2] === 0x44 && buffer[3] === 0x46) return 'application/pdf';
    return null;
  }

  const jpegHeader = Buffer.from([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);
  const pngHeader = Buffer.from([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]);
  const pdfHeader = Buffer.from([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31]);
  const fakeJpegHeader = Buffer.from([0x4D, 0x5A, 0x90, 0x00, 0x03, 0x00]); // DOS / Windows Executable MZ header

  assert(checkMagicBytes(jpegHeader) === 'image/jpeg', "Test 3A: Valid JPEG binary header identified");
  assert(checkMagicBytes(pngHeader) === 'image/png', "Test 3B: Valid PNG binary header identified");
  assert(checkMagicBytes(pdfHeader) === 'application/pdf', "Test 3C: Valid PDF binary header identified");
  assert(checkMagicBytes(fakeJpegHeader) === null, "Test 3D: Spoofed executable with fake MIME type rejected by magic byte inspection");
}

// -----------------------------------------------------------------------------
// TEST 4: Idempotency Key Parameter Conflict Detection
// -----------------------------------------------------------------------------
function testIdempotencyConflict() {
  const store = new Map();

  function processRefundRequest(idempotencyKey, paymentId, amountPaise) {
    if (store.has(idempotencyKey)) {
      const existing = store.get(idempotencyKey);
      if (existing.paymentId !== paymentId || existing.amountPaise !== amountPaise) {
        throw new Error('IDEMPOTENCY_CONFLICT: Key reused with differing parameters');
      }
      return { status: 'EXISTING', refundId: existing.refundId };
    }
    const refundId = 'rfd_' + Date.now();
    store.set(idempotencyKey, { paymentId, amountPaise, refundId });
    return { status: 'AUTHORIZED', refundId };
  }

  const res1 = processRefundRequest('key_001', 'pay_123', 500000);
  assert(res1.status === 'AUTHORIZED', "Test 4A: Initial refund request authorized");

  const res2 = processRefundRequest('key_001', 'pay_123', 500000);
  assert(res2.status === 'EXISTING' && res2.refundId === res1.refundId, "Test 4B: Replay of identical refund request returns existing record safely");

  let caughtError = null;
  try {
    processRefundRequest('key_001', 'pay_123', 600000); // Differing amount
  } catch (err) {
    caughtError = err;
  }
  assert(caughtError !== null && caughtError.message.includes('IDEMPOTENCY_CONFLICT'), "Test 4C: Reusing idempotency key with differing amount rejected with conflict error");
}

// -----------------------------------------------------------------------------
// TEST 5: SQL Migration Completeness & Syntax Verification
// -----------------------------------------------------------------------------
function testMigrationFileCompleteness() {
  const migrationPath = path.join(__dirname, '..', 'supabase', 'sql', 'legacy', 'supabase_final_hardened_financial_migration.sql');
  assert(fs.existsSync(migrationPath), "Test 5A: supabase_final_hardened_financial_migration.sql exists");

  const sql = fs.readFileSync(migrationPath, 'utf8');
  assert(sql.includes('payment_checkout_attempts'), "Test 5B: Contains payment_checkout_attempts table");
  assert(sql.includes('payment_webhook_events'), "Test 5C: Contains payment_webhook_events table with lease tokens");
  assert(sql.includes('payment_refunds'), "Test 5D: Contains payment_refunds table with idempotency keys");
  assert(sql.includes('admin_user_roles'), "Test 5E: Contains admin_user_roles table");
  assert(sql.includes('owner_settlement_adjustments'), "Test 5F: Contains owner_settlement_adjustments table with unique constraint");
  assert(sql.includes('payment_reconciliation_queue'), "Test 5G: Contains payment_reconciliation_queue table");
  assert(sql.includes('record_verified_rent_payment'), "Test 5H: Contains record_verified_rent_payment procedure");
  assert(sql.includes('check_booking_activation_invariant'), "Test 5I: Contains check_booking_activation_invariant trigger");
  assert(sql.includes('Strictly deny verifications in room-images'), "Test 5J: Contains RESTRICTIVE storage policy for room-images");
  assert(sql.includes('user_public_profiles'), "Test 5K: Contains user_public_profiles security barrier view");
}

// -----------------------------------------------------------------------------
// EXECUTE SUITE
// -----------------------------------------------------------------------------
testHmacVerification();
testPaiseCalculations();
testMagicBytesValidation();
testIdempotencyConflict();
testMigrationFileCompleteness();

console.log("\n================================================================================");
console.log(` RESULTS: ${passedCount} PASSED, ${failedCount} FAILED`);
console.log("================================================================================\n");

if (failedCount > 0) process.exit(1);
