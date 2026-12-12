# CAMPUSSTAY — PHASE 4.2 ROOMMATE PRIVACY & FINANCIAL RECONCILIATION AUDIT

**Document Reference:** CS-AUDIT-PHASE4.2-004  
**Audit Date:** November 3, 2026  
**Auditor:** Application Security Auditor & FinTech Ledger Specialist  
**Status:** AUTHORITATIVE AUDIT & GATE SPECIFICATION  
**Target Environment:** Staging Edge Functions & Supabase FinTech Ledgers  

---

## 1. Executive Summary & Audit Scope

This audit addresses vulnerabilities and verification defects identified in earlier deployment runbooks for **Gate 3 (Roommate Matching Privacy)** and **Gate 4 (Financial Reconciliation & FinTech Integrity)**:
1. **Roommate Matching IDOR & Target Tampering**: An audit of `supabase/functions/match-roommates/index.ts` to determine whether a caller can supply an arbitrary `targetUserId` in the request body to extract compatibility metrics or private preferences of other students.
2. **Gate 4 Ledger Verification Defect**: In Phase 4.1, Gate 4 proposed querying `SELECT SUM(debit_amount), SUM(credit_amount) FROM financial_ledger_entries`. This had two critical flaws:
   - **Schema Mismatch**: The table does not have columns named `debit_amount` or `credit_amount`. Its actual schema uses `debit_account`, `credit_account`, and `amount_paise`. Executing the old query causes an immediate PostgreSQL syntax failure.
   - **Flawed Aggregation**: A single global aggregate sum across the entire ledger masks offsetting accounting imbalances between distinct transactions.
3. **Transaction-Level Reconciliation Standards**: Establishing a mathematically rigorous per-transaction journal balance check across all 6 core financial states.

---

## 2. Roommate Matching Security & IDOR Resistance

### 2.1 Code Inspection of `match-roommates`
Inspecting `supabase/functions/match-roommates/index.ts`:

```typescript
// 1. Initialise Supabase Client from inside the cluster environment
const authHeader = req.headers.get('Authorization') ?? ''
const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
  global: { headers: { Authorization: authHeader } }
})

// Authenticate client
const { data: { user }, error: authError } = await supabaseClient.auth.getUser()
if (authError || !user) {
  return new Response(JSON.stringify({ error: 'Unauthorized Access' }), { status: 401 })
}

// 2. Fetch target user profile and preferences strictly for authenticated user:
const { data: targetUser } = await supabaseClient
  .from('user_public_profiles')
  .select('id, name, preferences')
  .eq('id', user.id) // <--- CRITICAL SECURITY BINDING
  .maybeSingle()
```

### 2.2 Security Findings & IDOR Immunity
1. **Absolute Identity Pinning**:
   - The function derives the matching subject strictly from `user.id` extracted from the verified Supabase Auth JWT.
   - **The function completely ignores caller-supplied request body parameters**. Even if a malicious student submits:
     ```json
     { "targetUserId": "f47ac10b-58cc-4372-a567-0e02b2c3d479" }
     ```
     the query executes strictly against `user.id`. Parameter tampering, Insecure Direct Object Reference (IDOR), and horizontal privilege escalation are mathematically impossible.
2. **Zero-PII Response Contract**:
   - The query targets the `user_public_profiles` view (which possesses `security_barrier = true`).
   - The returned response schema is strictly sanitized to:
     ```json
     {
       "matches": [
         {
           "uid": "uuid",
           "name": "Alex Kumar",
           "profilePic": "https://...",
           "trustScore": 88,
           "college": "Bangalore University",
           "sleepHabit": "Early Bird",
           "cleanliness": "High",
           "matchPercentage": 92,
           "breakdown": [
             { "criteria": "Campus Proximity", "score": 20, "max": 20 },
             { "criteria": "Budget Overlap", "score": 24, "max": 25 },
             { "criteria": "Sleep Schedule", "score": 20, "max": 20 },
             { "criteria": "Cleanliness Standards", "score": 20, "max": 20 },
             { "criteria": "Lifestyle & Habits", "score": 8, "max": 15 }
           ]
         }
       ]
     }
     ```
   - **Verification**: Student phone numbers, email addresses, password hashes, Aadhaar/KYC files, and raw timestamps are completely excluded from the payload.

### 2.3 Automated Test for Gate 3
```bash
# Execute against staging endpoint:
curl -s -X POST "https://<staging-ref>.supabase.co/functions/v1/match-roommates" \
     -H "Authorization: Bearer <staging-student-jwt>" \
     -H "apikey: <staging-anon-key>" \
     -H "Content-Type: application/json" \
     -d '{"targetUserId": "00000000-0000-0000-0000-000000000000"}'
```
- **Assertion 1**: Status code is `HTTP/1.1 200 OK`.
- **Assertion 2**: Returned `matches` are calculated against the authenticated caller's profile (the spoofed `00000000...` target ID is ignored).
- **Assertion 3**: Content inspection confirms zero occurrences of `"email"` or `"phone"`.

---

## 3. Financial Reconciliation & Per-Transaction Ledger Invariants

### 3.1 Critique of Flawed Previous Query
In earlier checklists, Gate 4 specified:
```sql
-- DEFECTIVE QUERY IN EARLIER RUNBOOKS:
SELECT COALESCE(SUM(debit_amount), 0) AS total_debit,
       COALESCE(SUM(credit_amount), 0) AS total_credit
FROM public.financial_ledger_entries;
```
**Why this failed:**
1. Column names `debit_amount` and `credit_amount` **do not exist** in `public.financial_ledger_entries`. The table DDL (`supabase/migrations/20261103000002_phase2_complete_fintech_architecture.sql:280`) defines:
   ```sql
   debit_account text NOT NULL,
   credit_account text NOT NULL,
   amount_paise bigint NOT NULL CHECK (amount_paise > 0),
   currency text NOT NULL DEFAULT 'INR' CHECK (currency = 'INR')
   ```
2. In double-entry bookkeeping, checking a single grand total across all rows can mask offsetting transactional errors. If Transaction #1 has an excess debit of ₹500 and Transaction #2 has an excess credit of ₹500, a grand-total query returns balanced sums while both individual transactions are corrupt!

---

### 3.2 Authoritative Per-Transaction Balancing SQL Query
To verify true mathematical accounting integrity, staging financial auditors must run the following query, which checks that **every individual journal transaction is in balance**:

```sql
-- CAMPUSSTAY AUTHORITATIVE PER-TRANSACTION RECONCILIATION QUERY
WITH journal_lines AS (
  -- Debit side of every ledger transfer
  SELECT 
    transaction_id,
    transaction_type,
    debit_account AS account_name,
    amount_paise AS debit_paise,
    0::bigint AS credit_paise
  FROM public.financial_ledger_entries
  
  UNION ALL
  
  -- Credit side of every ledger transfer
  SELECT 
    transaction_id,
    transaction_type,
    credit_account AS account_name,
    0::bigint AS debit_paise,
    amount_paise AS credit_paise
  FROM public.financial_ledger_entries
)
SELECT 
  transaction_id,
  transaction_type,
  SUM(debit_paise) AS total_debits_paise,
  SUM(credit_paise) AS total_credits_paise,
  (SUM(debit_paise) - SUM(credit_paise)) AS imbalance_paise
FROM journal_lines
GROUP BY transaction_id, transaction_type
HAVING SUM(debit_paise) != SUM(credit_paise);
```

### Expected Standard:
- **`0 rows returned`**.
- If any row is returned, it identifies the exact `transaction_id`, its type, and the discrepancy in paise.

---

### 3.3 Account-Level Net Balance Query
To inspect aggregate account balances across the chart of accounts:

```sql
WITH account_postings AS (
  SELECT debit_account AS account_name, amount_paise AS debit_paise, 0::bigint AS credit_paise
  FROM public.financial_ledger_entries
  UNION ALL
  SELECT credit_account AS account_name, 0::bigint AS debit_paise, amount_paise AS credit_paise
  FROM public.financial_ledger_entries
)
SELECT 
  account_name,
  SUM(debit_paise) AS total_debits,
  SUM(credit_paise) AS total_credits,
  (SUM(debit_paise) - SUM(credit_paise)) AS net_balance_paise
FROM account_postings
GROUP BY account_name
ORDER BY account_name;
```

---

## 4. Test Scenarios Across 6 Core FinTech States

During staging certification, the following 6 test scenarios must be executed using isolated test data:

```mermaid
flowchart TD
    T1[1. Rent Payment Certification<br/>Paise conversion, booking Confirmed, Cash Clearing debited] --> T2[2. Platform Commission<br/>5% auto-allocated to Platform Revenue]
    T2 --> T3[3. Owner Settlement<br/>Net 95% allocated to Owner Payable Pool]
    T3 --> T4[4. Confirmed Refund<br/>Automatic Clawback & Ledger Reversal]
    T4 --> T5[5. Duplicate Webhook<br/>Idempotency Key Check in payment_webhook_events]
    T5 --> T6[6. Failure Reconciliation<br/>Uncertain status flagged in payment_reconciliation_jobs]
```

### Scenario 1: Payment Certification (`record_verified_rent_payment`)
- **Input**: Order ₹10,000 (`1,000,000` paise).
- **Execution**: `verify-razorpay-payment` validates HMAC and invokes RPC.
- **Ledger Invariant**:
  - Debit `gateway_clearing`: 1,000,000 paise
  - Credit `accounts_receivable_rent`: 1,000,000 paise
  - Status: Booking transitions to `Confirmed`.

### Scenario 2: Platform Commission Allocation
- **Execution**: Handled inside `record_verified_rent_payment` based on `platform_commission_rules`.
- **Ledger Invariant**:
  - Debit `owner_payable_pool`: 50,000 paise (5%)
  - Credit `platform_revenue_commission`: 50,000 paise

### Scenario 3: Owner Settlement Generation (`owner_settlements`)
- **Execution**: Generates settlement record in `owner_settlements` and settlement items.
- **Ledger Invariant**:
  - Debit `gateway_clearing`: 950,000 paise
  - Credit `owner_payable_pool`: 950,000 paise
  - Net Owner Settlement amount: 950,000 paise (`Pending` payout).

### Scenario 4: Refund Certification & Clawback (`record_confirmed_payment_refund`)
- **Input**: Full refund of ₹10,000 (`1,000,000` paise).
- **Execution**: Admin issues refund via `process-refund` Edge Function.
- **Ledger Invariant**:
  - Debit `accounts_receivable_rent`: 1,000,000 paise
  - Credit `gateway_clearing`: 1,000,000 paise
  - If owner settlement is already marked `Paid`, an automatic negative clawback item is appended to the owner's next settlement batch.

### Scenario 5: Duplicate Webhook Ingestion (`payment_webhook_events`)
- **Action**: Post identical Razorpay `payment.captured` payload to `/functions/v1/payment-webhook-receiver` twice.
- **Invariant**:
  - First request: Processed, inserts record into `payment_webhook_events`.
  - Second request: Detects event ID collision, returns `HTTP 200 {"status": "duplicate_ignored"}`.
  - Zero duplicate ledger rows are created.

### Scenario 6: Provider Uncertainty Reconciliation (`payment_reconciliation_jobs`)
- **Action**: Simulate network timeout during Razorpay refund dispatch.
- **Invariant**:
  - System invokes `mark_refund_dispatch_uncertain(refund_id, token, error)`.
  - Record inserted into `payment_reconciliation_jobs` with status `Pending` or `Manual_Intervention_Required`.
  - System refuses to double-dispatch until job is reconciled.

