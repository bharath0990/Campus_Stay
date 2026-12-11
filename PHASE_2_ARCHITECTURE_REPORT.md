# CAMPUSSTAY — PHASE 2 FINTECH ARCHITECTURE & SPECIFICATION REPORT

**Author:** Principal FinTech Software Architect, Razorpay Integration Engineer, Supabase/PostgreSQL Architect, and Financial Security Engineer  
**Date:** November 3, 2026  
**Document Version:** 2.0.0-RELEASE  
**Scope:** Complete End-to-End Architectural Specification for Payment Processing, Invoicing, Refunds, Commissions, Owner Settlements, Financial Ledgers, and Reconciliations.

---

## 1. EXECUTIVE OVERVIEW

CampusStay Phase 2 transitions the platform from basic peer transactions into an institutional-grade, double-entry financial system. The primary goal is to ensure that **every rupee and paisa is tracked with mathematical precision, strict idempotency, authoritative third-party provider verification, and tamper-proof ledger immutability**.

### Key Architectural Tenets:
1. **Zero Client Trust:** Neither web nor mobile frontends can ever assert payment completion, modify payment status, set commission rates, or alter invoice balances.
2. **Integer Paise Representation (`BIGINT`):** All financial amounts across the database, Edge Functions, APIs, and frontends are expressed in integer paise (1 INR = 100 paise) using PostgreSQL `BIGINT` to prevent floating-point rounding errors.
3. **Atomic, Isolated State Transitions:** Database operations for payment certification, refund authorizations, and settlement calculations run inside ACID transactions with strict row-level locking (`FOR UPDATE`).
4. **Idempotent Checkout Reservations:** Student checkouts are gated by time-limited reservations (`payment_checkout_attempts`) to prevent double-charging and race conditions.
5. **Durable Fencing & Lease Tokens:** Webhooks and refund dispatchers utilize monotonic lease tokens and lease expiry timestamps to prevent split-brain execution across concurrent serverless workers.
6. **Immutable Double-Entry Financial Ledger:** All movements of funds generate append-only entries in `public.financial_ledger_entries`.

---

## 2. FINANCIAL LIFECYCLES & STATE MACHINES

### 2.1 The Complete Rent Collection Lifecycle

```mermaid
sequenceDiagram
    autonumber
    actor Student as Student (Web / App)
    participant EdgeOrder as Edge: create-razorpay-order
    participant DB as Supabase PostgreSQL
    participant RZP as Razorpay Gateway
    participant EdgeVerify as Edge: verify-razorpay-payment
    participant Webhook as Edge: payment-webhook-receiver
    actor Owner as Hostel Landlord

    Student->>EdgeOrder: Request Checkout (invoiceId, bookingId)
    Note over EdgeOrder: Authenticate JWT (Student UID)
    EdgeOrder->>DB: create_payment_checkout_reservation() [Lock Invoice FOR UPDATE]
    DB-->>EdgeOrder: attempt_id, reservation_token, payable_paise
    EdgeOrder->>RZP: POST /v1/orders (amount_paise, receipt, notes)
    RZP-->>EdgeOrder: order_id
    EdgeOrder->>DB: attach_order_to_checkout_reservation(order_id)
    EdgeOrder-->>Student: orderId, attemptId, reservationToken, keyId

    Student->>RZP: Complete Checkout via Razorpay Modal (UPI/Cards/Netbanking)
    RZP-->>Student: razorpay_payment_id, razorpay_order_id, razorpay_signature

    alt Synchronous Client Verification Flow
        Student->>EdgeVerify: Submit Verification Payload
        Note over EdgeVerify: Constant-Time HMAC Signature Check
        EdgeVerify->>RZP: GET /v1/payments/{payment_id}
        Note over EdgeVerify: Authoritative Provider Validation<br/>(status=captured, amount, currency, order_id)
        EdgeVerify->>DB: record_verified_rent_payment() [service_role]
        Note over DB: Atomically Consume Reservation,<br/>Record Payment, Update Invoice,<br/>Calculate Commission, Create Settlement Item,<br/>Write Double-Entry Ledger
        DB-->>EdgeVerify: Certified Success Result
        EdgeVerify-->>Student: Payment Certified (Receipt & Balance Updated)
    else Asynchronous Webhook Backup Flow (Browser Crash / Closed Tab)
        RZP->>Webhook: POST /payment-webhook-receiver (payment.captured)
        Note over Webhook: Constant-Time HMAC on Raw Body
        Webhook->>DB: claim_webhook_event_lease(event_id)
        Webhook->>DB: record_verified_rent_payment() [service_role Idempotent]
        Webhook->>DB: complete_webhook_event_lease(Processed)
        Webhook-->>RZP: HTTP 200 OK
    end

    Note over DB: Owner Settlement Ledger updated to Pending/Eligible
    Owner->>DB: Inspect Verified Settlement Balances
```

### 2.2 Payment Checkout Attempt State Transitions
- **`initiated`**: Reservation created; invoice balance locked; TTL clock running (15 min).
- **`order_created`**: Razorpay Order ID securely bound to attempt.
- **`consumed`**: Payment authoritatively captured and certified against invoice within TTL.
- **`consumed_late`**: Payment captured after reservation expiry; automatically flagged for durable reconciliation.
- **`expired`**: Reservation TTL elapsed without capture; reserved balance returned to invoice.
- **`released`**: Cancelled manually or replaced by newer checkout attempt.
- **`failed`**: Order creation or provider checkout failed.

### 2.3 Rent Invoice State Transitions
- **`Draft`**: Created during lease onboarding; not yet finalized.
- **`Pending` / `Issued`**: Published to student; full balance outstanding.
- **`Partially_Paid`**: Partial payment certified; remaining balance open for checkout.
- **`Paid`**: Full `total_payable_paise` certified. (Booking conditionally activates if move-in deposit).
- **`Overdue`**: `due_date` passed without full settlement.
- **`Cancelled`**: Voided by owner or tenancy termination.
- **`Reconciliation_Required`**: Discrepancy between certified payments and invoice balance.

### 2.4 The Complete Refund Lifecycle

```mermaid
sequenceDiagram
    autonumber
    actor Admin as Finance Admin
    participant EdgeRefund as Edge: process-refund
    participant DB as Supabase PostgreSQL
    participant RZP as Razorpay Gateway
    participant Webhook as Edge: payment-webhook-receiver
    actor Student as Student

    Admin->>EdgeRefund: Approve Refund (paymentId, amountPaise, reason, idempotencyKey)
    Note over EdgeRefund: Authenticate Admin & Check Roles (super_admin / finance_admin)
    EdgeRefund->>DB: request_payment_refund() [Lock Payment FOR UPDATE]
    Note over DB: Validate available refundable balance.<br/>Insert payment_refunds (status='Authorized')
    DB-->>EdgeRefund: refund_id
    EdgeRefund->>DB: claim_refund_for_provider_dispatch(refund_id)
    DB-->>EdgeRefund: lease_token (Fencing Active)

    EdgeRefund->>RZP: GET /v1/payments/{payment_id}/refunds (Pre-flight Idempotency Check)
    alt Refund Already Registered on Provider
        EdgeRefund->>DB: mark_refund_submitted_to_provider()
    else First Dispatch
        EdgeRefund->>RZP: POST /v1/payments/{payment_id}/refund (amount, notes)
        alt Success Response
            RZP-->>EdgeRefund: rzp_refund_id, status='processed'
            EdgeRefund->>DB: mark_refund_submitted_to_provider()
        else Network Timeout / Ambiguous Error
            EdgeRefund->>DB: mark_refund_dispatch_uncertain()
            Note over DB: Status='Dispatch_Pending_Reconciliation'
        end
    end

    RZP->>Webhook: POST webhook (refund.processed / refund.failed)
    Webhook->>DB: claim_webhook_event_lease(event_id)
    Webhook->>DB: record_confirmed_payment_refund() [service_role]
    Note over DB: Set refund status='Completed',<br/>Debit student refund account in ledger,<br/>Reopen invoice balance,<br/>Clawback commission & owner settlement
    Webhook->>DB: complete_webhook_event_lease(Processed)
    Webhook-->>RZP: HTTP 200 OK
    Note over Student: Notified of Refund Credit
```

### 2.5 Refund State Transitions
- **`Authorized`**: Admin approved; balance reserved from refundable pool.
- **`Dispatching`**: Worker actively holding dispatch lease token.
- **`Dispatch_Pending_Reconciliation`**: Network timeout occurred during provider POST; requires status check before retry.
- **`Submitted_To_Provider`**: Accepted by Razorpay API; awaiting webhook settlement.
- **`Completed`**: Final confirmation received from provider; ledger entries posted; invoice and settlements adjusted.
- **`Failed`**: Provider permanently rejected refund; reserved balance restored.
- **`Rejected`**: Admin rejected refund request.

---

## 3. DATABASE SCHEMA & ENTITY DESIGN

All monetary columns use `BIGINT` representing amounts in integer paise (e.g. ₹8,500.00 = `850000`).

### 3.1 Primary Financial Tables

#### 1. `public.rent_invoices`
Authoritative invoice entity for student rent, utility, and maintenance obligations.
- `id` (UUID, PK)
- `invoice_number` (VARCHAR(64), UNIQUE)
- `booking_id` (UUID, FK -> `bookings(id)`)
- `student_id` (UUID, FK -> `users(id)`)
- `owner_id` (UUID, FK -> `users(id)`)
- `room_id` (UUID, FK -> `rooms(id)`)
- `billing_month` (VARCHAR(32))
- `billing_period_start` (DATE)
- `billing_period_end` (DATE)
- `due_date` (DATE)
- `base_rent_paise` (BIGINT, CHECK > 0)
- `utility_charges_paise` (BIGINT, CHECK >= 0)
- `maintenance_charges_paise` (BIGINT, CHECK >= 0)
- `discount_paise` (BIGINT, CHECK >= 0)
- `total_payable_paise` (BIGINT, CHECK > 0)
- `amount_paid_paise` (BIGINT, DEFAULT 0, CHECK >= 0)
- `status` (VARCHAR(32), CHECK IN ('Draft', 'Issued', 'Partially_Paid', 'Paid', 'Overdue', 'Cancelled', 'Reconciliation_Required'))
- `created_at`, `updated_at` (TIMESTAMPTZ)
- *Constraint:* `total_payable_paise = base_rent_paise + utility_charges_paise + maintenance_charges_paise - discount_paise`
- *Constraint:* `amount_paid_paise <= total_payable_paise` (guarded by triggers)

#### 2. `public.payments` (Extended)
Authoritative financial receipt table.
- `id` (UUID, PK)
- `booking_id` (UUID, FK -> `bookings(id)`)
- `invoice_id` (UUID, FK -> `rent_invoices(id)`)
- `student_id` (UUID, FK -> `users(id)`)
- `amount` (INTEGER, Legacy compatibility in Rupees)
- `amount_paise` (BIGINT, Primary precision field, CHECK > 0)
- `currency` (VARCHAR(3), DEFAULT 'INR', CHECK = 'INR')
- `method` (VARCHAR(32))
- `status` (VARCHAR(32), CHECK IN ('Pending', 'Successful', 'Failed', 'Refunded', 'Partially_Refunded'))
- `razorpay_payment_id` / `razorpay_id` (VARCHAR(64), UNIQUE)
- `razorpay_order_id` (VARCHAR(64))
- `razorpay_signature` (TEXT)
- `receipt` (TEXT)
- `failure_reason` (TEXT)
- `captured_at` (TIMESTAMPTZ)
- `created_at` (TIMESTAMPTZ)

#### 3. `public.payment_checkout_attempts`
Time-limited reservations preventing double billing and race conditions.
- `id` (UUID, PK)
- `reservation_token` (UUID, UNIQUE)
- `booking_id` (UUID, FK -> `bookings(id)`)
- `invoice_id` (UUID, FK -> `rent_invoices(id)`)
- `student_id` (UUID, FK -> `users(id)`)
- `amount_paise` (BIGINT, CHECK > 0)
- `currency` (VARCHAR(3), DEFAULT 'INR', CHECK = 'INR')
- `razorpay_order_id` (VARCHAR(64), UNIQUE)
- `status` (VARCHAR(32), CHECK IN ('initiated', 'order_created', 'consumed', 'consumed_late', 'expired', 'released', 'failed'))
- `expires_at` (TIMESTAMPTZ)
- `consumed_at` (TIMESTAMPTZ)
- `consumed_by_payment_id` (UUID, FK -> `payments(id)`)
- `metadata` (JSONB)
- `created_at`, `updated_at` (TIMESTAMPTZ)

#### 4. `public.payment_webhook_events`
Strict idempotency and distributed lease fencing table.
- `id` (UUID, PK)
- `event_id` (VARCHAR(128), UNIQUE)
- `event_type` (VARCHAR(64))
- `lease_token` (UUID)
- `lease_expires_at` (TIMESTAMPTZ)
- `status` (VARCHAR(32), CHECK IN ('Received', 'Processing', 'Processed', 'Failed', 'Ignored'))
- `payload` (JSONB)
- `attempts` (INTEGER, DEFAULT 0)
- `last_error` (TEXT)
- `received_at`, `processed_at` (TIMESTAMPTZ)

#### 5. `public.payment_refunds`
Durable refund tracking with dispatch leases and provider idempotency.
- `id` (UUID, PK)
- `idempotency_key` (VARCHAR(128), UNIQUE)
- `dispatch_lease_token` (UUID)
- `dispatch_lease_expires_at` (TIMESTAMPTZ)
- `payment_id` (UUID, FK -> `payments(id)`)
- `invoice_id` (UUID, FK -> `rent_invoices(id)`)
- `student_id` (UUID, FK -> `users(id)`)
- `owner_id` (UUID, FK -> `users(id)`)
- `refund_amount_paise` (BIGINT, CHECK > 0)
- `currency` (VARCHAR(3), DEFAULT 'INR', CHECK = 'INR')
- `reason` (TEXT)
- `status` (VARCHAR(32), CHECK IN ('Authorized', 'Dispatching', 'Dispatch_Pending_Reconciliation', 'Submitted_To_Provider', 'Completed', 'Failed', 'Rejected'))
- `razorpay_refund_id` (VARCHAR(64), UNIQUE)
- `provider_status` (VARCHAR(32))
- `initiated_by` (UUID, FK -> `users(id)`)
- `failure_reason` (TEXT)
- `dispatch_attempts` (INTEGER, DEFAULT 0)
- `created_at`, `updated_at`, `completed_at` (TIMESTAMPTZ)

#### 6. `public.platform_commission_rules`
Configurable, effective-dated platform commission policies.
- `id` (UUID, PK)
- `rule_name` (VARCHAR(64), NOT NULL)
- `commission_type` (VARCHAR(16), CHECK IN ('percentage', 'fixed'))
- `rate` (NUMERIC(10, 4), CHECK >= 0) -- e.g. 5.0000 for 5%
- `min_fee_paise` (BIGINT, DEFAULT 0, CHECK >= 0)
- `max_fee_paise` (BIGINT, DEFAULT 0, CHECK >= 0)
- `priority` (INTEGER, DEFAULT 100)
- `valid_from` (TIMESTAMPTZ)
- `valid_until` (TIMESTAMPTZ)
- `is_active` (BOOLEAN, DEFAULT true)
- `created_at` (TIMESTAMPTZ)

#### 7. `public.platform_commissions` / `payment_commission_ledger`
Recorded commissions earned on every payment.
- `id` (UUID, PK)
- `payment_id` (UUID, UNIQUE, FK -> `payments(id)`)
- `owner_id` (UUID, FK -> `users(id)`)
- `rule_id` (UUID, FK -> `platform_commission_rules(id)`)
- `gross_amount_paise` (BIGINT)
- `commission_amount_paise` (BIGINT)
- `gst_amount_paise` (BIGINT, DEFAULT 0)
- `net_commission_paise` (BIGINT)
- `status` (VARCHAR(32), CHECK IN ('Collected', 'Refunded', 'Adjusted'))
- `created_at` (TIMESTAMPTZ)

#### 8. `public.owner_settlements` & `public.owner_settlement_items`
Owner settlement ledger managing rent payouts and clawbacks.
- `owner_settlements`:
  - `id` (UUID, PK)
  - `settlement_number` (VARCHAR(64), UNIQUE)
  - `owner_id` (UUID, FK -> `users(id)`)
  - `gross_amount_paise` (BIGINT)
  - `commission_amount_paise` (BIGINT)
  - `gateway_fee_paise` (BIGINT, DEFAULT 0)
  - `net_payable_paise` (BIGINT)
  - `status` (VARCHAR(32), CHECK IN ('Pending', 'Eligible', 'Processing', 'Submitted', 'Paid', 'Failed', 'Reversed', 'Reconciliation_Required'))
  - `provider_transfer_id` (VARCHAR(64), UNIQUE)
  - `bank_utr` (TEXT)
  - `failure_reason` (TEXT)
  - `initiated_at`, `settled_at`, `created_at`, `updated_at` (TIMESTAMPTZ)
- `owner_settlement_items`:
  - `id` (UUID, PK)
  - `settlement_id` (UUID, FK -> `owner_settlements(id)`)
  - `payment_id` (UUID, FK -> `payments(id)`)
  - `invoice_id` (UUID, FK -> `rent_invoices(id)`)
  - `amount_paise` (BIGINT)
  - `commission_paise` (BIGINT)
  - `net_paise` (BIGINT)
  - `item_type` (VARCHAR(32), CHECK IN ('rent_collection', 'refund_clawback', 'adjustment'))

#### 9. `public.owner_settlement_adjustments`
Clawback and debt recovery records created when refunds occur post-settlement.
- `id` (UUID, PK)
- `settlement_id` (UUID, FK -> `owner_settlements(id)`)
- `refund_id` (UUID, FK -> `payment_refunds(id)`)
- `owner_id` (UUID, FK -> `users(id)`)
- `adjustment_type` (VARCHAR(32), CHECK IN ('deduction', 'clawback_debt'))
- `amount_paise` (BIGINT)
- `status` (VARCHAR(32), CHECK IN ('applied', 'recovered', 'written_off'))
- `created_at` (TIMESTAMPTZ)

#### 10. `public.financial_ledger_entries`
Immutable, append-only double-entry ledger.
- `id` (UUID, PK)
- `entry_number` (BIGSERIAL)
- `transaction_id` (UUID, NOT NULL) -- Correlates payment_id or refund_id
- `transaction_type` (VARCHAR(32), CHECK IN ('payment', 'refund', 'commission', 'settlement', 'reconciliation_adjustment'))
- `debit_account` (VARCHAR(64)) -- e.g., 'gateway_clearing', 'platform_revenue', 'owner_payable', 'accounts_receivable'
- `credit_account` (VARCHAR(64))
- `amount_paise` (BIGINT, CHECK > 0)
- `currency` (VARCHAR(3), DEFAULT 'INR', CHECK = 'INR')
- `reference_table` (VARCHAR(64))
- `reference_id` (UUID)
- `description` (TEXT)
- `created_at` (TIMESTAMPTZ DEFAULT clock_timestamp())
- *Rule:* Only `service_role` can INSERT; UPDATE and DELETE are revoked from ALL roles.

#### 11. `public.payment_reconciliation_jobs` & `public.refund_reconciliation_jobs`
Durable asynchronous queue for handling discrepancies, late captures, and timeouts.
- `id` (UUID, PK)
- `job_type` (VARCHAR(32))
- `reference_id` (VARCHAR(64))
- `status` (VARCHAR(32), CHECK IN ('Pending', 'Processing', 'Resolved', 'Manual_Intervention_Required'))
- `details` (JSONB)
- `attempts` (INTEGER, DEFAULT 0)
- `created_at`, `resolved_at` (TIMESTAMPTZ)

#### 12. `public.owner_payment_accounts`
Bank account onboarding and KYC tracking.
- `id` (UUID, PK)
- `owner_id` (UUID, UNIQUE, FK -> `users(id)`)
- `account_holder_name` (TEXT)
- `bank_name` (TEXT)
- `account_number_masked` (TEXT) -- "•••• •••• 1234"
- `account_number_hash` (TEXT) -- SHA-256 for duplicate detection
- `ifsc_code` (TEXT)
- `upi_vpa` (TEXT)
- `razorpay_account_id` (VARCHAR(64), UNIQUE)
- `onboarding_status` (VARCHAR(32), CHECK IN ('Not Started', 'Information Required', 'Verification Pending', 'Verified', 'Rejected', 'Payouts Enabled', 'Payouts Restricted'))
- `payout_eligibility` (BOOLEAN, DEFAULT false)
- `verified_at`, `created_at`, `updated_at` (TIMESTAMPTZ)

#### 13. `public.payment_audit_logs`
Audit trail of financial and administrative interventions.
- `id` (UUID, PK)
- `entity_name` (VARCHAR(64))
- `entity_id` (UUID)
- `action` (VARCHAR(64))
- `actor_id` (UUID, FK -> `users(id)`)
- `actor_role` (VARCHAR(32))
- `previous_state` (JSONB)
- `new_state` (JSONB)
- `ip_address` (VARCHAR(45))
- `created_at` (TIMESTAMPTZ)

---

## 4. EDGE FUNCTION CONTRACTS & RESPONSIBILITIES

### 4.1 `create-razorpay-order`
- **Method:** `POST`
- **Auth:** Bearer Token (Authenticated Student)
- **Input:** `{ bookingId: UUID, invoiceId: UUID }`
- **Logic:**
  1. Authenticates student and validates invoice ownership.
  2. Queries `rent_invoices` with `FOR UPDATE` lock.
  3. Computes outstanding paise (`total_payable_paise - amount_paid_paise`).
  4. Calls database RPC `create_payment_checkout_reservation()`.
  5. Contacts Razorpay REST API: `POST https://api.razorpay.com/v1/orders`.
  6. Calls database RPC `attach_order_to_checkout_reservation()`.
- **Output:** `{ success: true, attemptId, reservationToken, orderId, amountPaise, currency: 'INR', keyId }`

### 4.2 `verify-razorpay-payment`
- **Method:** `POST`
- **Auth:** Bearer Token (Authenticated Student)
- **Input:** `{ attemptId, reservationToken, bookingId, invoiceId, razorpayOrderId, razorpayPaymentId, razorpaySignature }`
- **Logic:**
  1. Performs constant-time cryptographic HMAC verification on `razorpayOrderId|razorpayPaymentId`.
  2. Fetches authoritative payment record from Razorpay API: `GET https://api.razorpay.com/v1/payments/{payment_id}`.
  3. Fails closed unless status is `captured`, order ID matches, amount in paise matches reservation, and currency is `INR`.
  4. Invokes atomic stored procedure `record_verified_rent_payment()`.
- **Output:** `{ success: true, verified: true, paymentId, appliedPaise, bookingActivated: boolean }`

### 4.3 `payment-webhook-receiver`
- **Method:** `POST`
- **Auth:** `x-razorpay-signature` Header
- **Input:** Raw JSON Webhook Event payload
- **Logic:**
  1. Validates webhook signature using constant-time HMAC on the raw unparsed request text.
  2. Invokes database RPC `claim_webhook_event_lease()` to acquire 60-second lease token.
  3. If duplicate or active on another worker, returns HTTP 200 with ignored status.
  4. Dispatches event:
     - `payment.captured`: Calls `record_verified_rent_payment()` (idempotent).
     - `refund.processed`: Calls `record_confirmed_payment_refund()` (idempotent).
     - `refund.failed`: Updates refund status to `Failed`.
  5. Invokes `complete_webhook_event_lease(Processed)`.
  6. Returns HTTP 200 only upon durable database transaction success.

### 4.4 `process-refund`
- **Method:** `POST`
- **Auth:** Bearer Token (Admin with `super_admin` or `finance_admin` role)
- **Input:** `{ paymentId, refundAmountPaise, reason, idempotencyKey }`
- **Logic:**
  1. Validates admin authorization and role permissions.
  2. Calls `request_payment_refund()` to lock payment and reserve refundable balance atomically.
  3. Calls `claim_refund_for_provider_dispatch()` to obtain exclusive dispatch lease token.
  4. Performs pre-flight check to `GET /v1/payments/{payment_id}/refunds` to detect if already created on provider.
  5. Dispatches to Razorpay API `POST /v1/payments/{payment_id}/refund`.
  6. On timeout/network drop: calls `mark_refund_dispatch_uncertain()`.
  7. On success: calls `mark_refund_submitted_to_provider()`.
- **Output:** `{ success: true, refundId, razorpayRefundId, status: 'Submitted_To_Provider', amountPaise }`

### 4.5 `owner-bank-onboarding`
- **Method:** `POST`
- **Auth:** Bearer Token (Authenticated Owner)
- **Input:** `{ accountHolderName, bankName, accountNumber, ifscCode, upiVpa }`
- **Logic:**
  1. Validates IFSC regex (`^[A-Z]{4}0[A-Z0-9]{6}$`) and account number length (9 to 18 digits).
  2. Generates masked display string (`•••• •••• 1234`) and SHA-256 deduplication hash.
  3. If Razorpay Route credentials are configured, registers linked account via `POST https://api.razorpay.com/v1/accounts`.
  4. Stores record in `owner_payment_accounts` with onboarding status.
- **Output:** `{ success: true, maskedNumber, ifscCode, onboardingStatus }`

---

## 5. DOUBLE-ENTRY FINANCIAL LEDGER SPECIFICATION

Fund flows are recorded in `public.financial_ledger_entries` using balanced debits and credits:

1. **Rent Payment Collected:**
   - **Debit:** `gateway_clearing` (Asset) — ₹8,500.00 (`850000` paise)
   - **Credit:** `accounts_receivable_rent` (Asset) — ₹8,500.00 (`850000` paise)
2. **Platform Commission Allocation (e.g. 5%):**
   - **Debit:** `owner_payable_pool` (Liability) — ₹425.00 (`42500` paise)
   - **Credit:** `platform_revenue_commission` (Revenue) — ₹425.00 (`42500` paise)
3. **Owner Net Payable Allocation:**
   - **Debit:** `gateway_clearing` (Asset) — ₹8,075.00 (`807500` paise)
   - **Credit:** `owner_payable_pool` (Liability) — ₹8,075.00 (`807500` paise)
4. **Tenant Refund Completed:**
   - **Debit:** `accounts_receivable_rent` (Asset) — ₹8,500.00 (`850000` paise)
   - **Credit:** `gateway_clearing` (Asset) — ₹8,500.00 (`850000` paise)
   - **Compensating Debit/Credit:** Commission reversal & owner payable clawback.

---

## 6. OUTSTANDING BUSINESS DECISIONS & POLICIES

The platform architecture is designed to be configurable. The following commercial and tax parameters are flagged as requiring formal executive/accountant sign-off:

1. **Platform Commission Baseline Rate:** Currently configured to a standard 5.00% marketplace fee (capped between ₹500 and ₹5,000). Commercial team must confirm if fixed-tier rates apply for premium properties.
2. **GST / Tax Applicability on Commission:** By default, GST amount is set to 0 paise until the platform GSTIN is registered. The database supports adding 18% GST on platform commissions when configured.
3. **Gateway Fee Absorption:** Standard payment gateway processing fee (approx. 2% + GST) is currently absorbed by platform operations. If passed to student or owner, commission rule calculation must be adjusted.
4. **Post-Settlement Refund Clawback Recovery:** When a refund is approved after funds have already been settled to the landlord, the platform records a `clawback_debt` against future rent payouts. The legal recovery window and interest terms require commercial approval.
5. **Settlement Hold Period (T+N Days):** Recommended hold period is T+3 business days to allow move-in inspection dispute windows before funds become eligible for landlord payout.

---

## 7. ARCHITECTURE VERIFICATION CHECKLIST

- [x] All monetary amounts strictly defined as `BIGINT` integer paise.
- [x] Database invariant trigger enforces move-in payment certification before booking activation.
- [x] Constant-time HMAC cryptographic verification implemented in Edge Functions.
- [x] Fenced distributed lease tokens implemented for webhooks and refund dispatchers.
- [x] Double-entry append-only financial ledger defined.
- [x] Bank account numbers masked in frontend and hashed for storage deduplication.

