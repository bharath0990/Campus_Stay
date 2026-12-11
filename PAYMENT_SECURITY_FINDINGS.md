# CampusStay — Payment Security & FinTech Architecture Audit

**Auditor:** Principal FinTech Security Engineer, Application Security Auditor & Supabase Architect  
**Date:** November 6, 2026  
**Target Environment:** Supabase Production Database (`qynghqgbitcbczvfervg`)  
**Scope:** Payment Functions, Razorpay Edge Functions, RPC Permissions, Settlement Mechanics, Ledger Integrity  
**Workspace:** `C:\Users\padak\.gemini\antigravity\scratch\campus_stay`  

---

## 1. Executive Security Findings & Risk Summary

A thorough security audit was performed on the production payment architecture and its corresponding serverless Edge Functions. Four critical architectural and security vulnerabilities were identified in the live environment:

1. **CRITICAL VULNERABILITY (SEC-FIN-01) — Unauthenticated Payment Forgery via Insecure Production RPC:**
   The existing production database contains an 8-parameter version of `public.record_verified_rent_payment`. It is owned by `postgres`, configured as `SECURITY DEFINER`, lacks a function-level `search_path`, and has permissions granted to `PUBLIC`, `anon`, and `authenticated`. Any actor on the internet can call PostgREST RPC `POST /rest/v1/rpc/record_verified_rent_payment` with unverified parameters, forge payment records, activate bookings, and trigger owner settlements without ever contacting Razorpay.

2. **CRITICAL BLOCKED EXPLOIT / FAILURE (SEC-FIN-02) — Function Overload Ambiguity & PostgREST RPC Routing:**
   Applying the new 13-parameter payment certification function without dropping the legacy 8-parameter function results in PostgreSQL function overloading. PostgreSQL aborts migration transactions on `REVOKE ALL ON FUNCTION public.record_verified_rent_payment` with `ERROR: 42725`. Furthermore, leaving the old 8-parameter overload in production preserves the backdoor bypass even after the Edge Functions switch to the 13-parameter signature.

3. **FINANCIAL CALCULATION FLAW (SEC-FIN-03) — Non-Deterministic Commission Rule Selection:**
   Production's `record_verified_rent_payment` selects commission rules using:
   `SELECT * INTO v_rule FROM public.platform_commission_rules WHERE is_active = true LIMIT 1;`
   In PostgreSQL, `LIMIT 1` without `ORDER BY` returns a non-deterministic row based on physical table heap storage. Because production `platform_commission_rules` lacks `priority` and date constraints, adding future rules will cause unpredictable commission deductions.

4. **LEDGER INTEGRITY REALITY (SEC-FIN-04) — Double-Entry Ledger is Completely Absent from Production:**
   No table matching `%ledger%`, `%journal%`, or `%entry%` exists in production. Historical transactions rely entirely on single-entry balance mutations in `payments` and `owner_settlements`. True append-only, tamper-evident double-entry bookkeeping (`financial_ledger_entries`) is implemented locally in Migration 2, but has never been deployed to production.

---

## 2. Production `record_verified_rent_payment` Vulnerability Assessment

### 2.1 The Insecure Live Function
The actual production function retrieved from `qynghqgbitcbczvfervg` is defined as:
```sql
CREATE OR REPLACE FUNCTION public.record_verified_rent_payment(
  p_booking_id uuid,
  p_invoice_id uuid,
  p_student_id uuid,
  p_amount_paise bigint,
  p_method text,
  p_razorpay_payment_id text,
  p_razorpay_order_id text,
  p_razorpay_signature text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
...
```

### 2.2 Attack Vectors & Impact

```
+----------------------------------------------------------------------------------------------------+
|                               UNAUTHENTICATED ATTACK SCENARIO                                       |
+----------------------------------------------------------------------------------------------------+
| Attacker (No Auth / Anon JWT)                                                                      |
|    |                                                                                               |
|    |  POST /rest/v1/rpc/record_verified_rent_payment                                               |
|    |  {                                                                                            |
|    |    "p_booking_id": "9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d",                                   |
|    |    "p_invoice_id": null,                                                                      |
|    |    "p_student_id": "c3a6472b-8a8b-4ad3-9e12-40176bfa2b31",                                   |
|    |    "p_amount_paise": 1500000,                                                                 |
|    |    "p_method": "UPI",                                                                         |
|    |    "p_razorpay_payment_id": "pay_fake_99999",                                                |
|    |    "p_razorpay_order_id": "order_fake_88888",                                                 |
|    |    "p_razorpay_signature": "signature_forged"                                                 |
|    |  }                                                                                            |
|    v                                                                                               |
| Supabase PostgREST Gateway                                                                         |
|    |                                                                                               |
|    |-- 1. Evaluates Execution Grants: PUBLIC / anon has EXECUTE -> ALLOWED                         |
|    |-- 2. Executes Function under `SECURITY DEFINER` (runs as superuser `postgres`)                 |
|    |-- 3. Function inserts payment directly into `public.payments` (status = 'Successful')         |
|    |-- 4. Function marks booking as 'Active' in `public.bookings`                                  |
|    |-- 5. Function creates owner payout in `public.owner_settlements`                              |
|    |-- 6. Function sends notifications to student & owner                                          |
|    v                                                                                               |
| RESULT: Booking Activated & Owner Settlement Created with ₹0 Actual Cash Received!                |
+----------------------------------------------------------------------------------------------------+
```

1. **No Server-Side Signature Verification:**
   The function accepts `p_razorpay_signature` as an unverified string argument. It does **not** verify the cryptographic HMAC-SHA256 signature against `RAZORPAY_KEY_SECRET`. It assumes that the caller has already verified it.
2. **Open PostgREST Exposure:**
   Because execution was granted to `PUBLIC`, `anon`, and `authenticated` in `supabase_payment_architecture_migration.sql`, Supabase's automatic API layer exposes this function over HTTPS at `/rpc/record_verified_rent_payment`.
3. **Missing `search_path` (CWE-426):**
   The function executes as `SECURITY DEFINER` (with `postgres` superuser privileges) without setting `SET search_path = public, pg_temp;`. In PostgreSQL, a malicious caller could manipulate temporary schemas to hijack table resolutions and execute arbitrary SQL with superuser privileges.
4. **Non-Deterministic Commission Selection:**
   Line 42 of the function executes:
   `SELECT * INTO v_rule FROM public.platform_commission_rules WHERE is_active = true LIMIT 1;`
   Without an `ORDER BY priority ASC, valid_from DESC`, PostgreSQL returns whichever row appears first in the disk page. If an admin creates a promotional 2% commission rule alongside the 5% rule, the system will apply rules randomly.

---

## 3. End-to-End Razorpay Verification Flow Analysis

To understand how the platform is intended to function securely, the complete payment lifecycle through the Edge Functions was audited.

```mermaid
sequenceDiagram
    autonumber
    actor Tenant as Student / Tenant
    participant EdgeOrder as Edge: create-razorpay-order
    participant RZP as Razorpay API Gateway
    participant DB as Supabase PostgreSQL
    participant EdgeVerify as Edge: verify-razorpay-payment

    Tenant->>EdgeOrder: POST /create-razorpay-order (JWT auth, bookingId, invoiceId)
    activate EdgeOrder
    EdgeOrder->>DB: rpc('create_payment_checkout_reservation') [15-min lock]
    EdgeOrder->>RZP: POST /v1/orders (amount_paise, receipt, currency=INR)
    RZP-->>EdgeOrder: Return orderId: order_xxxx
    EdgeOrder->>DB: rpc('attach_order_to_checkout_reservation')
    EdgeOrder-->>Tenant: Return orderId, attemptId, reservationToken, keyId
    deactivate EdgeOrder

    Tenant->>RZP: Completes Checkout Modal (UPI / Card / NetBanking)
    RZP-->>Tenant: Returns razorpay_payment_id, razorpay_order_id, razorpay_signature

    Tenant->>EdgeVerify: POST /verify-razorpay-payment (JWT, IDs, signature)
    activate EdgeVerify
    EdgeVerify->>EdgeVerify: 1. Constant-time HMAC-SHA256 Verification against RAZORPAY_KEY_SECRET
    Note over EdgeVerify: If HMAC fails -> Abort 400 Bad Request
    EdgeVerify->>RZP: 2. GET /v1/payments/{payment_id} (Merchant Basic Auth)
    RZP-->>EdgeVerify: Return authoritative Payment Entity
    Note over EdgeVerify: 3. Verify status === 'captured' & order_id matches & currency === 'INR'
    EdgeVerify->>DB: 4. rpc('record_verified_rent_payment', 13 params) [service_role only]
    DB->>DB: Atomic mutation: record payment, update invoice, create settlement, insert double-entry ledger
    DB-->>EdgeVerify: Success JSON
    EdgeVerify-->>Tenant: Return Success (200 OK)
    deactivate EdgeVerify
```

### Edge Function Security Highlights:
1. **Constant-Time HMAC Verification:**
   `verify-razorpay-payment` executes `constantTimeHmacVerify` using Web Crypto API (`crypto.subtle.verify`), preventing timing attacks against the Razorpay signature.
2. **Server-to-Server Gateway Double-Check:**
   Before writing to the database, `verify-razorpay-payment` queries Razorpay's authoritative REST API (`https://api.razorpay.com/v1/payments/{id}`) using the merchant key secret to ensure the payment is genuinely `captured` and belongs to the registered merchant.
3. **Paise Precision Standard:**
   All API payloads, order calculations, and database calls strictly enforce integer paise (1 INR = 100 paise), avoiding floating-point rounding errors.
4. **Service-Role Isolation:**
   The certified payment mutation is invoked exclusively via `serviceClient.rpc('record_verified_rent_payment', ...)`. In Migration 2, this function strictly checks:
   `IF current_user != 'service_role' AND session_user != 'service_role' THEN RAISE EXCEPTION 'Security Policy Violation: record_verified_rent_payment is restricted to service_role'; END IF;`

---

## 4. Webhook and Refund Concurrency Architecture

### 4.1 Distributed Webhook Processing (`payment-webhook-receiver`)
- **Idempotency & Leases:** Webhook deliveries from Razorpay are asynchronous and subject to duplicates. The Edge Function calls `claim_webhook_event_lease(p_event_id, p_event_type, p_payload, 60)`.
- **Worker Lock:** If an event is already being processed by another edge instance, the RPC returns `action: 'SKIP'` or raises a lease acquisition exception, preventing double-crediting.
- **Completion:** Upon successful processing, `complete_webhook_event_lease` marks the event `Processed` and frees the lease token.

### 4.2 Refund Lifecycle & Reconciliation (`process-refund`)
- **Dual-Authorization:** An administrator requests a refund via `request_payment_refund`, which inserts a refund record with status `Authorized` and creates a pending ledger reversal.
- **Dispatch Lease:** The worker acquires a `claim_refund_for_provider_dispatch` lease token.
- **Uncertain State Recovery:** If the external call to Razorpay times out or returns an ambiguous network error, the function marks the record `mark_refund_dispatch_uncertain` (`Dispatch_Pending_Reconciliation`), preventing duplicate refund requests until automated reconciliation verifies gateway status.

---

## 5. Double-Entry Ledger Reconciliation & Audit

### Claim vs. Reality:
- **Prior Claim:** "Phase 2 established a hardened double-entry financial ledger in production."
- **Production Reality:** No double-entry ledger exists in `qynghqgbitcbczvfervg`.
  - Zero tables matching `%ledger%`, `%journal%`, or `%entry%`.
  - Production relies strictly on `public.payments` and `public.owner_settlements`.

### Architecture of `public.financial_ledger_entries` (Defined in Migration 2):
Once deployed, Migration 2 introduces the true double-entry ledger:
- **Columns:** `id`, `entry_number`, `booking_id`, `payment_id`, `settlement_id`, `refund_id`, `entry_type`, `account_type`, `direction` ('debit'/'credit'), `amount_paise`, `currency`, `description`, `metadata`, `created_at`.
- **Anti-Tampering Immutability Trigger:**
  ```sql
  CREATE OR REPLACE FUNCTION public.prevent_ledger_tampering()
  RETURNS trigger AS $$
  BEGIN
    RAISE EXCEPTION 'Financial ledger entries are strictly append-only and immutable';
  END;
  $$ LANGUAGE plpgsql;
  ```
  Enforced via `BEFORE UPDATE OR DELETE ON public.financial_ledger_entries`.
- **Balanced Entries:** Every rent payment creates a credit to `Accounts_Receivable` / `Landlord_Payable` and a debit to `Platform_Cash_Holding`.

---

## 6. Commission Rule Preservation Verification

### Status of Existing Rule in Production:
Production currently contains a single active commission rule:
- `rule_name`: Marketplace Commission
- `commission_type`: `percentage`
- `rate`: `5.00` (5%)
- `is_active`: `true`

### Protection During Migration:
In Migration 2, the seed statement is guarded by:
```sql
INSERT INTO public.platform_commission_rules (
  rule_name, is_active, commission_type, rate, min_fee_paise, max_fee_paise, priority, valid_from
)
SELECT 'Standard Marketplace Commission (5%)', true, 'percentage', 5.0000, 50000, 500000, 1, '2026-01-01 00:00:00Z'
WHERE NOT EXISTS (SELECT 1 FROM public.platform_commission_rules WHERE is_active = true);
```
Because an active rule is already present in production, the `WHERE NOT EXISTS` condition evaluates to false. **The existing active 5% commission rule will remain completely untouched and active.**

---

## 7. Security Action Plan & Recommendations

1. **Immediate Pre-Migration Drop:**
   Execute `DROP FUNCTION IF EXISTS public.record_verified_rent_payment(uuid, uuid, uuid, bigint, text, text, text, text);` to close the unauthenticated PostgREST vulnerability and prevent Error 42725.
2. **Deploy Migration 1 & 2 Under `service_role`:**
   Deploy the 13-parameter hardened function with explicit `SET search_path = public, pg_temp` and `service_role` execution restrictions.
3. **Deploy Double-Entry Ledger:**
   Deploy `public.financial_ledger_entries` to satisfy regulatory FinTech audit requirements.
4. **Backfill Historical Payment Paise:**
   Execute `UPDATE public.payments SET amount_paise = amount * 100 WHERE amount_paise IS NULL;`.

