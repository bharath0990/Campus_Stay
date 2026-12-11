# CAMPUSSTAY — PHASE 4.1 EDGE FUNCTION SECURITY & AUTHENTICATION MATRIX

**Document Version:** 1.0.0  
**Audit Date:** November 3, 2026  
**Status:** AUTHORITATIVE & APPROVED FOR STAGING DEPLOYMENT  
**Target Environment:** Staging / Production Supabase Runtime  

---

## 1. Executive Summary & Architecture Overview

In earlier deployment runbooks, a blanket deployment pattern using `--no-verify-jwt` was erroneously applied across multiple client-facing Edge Functions. In Supabase, the `--no-verify-jwt` flag completely disables API Gateway validation of inbound Bearer JSON Web Tokens (JWT). When enabled at the gateway, unauthorized requests lacking a cryptographically valid Supabase Auth signature are immediately rejected at the edge with `HTTP 401 Unauthorized`, protecting backend compute, preventing DDoS/brute-force attacks against compute workers, and providing multi-layered defense-in-depth.

This document establishes the **authoritative security classification for all 8 CampusStay Edge Functions**.

### Key Architectural Rule:
- **Client-Facing Edge Functions (7 functions)**: MUST enforce gateway JWT verification (`supabase functions deploy <name>`). The API gateway validates the token before executing Deno isolate code. The function then additionally performs internal subject verification via `supabase.auth.getUser()`.
- **Third-Party Webhook Receiver (1 function)**: The `payment-webhook-receiver` function MUST be deployed with `--no-verify-jwt`. Razorpay webhooks originate from Razorpay backend servers which do not possess Supabase Auth tokens. Authentication is strictly enforced inside the function using constant-time cryptographic HMAC SHA-256 verification of the raw request payload against `RAZORPAY_WEBHOOK_SECRET`.

---

## 2. Comprehensive Security Matrix across all 8 Functions

| Function Name | Inbound Caller | Gateway JWT Verification | Internal Caller Auth (`getUser`) | Role & Resource Ownership Validation | Service Role Credential Usage | Signature / Secret Verification | Correct Deployment CLI Command |
|---|---|---|---|---|---|---|---|
| **`create-razorpay-order`** | Student (Mobile/Web) | **ENABLED** (Default) | `userClient.auth.getUser()` verifies JWT | Verifies caller owns booking (`user_id = user.id`) or invoice | Scoped; retrieves booking and calls Razorpay Orders API | Razorpay Key ID & Secret from environment | `supabase functions deploy create-razorpay-order` |
| **`verify-razorpay-payment`** | Student (Mobile/Web) | **ENABLED** (Default) | `userClient.auth.getUser()` verifies JWT | Verifies caller owns target booking/invoice | Scoped; calls atomic settlement & invoice procedures | Timing-safe HMAC SHA-256 of `order_id \| payment_id` against `RAZORPAY_KEY_SECRET` | `supabase functions deploy verify-razorpay-payment` |
| **`process-refund`** | Admin Dashboard (`super_admin` / `finance_admin`) | **ENABLED** (Default) | `userClient.auth.getUser()` verifies JWT | Restrictive RBAC check against `admin_user_roles` table | Scoped; executes payment refund and double-entry reversal | Validates admin role and idempotency key | `supabase functions deploy process-refund` |
| **`owner-bank-onboarding`** | Owner (Mobile/Web) | **ENABLED** (Default) | `supabaseService.auth.getUser()` verifies JWT | Checks `users` table for `role = 'owner'` | Scoped; creates linked Razorpay contact & fund account | IFSC Regex validation + SHA-256 hash storage | `supabase functions deploy owner-bank-onboarding` |
| **`match-roommates`** | Authenticated Student | **ENABLED** (Default) | `supabaseClient.auth.getUser()` verifies JWT | Restricts data to public profiles (`user_public_profiles`), strips PII | Anon key + user token (No service role bypass) | N/A | `supabase functions deploy match-roommates` |
| **`send-email`** | Authenticated System / User | **ENABLED** (Default) | `supabaseClient.auth.getUser()` verifies JWT | Validates authenticated caller context | Anon key + SendGrid REST dispatch | Validates `SENDGRID_API_KEY` presence | `supabase functions deploy send-email` |
| **`suggest-optimal-price`** | Authenticated Owner / Student | **ENABLED** (Default) | `supabaseClient.auth.getUser()` verifies JWT | Public room statistics aggregation | Anon key + user token (RLS enforced) | N/A | `supabase functions deploy suggest-optimal-price` |
| **`payment-webhook-receiver`** | Razorpay Webhook Service | **DISABLED** (`--no-verify-jwt`) | N/A (External webhook, no Supabase session) | Idempotent event verification against `payment_webhook_events` | Service role for atomic ledger updates | Timing-safe HMAC SHA-256 (`x-razorpay-signature` against `RAZORPAY_WEBHOOK_SECRET`) | `supabase functions deploy payment-webhook-receiver --no-verify-jwt` |

---

## 3. Deep-Dive Function Specifications

### 3.1. `create-razorpay-order`
- **Path:** `supabase/functions/create-razorpay-order/index.ts`
- **Purpose:** Initiates a checkout transaction on Razorpay for a room booking deposit or rent invoice.
- **Security Posture:**
  - Gateway JWT verification stops unauthenticated requests.
  - Resolves `user.id` from `auth.getUser()`.
  - Queries `bookings` or `invoices` ensuring the caller is either the tenant or has legitimate access.
  - Converts rupee amounts to paise integer representation (`Math.round(amount * 100)`).
  - Never trusts client-submitted price amounts; calculates amount directly from database invoice.
- **Deployment:**
  ```bash
  supabase functions deploy create-razorpay-order
  ```

---

### 3.2. `verify-razorpay-payment`
- **Path:** `supabase/functions/verify-razorpay-payment/index.ts`
- **Purpose:** Verifies payment payload returned by Razorpay Standard Checkout modal on Flutter/Web.
- **Security Posture:**
  - Gateway JWT verification enabled.
  - Validates `userClient.auth.getUser()`.
  - Calculates expected signature via constant-time subtle crypto HMAC SHA-256:
    $$\text{HMAC-SHA256}(\text{order\_id} \mathbin{\Vert} \text{"|"} \mathbin{\Vert} \text{payment\_id}, \text{RAZORPAY\_KEY\_SECRET})$$
  - Calls database function `record_verified_payment(...)` which atomically marks booking confirmed, generates payment transaction ledger entry, and locks payment row.
- **Deployment:**
  ```bash
  supabase functions deploy verify-razorpay-payment
  ```

---

### 3.3. `process-refund`
- **Path:** `supabase/functions/process-refund/index.ts`
- **Purpose:** Financial admin operation to issue partial or full refunds.
- **Security Posture:**
  - Gateway JWT verification enabled.
  - Rejects callers who do not possess `super_admin` or `finance_admin` entries in `admin_user_roles`.
  - Enforces strict refund caps (refund amount cannot exceed original payment amount minus previous refunds).
  - Triggers Razorpay refund endpoint and updates double-entry bookkeeping ledgers (`debit: refunds_payable`, `credit: payment_clearing`).
- **Deployment:**
  ```bash
  supabase functions deploy process-refund
  ```

---

### 3.4. `owner-bank-onboarding`
- **Path:** `supabase/functions/owner-bank-onboarding/index.ts`
- **Purpose:** Captures and validates owner payout accounts for Razorpay Route / automated settlements.
- **Security Posture:**
  - Gateway JWT verification enabled.
  - Validates caller role is `owner`.
  - Enforces Indian Financial System Code (IFSC) regex: `^[A-Z]{4}0[A-Z0-9]{6}$`.
  - Stores masked account number (`****` + last 4) in database for display; stores raw details securely in Razorpay Linked Accounts.
  - SHA-256 hashes account numbers to prevent duplicate payout configurations across rogue entities.
- **Deployment:**
  ```bash
  supabase functions deploy owner-bank-onboarding
  ```

---

### 3.5. `match-roommates`
- **Path:** `supabase/functions/match-roommates/index.ts`
- **Purpose:** Multi-attribute compatibility scoring for prospective student roommates.
- **Security & Privacy Posture:**
  - Gateway JWT verification enabled.
  - Queries `user_public_profiles` view rather than raw `users` table.
  - Explicitly strips phone numbers, email addresses, KYC records, and raw timestamps.
  - Only returns `id`, `name`, `cleanliness_score`, `study_habits`, `sleep_schedule`, and aggregated match percent.
- **Deployment:**
  ```bash
  supabase functions deploy match-roommates
  ```

---

### 3.6. `send-email`
- **Path:** `supabase/functions/send-email/index.ts`
- **Purpose:** Dispatches transactional email notifications via SendGrid.
- **Security Posture:**
  - Gateway JWT verification enabled.
  - Validates authenticated user token.
  - Falls back to console simulation if `SENDGRID_API_KEY` is not provisioned on staging.
- **Deployment:**
  ```bash
  supabase functions deploy send-email
  ```

---

### 3.7. `suggest-optimal-price`
- **Path:** `supabase/functions/suggest-optimal-price/index.ts`
- **Purpose:** Machine learning / heuristic pricing recommendations for property owners.
- **Security Posture:**
  - Gateway JWT verification enabled.
  - Uses anon client with caller's authorization header to preserve database RLS boundaries.
- **Deployment:**
  ```bash
  supabase functions deploy suggest-optimal-price
  ```

---

### 3.8. `payment-webhook-receiver`
- **Path:** `supabase/functions/payment-webhook-receiver/index.ts`
- **Purpose:** Ingests asynchronous status webhooks from Razorpay (`order.paid`, `payment.captured`, `payment.failed`, `refund.processed`).
- **Security Posture:**
  - **Gateway JWT verification MUST BE DISABLED** (`--no-verify-jwt`), because Razorpay webhook infrastructure has no Supabase authentication session.
  - Inbound request MUST contain `x-razorpay-signature` header.
  - Payload is read as raw byte string to prevent JSON serialization whitespace tampering.
  - Validated against `RAZORPAY_WEBHOOK_SECRET` via timing-safe HMAC SHA-256 comparison.
  - Deduplication: Every webhook payload ID is recorded in `payment_webhook_events`. If event is already processed, returns `HTTP 200 { "status": "duplicate_ignored" }`.
- **Deployment:**
  ```bash
  supabase functions deploy payment-webhook-receiver --no-verify-jwt
  ```

---

## 4. Staging Secrets Provisioning Checklist

Prior to deploying Edge Functions, the following environment secrets must be configured via Supabase CLI:

```bash
supabase secrets set \
  RAZORPAY_KEY_ID="rzp_test_..." \
  RAZORPAY_KEY_SECRET="..." \
  RAZORPAY_WEBHOOK_SECRET="..." \
  SENDGRID_API_KEY="..." \
  SENDER_EMAIL="notifications@campusstay.in" \
  SENDER_NAME="CampusStay Staging"
```

---

## 5. Summary Deployment Script

Run the following commands in the project root to deploy all functions according to this security specification:

```bash
# Authenticated Functions (Gateway JWT Verification ENABLED)
supabase functions deploy create-razorpay-order
supabase functions deploy verify-razorpay-payment
supabase functions deploy process-refund
supabase functions deploy owner-bank-onboarding
supabase functions deploy match-roommates
supabase functions deploy send-email
supabase functions deploy suggest-optimal-price

# Public Inbound Webhook (Gateway JWT Verification DISABLED)
supabase functions deploy payment-webhook-receiver --no-verify-jwt
```

