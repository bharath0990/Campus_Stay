-- ============================================================================
-- CAMPUSSTAY: PHASE 2 COMPLETE FINTECH ARCHITECTURE MIGRATION
-- Migration Version: 20261103000002
-- Scope: Full Payment Lifecycle, Invoicing, Webhook Fencing, Refunds, Commissions,
--        Owner Settlements, Double-Entry Financial Ledger, and Reconciliations.
-- Precision Standards: All financial calculations use integer paise (INR) as BIGINT.
-- Security Standards: Zero client trust; RPCs restricted to service_role; immutable ledgers.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. OWNER PAYMENT ACCOUNTS (KYC & Masked Banking Details)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.owner_payment_accounts (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL UNIQUE,
  account_holder_name text NOT NULL,
  bank_name text NOT NULL,
  account_number_masked text NOT NULL, -- e.g. "•••• •••• 1234"
  account_number_hash text NOT NULL,   -- SHA-256 hash for deduplication
  ifsc_code text NOT NULL,
  upi_vpa text,
  razorpay_account_id text UNIQUE,     -- 'acc_xxxx' for Razorpay Route
  onboarding_status text NOT NULL DEFAULT 'Not Started' 
    CHECK (onboarding_status IN (
      'Not Started', 
      'Information Required', 
      'Verification Pending', 
      'Verified', 
      'Rejected', 
      'Payouts Enabled', 
      'Payouts Restricted'
    )),
  rejection_reason text,
  payout_eligibility boolean DEFAULT false,
  verified_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_opa_owner_id ON public.owner_payment_accounts(owner_id);
CREATE INDEX IF NOT EXISTS idx_opa_status ON public.owner_payment_accounts(onboarding_status);

-- ============================================================================
-- 2. RENT INVOICES TABLE (Authoritative Monthly Rent Due Ledger)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.rent_invoices (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  invoice_number text UNIQUE NOT NULL, -- e.g. "INV-202610-A9B2C"
  booking_id uuid REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  billing_month text NOT NULL,          -- e.g. "October 2026"
  billing_period_start date NOT NULL,
  billing_period_end date NOT NULL,
  due_date date NOT NULL,
  base_rent_paise bigint NOT NULL CHECK (base_rent_paise > 0),
  utility_charges_paise bigint DEFAULT 0 CHECK (utility_charges_paise >= 0),
  maintenance_charges_paise bigint DEFAULT 0 CHECK (maintenance_charges_paise >= 0),
  discount_paise bigint DEFAULT 0 CHECK (discount_paise >= 0),
  total_payable_paise bigint NOT NULL CHECK (total_payable_paise > 0),
  amount_paid_paise bigint DEFAULT 0 CHECK (amount_paid_paise >= 0),
  status text NOT NULL DEFAULT 'Issued' 
    CHECK (status IN ('Draft', 'Issued', 'Partially_Paid', 'Paid', 'Overdue', 'Cancelled', 'Reconciliation_Required')),
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  CONSTRAINT uq_booking_billing_month UNIQUE (booking_id, billing_month),
  CONSTRAINT chk_paid_lte_total CHECK (amount_paid_paise <= total_payable_paise)
);

CREATE INDEX IF NOT EXISTS idx_ri_student ON public.rent_invoices(student_id);
CREATE INDEX IF NOT EXISTS idx_ri_owner ON public.rent_invoices(owner_id);
CREATE INDEX IF NOT EXISTS idx_ri_booking ON public.rent_invoices(booking_id);
CREATE INDEX IF NOT EXISTS idx_ri_status ON public.rent_invoices(status);

-- ============================================================================
-- 3. EXTEND PAYMENTS TABLE FOR INTEGER PAISE & INVOICE BINDING
-- ============================================================================
ALTER TABLE public.payments 
  ADD COLUMN IF NOT EXISTS invoice_id uuid REFERENCES public.rent_invoices(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS amount_paise bigint,
  ADD COLUMN IF NOT EXISTS razorpay_order_id text,
  ADD COLUMN IF NOT EXISTS razorpay_signature text,
  ADD COLUMN IF NOT EXISTS failure_reason text,
  ADD COLUMN IF NOT EXISTS captured_at timestamp with time zone,
  ADD COLUMN IF NOT EXISTS idempotency_key text UNIQUE;

-- Backfill amount_paise if null
UPDATE public.payments 
SET amount_paise = (amount * 100)::bigint 
WHERE amount_paise IS NULL AND amount IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_payments_invoice ON public.payments(invoice_id);
CREATE INDEX IF NOT EXISTS idx_payments_order ON public.payments(razorpay_order_id);

-- ============================================================================
-- 4. CHECKOUT ATTEMPTS (Idempotent Time-Limited Balance Reservations)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_checkout_attempts (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  reservation_token uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  booking_id uuid NOT NULL REFERENCES public.bookings(id) ON DELETE RESTRICT,
  invoice_id uuid NOT NULL REFERENCES public.rent_invoices(id) ON DELETE RESTRICT,
  student_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  currency text NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  razorpay_order_id text UNIQUE,
  status text NOT NULL DEFAULT 'initiated' CHECK (
    status IN ('initiated', 'order_created', 'consumed', 'consumed_late', 'expired', 'released', 'failed')
  ),
  expires_at timestamp with time zone NOT NULL,
  consumed_at timestamp with time zone,
  consumed_by_payment_id uuid REFERENCES public.payments(id),
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_pca_booking ON public.payment_checkout_attempts(booking_id, status);
CREATE INDEX IF NOT EXISTS idx_pca_invoice ON public.payment_checkout_attempts(invoice_id, status);
CREATE INDEX IF NOT EXISTS idx_pca_order ON public.payment_checkout_attempts(razorpay_order_id);

-- ============================================================================
-- 5. PAYMENT WEBHOOK EVENTS (Strict Idempotency & Distributed Lease Fencing)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_webhook_events (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  event_id text NOT NULL UNIQUE,
  event_type text NOT NULL,
  lease_token uuid,
  lease_expires_at timestamp with time zone,
  status text NOT NULL DEFAULT 'Received' CHECK (
    status IN ('Received', 'Processing', 'Processed', 'Failed', 'Ignored')
  ),
  payload jsonb NOT NULL,
  attempts integer NOT NULL DEFAULT 0,
  last_error text,
  received_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  processed_at timestamp with time zone
);

CREATE INDEX IF NOT EXISTS idx_pwe_event ON public.payment_webhook_events(event_id);
CREATE INDEX IF NOT EXISTS idx_pwe_lease ON public.payment_webhook_events(status, lease_expires_at);

-- ============================================================================
-- 6. PAYMENT REFUNDS TABLE WITH DISPATCH LEASES
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_refunds (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  idempotency_key text NOT NULL UNIQUE,
  dispatch_lease_token uuid,
  dispatch_lease_expires_at timestamp with time zone,
  payment_id uuid NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
  invoice_id uuid NOT NULL REFERENCES public.rent_invoices(id) ON DELETE RESTRICT,
  student_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  owner_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  refund_amount_paise bigint NOT NULL CHECK (refund_amount_paise > 0),
  currency text NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  reason text NOT NULL,
  status text NOT NULL DEFAULT 'Authorized' CHECK (
    status IN ('Authorized', 'Dispatching', 'Dispatch_Pending_Reconciliation', 'Submitted_To_Provider', 'Completed', 'Failed', 'Rejected')
  ),
  razorpay_refund_id text UNIQUE,
  provider_status text,
  initiated_by uuid REFERENCES public.users(id) ON DELETE RESTRICT,
  failure_reason text,
  dispatch_attempts integer NOT NULL DEFAULT 0,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  completed_at timestamp with time zone
);

CREATE INDEX IF NOT EXISTS idx_pr_payment ON public.payment_refunds(payment_id);
CREATE INDEX IF NOT EXISTS idx_pr_razorpay ON public.payment_refunds(razorpay_refund_id);

-- ============================================================================
-- 7. PLATFORM COMMISSION RULES & RECORDED COMMISSIONS
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.platform_commission_rules (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  rule_name text NOT NULL,
  is_active boolean DEFAULT true,
  commission_type text NOT NULL CHECK (commission_type IN ('percentage', 'fixed')),
  rate numeric(10, 4) NOT NULL DEFAULT 5.0000 CHECK (rate >= 0),
  min_fee_paise bigint DEFAULT 0 CHECK (min_fee_paise >= 0),
  max_fee_paise bigint DEFAULT 0 CHECK (max_fee_paise >= 0),
  priority integer NOT NULL DEFAULT 100,
  valid_from timestamp with time zone NOT NULL DEFAULT timezone('utc'::text, now()),
  valid_until timestamp with time zone,
  created_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- Idempotently ensure columns exist for existing databases (Prevents Error 42703)
ALTER TABLE public.platform_commission_rules 
  ADD COLUMN IF NOT EXISTS priority integer NOT NULL DEFAULT 100,
  ADD COLUMN IF NOT EXISTS valid_from timestamp with time zone NOT NULL DEFAULT timezone('utc'::text, now()),
  ADD COLUMN IF NOT EXISTS valid_until timestamp with time zone;

-- Seed standard marketplace rule if none exists
INSERT INTO public.platform_commission_rules (
  rule_name, is_active, commission_type, rate, min_fee_paise, max_fee_paise, priority, valid_from
)
SELECT 'Standard Marketplace Commission (5%)', true, 'percentage', 5.0000, 50000, 500000, 1, '2026-01-01 00:00:00Z'
WHERE NOT EXISTS (SELECT 1 FROM public.platform_commission_rules WHERE is_active = true);

CREATE TABLE IF NOT EXISTS public.platform_commissions (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  payment_id uuid REFERENCES public.payments(id) ON DELETE RESTRICT NOT NULL UNIQUE,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  rule_id uuid REFERENCES public.platform_commission_rules(id) ON DELETE SET NULL,
  gross_amount_paise bigint NOT NULL CHECK (gross_amount_paise > 0),
  commission_amount_paise bigint NOT NULL CHECK (commission_amount_paise >= 0),
  gst_amount_paise bigint NOT NULL DEFAULT 0 CHECK (gst_amount_paise >= 0),
  net_commission_paise bigint NOT NULL CHECK (net_commission_paise >= 0),
  status text NOT NULL DEFAULT 'Collected' CHECK (status IN ('Collected', 'Refunded', 'Adjusted')),
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_pc_owner ON public.platform_commissions(owner_id);
CREATE INDEX IF NOT EXISTS idx_pc_payment ON public.platform_commissions(payment_id);

-- ============================================================================
-- 8. OWNER SETTLEMENTS & SETTLEMENT ITEMS
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.owner_settlements (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  settlement_number text UNIQUE NOT NULL, -- e.g. "SETTL-2026-9F83D"
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  gross_amount_paise bigint NOT NULL CHECK (gross_amount_paise >= 0),
  commission_amount_paise bigint NOT NULL DEFAULT 0 CHECK (commission_amount_paise >= 0),
  gateway_fee_paise bigint NOT NULL DEFAULT 0 CHECK (gateway_fee_paise >= 0),
  net_payable_paise bigint NOT NULL CHECK (net_payable_paise >= 0),
  status text NOT NULL DEFAULT 'Pending' 
    CHECK (status IN ('Pending', 'Eligible', 'Processing', 'Submitted', 'Paid', 'Failed', 'Reversed', 'Reconciliation_Required')),
  settlement_method text NOT NULL DEFAULT 'Razorpay Route' 
    CHECK (settlement_method IN ('Razorpay Route', 'RazorpayX', 'Direct Bank Transfer')),
  provider_transfer_id text UNIQUE,
  bank_utr text,
  failure_reason text,
  initiated_at timestamp with time zone,
  settled_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_os_owner ON public.owner_settlements(owner_id);
CREATE INDEX IF NOT EXISTS idx_os_status ON public.owner_settlements(status);

CREATE TABLE IF NOT EXISTS public.owner_settlement_items (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  settlement_id uuid REFERENCES public.owner_settlements(id) ON DELETE CASCADE NOT NULL,
  payment_id uuid REFERENCES public.payments(id) ON DELETE RESTRICT NOT NULL,
  invoice_id uuid REFERENCES public.rent_invoices(id) ON DELETE RESTRICT NOT NULL,
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  commission_paise bigint NOT NULL DEFAULT 0,
  net_paise bigint NOT NULL,
  item_type text NOT NULL DEFAULT 'rent_collection' CHECK (item_type IN ('rent_collection', 'refund_clawback', 'adjustment')),
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  CONSTRAINT uq_settlement_payment_item UNIQUE (settlement_id, payment_id, item_type)
);

CREATE INDEX IF NOT EXISTS idx_osi_settlement ON public.owner_settlement_items(settlement_id);

-- Clawback adjustments for post-settlement refunds
CREATE TABLE IF NOT EXISTS public.owner_settlement_adjustments (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  settlement_id uuid REFERENCES public.owner_settlements(id) ON DELETE RESTRICT NOT NULL,
  refund_id uuid REFERENCES public.payment_refunds(id) ON DELETE RESTRICT NOT NULL,
  owner_id uuid REFERENCES public.users(id) ON DELETE RESTRICT NOT NULL,
  adjustment_type text NOT NULL CHECK (adjustment_type IN ('deduction', 'clawback_debt')),
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  status text NOT NULL DEFAULT 'applied' CHECK (status IN ('applied', 'recovered', 'written_off')),
  notes text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  CONSTRAINT uq_settlement_refund_adjustment UNIQUE (settlement_id, refund_id, adjustment_type)
);

-- ============================================================================
-- 9. DOUBLE-ENTRY FINANCIAL LEDGER (Immutable, Append-Only)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.financial_ledger_entries (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  entry_number bigserial,
  transaction_id uuid NOT NULL,
  transaction_type text NOT NULL CHECK (
    transaction_type IN ('payment', 'refund', 'commission', 'settlement', 'reconciliation_adjustment')
  ),
  debit_account text NOT NULL,
  credit_account text NOT NULL,
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  currency text NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  reference_table text NOT NULL,
  reference_id uuid NOT NULL,
  description text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_fle_transaction ON public.financial_ledger_entries(transaction_id);
CREATE INDEX IF NOT EXISTS idx_fle_accounts ON public.financial_ledger_entries(debit_account, credit_account);
CREATE INDEX IF NOT EXISTS idx_fle_created ON public.financial_ledger_entries(created_at);

-- ============================================================================
-- 10. RECONCILIATION QUEUES & AUDIT LOGS
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_reconciliation_jobs (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  job_type text NOT NULL,
  reference_id text NOT NULL,
  status text NOT NULL DEFAULT 'Pending' CHECK (status IN ('Pending', 'Processing', 'Resolved', 'Manual_Intervention_Required')),
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  attempts integer NOT NULL DEFAULT 0,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  resolved_at timestamp with time zone
);

CREATE TABLE IF NOT EXISTS public.refund_reconciliation_jobs (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  refund_id uuid NOT NULL REFERENCES public.payment_refunds(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'Pending' CHECK (status IN ('Pending', 'Processing', 'Resolved', 'Manual_Intervention_Required')),
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  attempts integer NOT NULL DEFAULT 0,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  resolved_at timestamp with time zone
);

CREATE TABLE IF NOT EXISTS public.payment_audit_logs (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  entity_name text NOT NULL,
  entity_id uuid NOT NULL,
  action text NOT NULL,
  actor_id uuid REFERENCES public.users(id) ON DELETE SET NULL,
  actor_role text NOT NULL,
  previous_state jsonb,
  new_state jsonb,
  ip_address text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_pal_entity ON public.payment_audit_logs(entity_name, entity_id);

-- ============================================================================
-- 11. RPC: CREATE PAYMENT CHECKOUT RESERVATION
-- ============================================================================
CREATE OR REPLACE FUNCTION public.create_payment_checkout_reservation(
  p_booking_id uuid,
  p_invoice_id uuid,
  p_student_id uuid,
  p_amount_paise bigint,
  p_ttl_seconds integer DEFAULT 900
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice record;
  v_outstanding_paise bigint;
  v_existing_reserved_paise bigint := 0;
  v_attempt_id uuid;
  v_token uuid;
  v_expires_at timestamptz;
BEGIN
  -- 1. Lock invoice FOR UPDATE
  SELECT * INTO v_invoice 
  FROM public.rent_invoices 
  WHERE id = p_invoice_id FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invoice not found');
  END IF;

  IF v_invoice.student_id <> p_student_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invoice does not belong to requesting student');
  END IF;

  IF v_invoice.booking_id <> p_booking_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invoice booking mismatch');
  END IF;

  IF v_invoice.status = 'Paid' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invoice is already settled in full');
  END IF;

  v_outstanding_paise := v_invoice.total_payable_paise - v_invoice.amount_paid_paise;
  IF v_outstanding_paise <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'No balance due on invoice');
  END IF;

  -- 2. Clean up expired attempts for this invoice
  UPDATE public.payment_checkout_attempts
  SET status = 'expired', updated_at = timezone('utc'::text, now())
  WHERE invoice_id = p_invoice_id 
    AND status IN ('initiated', 'order_created') 
    AND expires_at < timezone('utc'::text, now());

  -- 3. Calculate concurrent active reserved amounts
  SELECT coalesce(sum(amount_paise), 0) INTO v_existing_reserved_paise
  FROM public.payment_checkout_attempts
  WHERE invoice_id = p_invoice_id
    AND status IN ('initiated', 'order_created')
    AND expires_at >= timezone('utc'::text, now());

  IF (v_existing_reserved_paise + p_amount_paise) > v_outstanding_paise THEN
    -- If amount is exactly equal to outstanding, expire prior attempts to allow single active flow
    IF p_amount_paise = v_outstanding_paise THEN
      UPDATE public.payment_checkout_attempts
      SET status = 'released', updated_at = timezone('utc'::text, now())
      WHERE invoice_id = p_invoice_id 
        AND status IN ('initiated', 'order_created');
    ELSE
      RETURN jsonb_build_object(
        'success', false, 
        'error', 'Requested amount exceeds unreserved invoice balance'
      );
    END IF;
  END IF;

  -- 4. Insert new reservation attempt
  v_token := gen_random_uuid();
  v_expires_at := timezone('utc'::text, now()) + (p_ttl_seconds || ' seconds')::interval;

  INSERT INTO public.payment_checkout_attempts (
    reservation_token,
    booking_id,
    invoice_id,
    student_id,
    amount_paise,
    currency,
    status,
    expires_at
  ) VALUES (
    v_token,
    p_booking_id,
    p_invoice_id,
    p_student_id,
    p_amount_paise,
    'INR',
    'initiated',
    v_expires_at
  )
  RETURNING id INTO v_attempt_id;

  RETURN jsonb_build_object(
    'success', true,
    'attempt_id', v_attempt_id,
    'reservation_token', v_token,
    'amount_paise', p_amount_paise,
    'expires_at', v_expires_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_payment_checkout_reservation FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_payment_checkout_reservation TO service_role;

-- ============================================================================
-- 12. RPC: ATTACH RAZORPAY ORDER TO CHECKOUT RESERVATION
-- ============================================================================
CREATE OR REPLACE FUNCTION public.attach_order_to_checkout_reservation(
  p_attempt_id uuid,
  p_reservation_token uuid,
  p_razorpay_order_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_attempt record;
BEGIN
  SELECT * INTO v_attempt 
  FROM public.payment_checkout_attempts
  WHERE id = p_attempt_id FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Checkout attempt not found');
  END IF;

  IF v_attempt.reservation_token <> p_reservation_token THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invalid reservation token');
  END IF;

  IF v_attempt.status <> 'initiated' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Attempt status is not initiated: ' || v_attempt.status);
  END IF;

  UPDATE public.payment_checkout_attempts
  SET razorpay_order_id = p_razorpay_order_id,
      status = 'order_created',
      updated_at = timezone('utc'::text, now())
  WHERE id = p_attempt_id;

  RETURN jsonb_build_object('success', true, 'order_id', p_razorpay_order_id);
END;
$$;

REVOKE ALL ON FUNCTION public.attach_order_to_checkout_reservation FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.attach_order_to_checkout_reservation TO service_role;

-- ============================================================================
-- 13. MASTER RPC: RECORD VERIFIED RENT PAYMENT (ATOMIC FINANCIAL CERTIFICATION)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.record_verified_rent_payment(
  p_attempt_id uuid DEFAULT NULL,
  p_reservation_token uuid DEFAULT NULL,
  p_booking_id uuid DEFAULT NULL,
  p_invoice_id uuid DEFAULT NULL,
  p_student_id uuid DEFAULT NULL,
  p_amount_paise bigint DEFAULT NULL,
  p_currency text DEFAULT 'INR',
  p_razorpay_payment_id text DEFAULT NULL,
  p_razorpay_order_id text DEFAULT NULL,
  p_razorpay_signature text DEFAULT NULL,
  p_merchant_key_id text DEFAULT NULL,
  p_provider_payment_status text DEFAULT 'captured',
  p_method text DEFAULT 'Razorpay Gateway'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_booking record;
  v_invoice record;
  v_attempt record;
  v_rule record;
  v_payment_id uuid;
  v_settlement_id uuid;
  v_settlement_number text;
  v_commission_paise bigint := 0;
  v_net_payable_paise bigint := 0;
  v_new_amount_paid_paise bigint := 0;
  v_new_invoice_status text;
  v_booking_activated boolean := false;
  v_receipt_text text;
  v_attempt_status text := 'consumed';
BEGIN
  -- Security Gate: caller must be service_role or admin
  IF NOT public.is_admin() AND (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Security Policy Violation: record_verified_rent_payment is restricted to service_role';
  END IF;

  -- Mandatory field checks
  IF p_booking_id IS NULL OR p_student_id IS NULL OR p_amount_paise IS NULL OR p_razorpay_payment_id IS NULL THEN
    RAISE EXCEPTION 'Missing mandatory payment certification parameters';
  END IF;

  IF coalesce(p_currency, 'INR') <> 'INR' THEN
    RAISE EXCEPTION 'Unsupported payment currency: %', p_currency;
  END IF;

  -- 1. Idempotency Check: Payment already recorded?
  SELECT id INTO v_payment_id FROM public.payments WHERE razorpay_id = p_razorpay_payment_id;
  IF v_payment_id IS NOT NULL THEN
    RETURN jsonb_build_object(
      'success', true,
      'idempotent', true,
      'payment_id', v_payment_id,
      'message', 'Payment already certified and recorded'
    );
  END IF;

  -- 2. Lock & Validate Booking
  SELECT * INTO v_booking FROM public.bookings WHERE id = p_booking_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Booking not found for ID: %', p_booking_id;
  END IF;

  -- 3. Lock & Validate Invoice
  IF p_invoice_id IS NOT NULL THEN
    SELECT * INTO v_invoice FROM public.rent_invoices WHERE id = p_invoice_id FOR UPDATE;
  ELSE
    SELECT * INTO v_invoice FROM public.rent_invoices 
    WHERE booking_id = p_booking_id AND status <> 'Paid'
    ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
  END IF;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No open invoice found for booking %', p_booking_id;
  END IF;

  -- 4. Validate or Lock Checkout Attempt
  IF p_attempt_id IS NOT NULL THEN
    SELECT * INTO v_attempt FROM public.payment_checkout_attempts WHERE id = p_attempt_id FOR UPDATE;
    IF FOUND THEN
      IF p_reservation_token IS NOT NULL AND v_attempt.reservation_token <> p_reservation_token THEN
        RAISE EXCEPTION 'Reservation token mismatch';
      END IF;

      -- Check late capture
      IF v_attempt.expires_at < timezone('utc'::text, now()) THEN
        v_attempt_status := 'consumed_late';
        -- Insert durable reconciliation job for tracking
        INSERT INTO public.payment_reconciliation_jobs (job_type, reference_id, details)
        VALUES ('LATE_CAPTURE_CONSUMED', p_razorpay_payment_id, jsonb_build_object(
          'attempt_id', p_attempt_id,
          'amount_paise', p_amount_paise,
          'captured_at', timezone('utc'::text, now())
        ));
      END IF;
    END IF;
  END IF;

  -- 5. Calculate Commission
  SELECT * INTO v_rule FROM public.platform_commission_rules 
  WHERE is_active = true 
    AND valid_from <= timezone('utc'::text, now())
    AND (valid_until IS NULL OR valid_until >= timezone('utc'::text, now()))
  ORDER BY priority ASC, created_at DESC LIMIT 1;

  IF FOUND THEN
    IF v_rule.commission_type = 'percentage' THEN
      v_commission_paise := ROUND((p_amount_paise * v_rule.rate) / 100.0);
      IF v_rule.max_fee_paise > 0 AND v_commission_paise > v_rule.max_fee_paise THEN
        v_commission_paise := v_rule.max_fee_paise;
      END IF;
      IF v_rule.min_fee_paise > 0 AND v_commission_paise < v_rule.min_fee_paise THEN
        v_commission_paise := v_rule.min_fee_paise;
      END IF;
    ELSIF v_rule.commission_type = 'fixed' THEN
      v_commission_paise := (v_rule.rate * 100)::bigint;
    END IF;
  END IF;

  v_net_payable_paise := p_amount_paise - v_commission_paise;
  IF v_net_payable_paise < 0 THEN
    v_net_payable_paise := p_amount_paise;
    v_commission_paise := 0;
  END IF;

  v_receipt_text := 'Verified Rent Receipt: ' || p_razorpay_payment_id;

  -- 6. Insert Certified Payment Record
  INSERT INTO public.payments (
    booking_id,
    invoice_id,
    student_id,
    amount,
    amount_paise,
    currency,
    method,
    status,
    razorpay_id,
    razorpay_order_id,
    razorpay_signature,
    receipt,
    captured_at,
    idempotency_key
  ) VALUES (
    p_booking_id,
    v_invoice.id,
    p_student_id,
    ROUND(p_amount_paise / 100)::integer,
    p_amount_paise,
    'INR',
    p_method,
    'Successful',
    p_razorpay_payment_id,
    p_razorpay_order_id,
    p_razorpay_signature,
    v_receipt_text,
    timezone('utc'::text, now()),
    'PAY_' || p_razorpay_payment_id
  )
  RETURNING id INTO v_payment_id;

  -- 7. Update Checkout Attempt if linked
  IF v_attempt.id IS NOT NULL THEN
    UPDATE public.payment_checkout_attempts
    SET status = v_attempt_status,
        consumed_at = timezone('utc'::text, now()),
        consumed_by_payment_id = v_payment_id,
        updated_at = timezone('utc'::text, now())
    WHERE id = v_attempt.id;
  END IF;

  -- 8. Update Invoice Balance & Status
  v_new_amount_paid_paise := v_invoice.amount_paid_paise + p_amount_paise;
  IF v_new_amount_paid_paise >= v_invoice.total_payable_paise THEN
    v_new_invoice_status := 'Paid';
  ELSE
    v_new_invoice_status := 'Partially_Paid';
  END IF;

  UPDATE public.rent_invoices
  SET amount_paid_paise = v_new_amount_paid_paise,
      status = v_new_invoice_status,
      updated_at = timezone('utc'::text, now())
  WHERE id = v_invoice.id;

  -- 9. Post Double-Entry Financial Ledger Entries
  -- Entry 1: Student payment collected
  INSERT INTO public.financial_ledger_entries (
    transaction_id, transaction_type, debit_account, credit_account, amount_paise, currency, reference_table, reference_id, description
  ) VALUES (
    v_payment_id, 'payment', 'gateway_clearing', 'accounts_receivable_rent', p_amount_paise, 'INR', 'payments', v_payment_id,
    'Verified rent payment received via ' || p_method
  );

  -- Entry 2: Platform commission allocation
  IF v_commission_paise > 0 THEN
    INSERT INTO public.financial_ledger_entries (
      transaction_id, transaction_type, debit_account, credit_account, amount_paise, currency, reference_table, reference_id, description
    ) VALUES (
      v_payment_id, 'commission', 'owner_payable_pool', 'platform_revenue_commission', v_commission_paise, 'INR', 'payments', v_payment_id,
      'Platform commission allocated for payment ' || p_razorpay_payment_id
    );

    -- Record in platform_commissions
    INSERT INTO public.platform_commissions (
      payment_id, owner_id, rule_id, gross_amount_paise, commission_amount_paise, net_commission_paise, status
    ) VALUES (
      v_payment_id, v_booking.owner_id, v_rule.id, p_amount_paise, v_commission_paise, v_commission_paise, 'Collected'
    );
  END IF;

  -- Entry 3: Owner payable pool allocation
  INSERT INTO public.financial_ledger_entries (
    transaction_id, transaction_type, debit_account, credit_account, amount_paise, currency, reference_table, reference_id, description
  ) VALUES (
    v_payment_id, 'settlement', 'gateway_clearing', 'owner_payable_pool', v_net_payable_paise, 'INR', 'payments', v_payment_id,
    'Net rent payable allocated to owner ' || v_booking.owner_id
  );

  -- 10. Generate Owner Settlement & Settlement Item
  v_settlement_number := 'SETTL-' || to_char(now(), 'YYYYMM') || '-' || substr(gen_random_uuid()::text, 1, 6);
  INSERT INTO public.owner_settlements (
    settlement_number, owner_id, gross_amount_paise, commission_amount_paise, gateway_fee_paise, net_payable_paise, status
  ) VALUES (
    v_settlement_number, v_booking.owner_id, p_amount_paise, v_commission_paise, 0, v_net_payable_paise, 'Pending'
  )
  RETURNING id INTO v_settlement_id;

  INSERT INTO public.owner_settlement_items (
    settlement_id, payment_id, invoice_id, amount_paise, commission_paise, net_paise, item_type
  ) VALUES (
    v_settlement_id, v_payment_id, v_invoice.id, p_amount_paise, v_commission_paise, v_net_payable_paise, 'rent_collection'
  );

  -- 11. Conditional Booking Activation
  -- If invoice is fully paid and booking status is 'Confirmed', transition to 'Active'
  IF v_new_invoice_status = 'Paid' AND v_booking.status = 'Confirmed' THEN
    UPDATE public.bookings
    SET status = 'Active'
    WHERE id = v_booking.id;
    v_booking_activated := true;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'payment_id', v_payment_id,
    'invoice_id', v_invoice.id,
    'applied_paise', p_amount_paise,
    'amount_paid_paise', v_new_amount_paid_paise,
    'invoice_status', v_new_invoice_status,
    'settlement_id', v_settlement_id,
    'booking_activated', v_booking_activated
  );
END;
$$;

REVOKE ALL ON FUNCTION public.record_verified_rent_payment FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_verified_rent_payment TO service_role;

-- ============================================================================
-- 14. RPC: CLAIM & COMPLETE WEBHOOK LEASES (Distributed Fencing)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.claim_webhook_event_lease(
  p_event_id text,
  p_event_type text,
  p_payload jsonb,
  p_lease_duration_seconds integer DEFAULT 60
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_event record;
  v_lease_token uuid;
  v_expires_at timestamptz;
BEGIN
  v_expires_at := timezone('utc'::text, now()) + (p_lease_duration_seconds || ' seconds')::interval;
  v_lease_token := gen_random_uuid();

  SELECT * INTO v_event FROM public.payment_webhook_events WHERE event_id = p_event_id FOR UPDATE;

  IF NOT FOUND THEN
    INSERT INTO public.payment_webhook_events (
      event_id, event_type, payload, status, lease_token, lease_expires_at, attempts
    ) VALUES (
      p_event_id, p_event_type, p_payload, 'Processing', v_lease_token, v_expires_at, 1
    );

    RETURN jsonb_build_object('action', 'PROCESS', 'lease_token', v_lease_token);
  END IF;

  -- Event exists: check status
  IF v_event.status = 'Processed' THEN
    RETURN jsonb_build_object('action', 'IGNORE', 'reason', 'ALREADY_PROCESSED');
  END IF;

  IF v_event.status = 'Processing' AND v_event.lease_expires_at >= timezone('utc'::text, now()) THEN
    RETURN jsonb_build_object('action', 'IGNORE', 'reason', 'ACTIVE_ON_ANOTHER_WORKER');
  END IF;

  -- Retryable or expired lease
  UPDATE public.payment_webhook_events
  SET status = 'Processing',
      lease_token = v_lease_token,
      lease_expires_at = v_expires_at,
      attempts = attempts + 1
  WHERE id = v_event.id;

  RETURN jsonb_build_object('action', 'PROCESS', 'lease_token', v_lease_token);
END;
$$;

REVOKE ALL ON FUNCTION public.claim_webhook_event_lease FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_webhook_event_lease TO service_role;

CREATE OR REPLACE FUNCTION public.complete_webhook_event_lease(
  p_event_id text,
  p_lease_token uuid,
  p_status text,
  p_error text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.payment_webhook_events
  SET status = p_status,
      last_error = p_error,
      processed_at = CASE WHEN p_status = 'Processed' THEN timezone('utc'::text, now()) ELSE processed_at END,
      lease_token = NULL,
      lease_expires_at = NULL
  WHERE event_id = p_event_id 
    AND (lease_token = p_lease_token OR lease_token IS NULL);

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.complete_webhook_event_lease FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_webhook_event_lease TO service_role;

-- ============================================================================
-- 15. REFUND RPCs: REQUEST, CLAIM, AND CONFIRM REFUNDS
-- ============================================================================
CREATE OR REPLACE FUNCTION public.request_payment_refund(
  p_idempotency_key text,
  p_payment_id uuid,
  p_refund_amount_paise bigint,
  p_reason text,
  p_admin_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment record;
  v_booking record;
  v_existing_refund record;
  v_cumulative_refunded_paise bigint := 0;
  v_available_refundable_paise bigint := 0;
  v_refund_id uuid;
BEGIN
  -- 1. Check idempotency
  SELECT * INTO v_existing_refund FROM public.payment_refunds WHERE idempotency_key = p_idempotency_key;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'success', true,
      'idempotent', true,
      'refund_id', v_existing_refund.id,
      'status', v_existing_refund.status
    );
  END IF;

  -- 2. Lock & Validate Payment
  SELECT * INTO v_payment FROM public.payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Payment not found');
  END IF;

  IF v_payment.status NOT IN ('Successful', 'Partially_Refunded') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Payment is not in a refundable state: ' || v_payment.status);
  END IF;

  -- 3. Calculate cumulative active/completed refunds
  SELECT coalesce(sum(refund_amount_paise), 0) INTO v_cumulative_refunded_paise
  FROM public.payment_refunds
  WHERE payment_id = p_payment_id
    AND status IN ('Authorized', 'Dispatching', 'Submitted_To_Provider', 'Completed');

  v_available_refundable_paise := v_payment.amount_paise - v_cumulative_refunded_paise;
  IF p_refund_amount_paise > v_available_refundable_paise THEN
    RETURN jsonb_build_object(
      'success', false, 
      'error', 'Requested refund exceeds refundable balance. Available: ' || v_available_refundable_paise || ' paise'
    );
  END IF;

  SELECT * INTO v_booking FROM public.bookings WHERE id = v_payment.booking_id;

  -- 4. Insert Authorized Refund Record
  INSERT INTO public.payment_refunds (
    idempotency_key,
    payment_id,
    invoice_id,
    student_id,
    owner_id,
    refund_amount_paise,
    currency,
    reason,
    status,
    initiated_by
  ) VALUES (
    p_idempotency_key,
    p_payment_id,
    v_payment.invoice_id,
    v_payment.student_id,
    v_booking.owner_id,
    p_refund_amount_paise,
    'INR',
    p_reason,
    'Authorized',
    p_admin_user_id
  )
  RETURNING id INTO v_refund_id;

  RETURN jsonb_build_object('success', true, 'refund_id', v_refund_id, 'amount_paise', p_refund_amount_paise);
END;
$$;

REVOKE ALL ON FUNCTION public.request_payment_refund FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.request_payment_refund TO service_role;

CREATE OR REPLACE FUNCTION public.claim_refund_for_provider_dispatch(
  p_refund_id uuid,
  p_lease_seconds integer DEFAULT 60
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_refund record;
  v_lease_token uuid;
  v_expires_at timestamptz;
BEGIN
  SELECT * INTO v_refund FROM public.payment_refunds WHERE id = p_refund_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'reason', 'NOT_FOUND');
  END IF;

  IF v_refund.status = 'Dispatch_Pending_Reconciliation' THEN
    RETURN jsonb_build_object('success', false, 'reason', 'PENDING_RECONCILIATION_REQUIRED');
  END IF;

  IF v_refund.status NOT IN ('Authorized', 'Dispatching') THEN
    RETURN jsonb_build_object('success', false, 'reason', 'INVALID_STATUS', 'status', v_refund.status);
  END IF;

  IF v_refund.status = 'Dispatching' AND v_refund.dispatch_lease_expires_at >= timezone('utc'::text, now()) THEN
    RETURN jsonb_build_object('success', false, 'reason', 'CONCURRENT_WORKER_ACTIVE');
  END IF;

  v_lease_token := gen_random_uuid();
  v_expires_at := timezone('utc'::text, now()) + (p_lease_seconds || ' seconds')::interval;

  UPDATE public.payment_refunds
  SET status = 'Dispatching',
      dispatch_lease_token = v_lease_token,
      dispatch_lease_expires_at = v_expires_at,
      dispatch_attempts = dispatch_attempts + 1,
      updated_at = timezone('utc'::text, now())
  WHERE id = p_refund_id;

  RETURN jsonb_build_object('success', true, 'lease_token', v_lease_token);
END;
$$;

REVOKE ALL ON FUNCTION public.claim_refund_for_provider_dispatch FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_refund_for_provider_dispatch TO service_role;

CREATE OR REPLACE FUNCTION public.mark_refund_submitted_to_provider(
  p_refund_id uuid,
  p_lease_token uuid,
  p_razorpay_refund_id text,
  p_provider_status text DEFAULT 'processed'
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.payment_refunds
  SET status = 'Submitted_To_Provider',
      razorpay_refund_id = p_razorpay_refund_id,
      provider_status = p_provider_status,
      dispatch_lease_token = NULL,
      dispatch_lease_expires_at = NULL,
      updated_at = timezone('utc'::text, now())
  WHERE id = p_refund_id;
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_refund_submitted_to_provider FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_refund_submitted_to_provider TO service_role;

CREATE OR REPLACE FUNCTION public.mark_refund_dispatch_uncertain(
  p_refund_id uuid,
  p_lease_token uuid,
  p_error_description text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.payment_refunds
  SET status = 'Dispatch_Pending_Reconciliation',
      failure_reason = p_error_description,
      dispatch_lease_token = NULL,
      dispatch_lease_expires_at = NULL,
      updated_at = timezone('utc'::text, now())
  WHERE id = p_refund_id;

  INSERT INTO public.refund_reconciliation_jobs (refund_id, details)
  VALUES (p_refund_id, jsonb_build_object('error', p_error_description));

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_refund_dispatch_uncertain FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_refund_dispatch_uncertain TO service_role;

-- Master RPC: Record Confirmed Payment Refund
CREATE OR REPLACE FUNCTION public.record_confirmed_payment_refund(
  p_razorpay_refund_id text,
  p_razorpay_payment_id text,
  p_refund_amount_paise bigint,
  p_currency text DEFAULT 'INR',
  p_provider_status text DEFAULT 'processed',
  p_matching_refund_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_refund record;
  v_payment record;
  v_invoice record;
  v_settlement record;
  v_new_amount_paid_paise bigint := 0;
  v_total_refunded_paise bigint := 0;
BEGIN
  IF NOT public.is_admin() AND (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Security Policy Violation: record_confirmed_payment_refund is restricted to service_role';
  END IF;

  -- 1. Find or lock refund record
  IF p_matching_refund_id IS NOT NULL THEN
    SELECT * INTO v_refund FROM public.payment_refunds WHERE id = p_matching_refund_id FOR UPDATE;
  ELSE
    SELECT * INTO v_refund FROM public.payment_refunds WHERE razorpay_refund_id = p_razorpay_refund_id FOR UPDATE;
  END IF;

  IF NOT FOUND THEN
    -- Find by payment_id
    SELECT * INTO v_payment FROM public.payments WHERE razorpay_id = p_razorpay_payment_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Cannot reconcile refund: payment % not found', p_razorpay_payment_id;
    END IF;

    -- Autonomous refund from gateway
    INSERT INTO public.payment_refunds (
      idempotency_key, payment_id, invoice_id, student_id, owner_id, refund_amount_paise, currency, reason, status, razorpay_refund_id, provider_status
    ) VALUES (
      'AUTO_' || p_razorpay_refund_id, v_payment.id, v_payment.invoice_id, v_payment.student_id,
      (SELECT owner_id FROM public.bookings WHERE id = v_payment.booking_id),
      p_refund_amount_paise, 'INR', 'Gateway webhook confirmed refund', 'Completed', p_razorpay_refund_id, p_provider_status
    )
    RETURNING * INTO v_refund;
  ELSE
    SELECT * INTO v_payment FROM public.payments WHERE id = v_refund.payment_id FOR UPDATE;
  END IF;

  IF v_refund.status = 'Completed' THEN
    RETURN jsonb_build_object('success', true, 'idempotent', true, 'refund_id', v_refund.id);
  END IF;

  -- 2. Mark Refund Completed
  UPDATE public.payment_refunds
  SET status = 'Completed',
      razorpay_refund_id = coalesce(razorpay_refund_id, p_razorpay_refund_id),
      provider_status = p_provider_status,
      completed_at = timezone('utc'::text, now()),
      updated_at = timezone('utc'::text, now())
  WHERE id = v_refund.id;

  -- 3. Calculate total completed refunds on this payment
  SELECT coalesce(sum(refund_amount_paise), 0) INTO v_total_refunded_paise
  FROM public.payment_refunds
  WHERE payment_id = v_payment.id AND status = 'Completed';

  -- Update payment status
  IF v_total_refunded_paise >= v_payment.amount_paise THEN
    UPDATE public.payments SET status = 'Refunded' WHERE id = v_payment.id;
  ELSE
    UPDATE public.payments SET status = 'Partially_Refunded' WHERE id = v_payment.id;
  END IF;

  -- 4. Adjust Invoice Balance
  IF v_payment.invoice_id IS NOT NULL THEN
    SELECT * INTO v_invoice FROM public.rent_invoices WHERE id = v_payment.invoice_id FOR UPDATE;
    IF FOUND THEN
      v_new_amount_paid_paise := GREATEST(0, v_invoice.amount_paid_paise - p_refund_amount_paise);
      UPDATE public.rent_invoices
      SET amount_paid_paise = v_new_amount_paid_paise,
          status = CASE WHEN v_new_amount_paid_paise = 0 THEN 'Issued' ELSE 'Partially_Paid' END,
          updated_at = timezone('utc'::text, now())
      WHERE id = v_invoice.id;
    END IF;
  END IF;

  -- 5. Post Double-Entry Ledger Entries
  INSERT INTO public.financial_ledger_entries (
    transaction_id, transaction_type, debit_account, credit_account, amount_paise, currency, reference_table, reference_id, description
  ) VALUES (
    v_refund.id, 'refund', 'accounts_receivable_rent', 'gateway_clearing', p_refund_amount_paise, 'INR', 'payment_refunds', v_refund.id,
    'Confirmed refund dispatched to student for payment ' || v_payment.razorpay_id
  );

  -- 6. Owner Settlement Adjustment / Clawback
  SELECT os.* INTO v_settlement
  FROM public.owner_settlements os
  JOIN public.owner_settlement_items osi ON osi.settlement_id = os.id
  WHERE osi.payment_id = v_payment.id
  LIMIT 1 FOR UPDATE;

  IF FOUND THEN
    IF v_settlement.status = 'Paid' THEN
      -- Already paid out: record clawback debt against owner
      INSERT INTO public.owner_settlement_adjustments (
        settlement_id, refund_id, owner_id, adjustment_type, amount_paise, status, notes
      ) VALUES (
        v_settlement.id, v_refund.id, v_refund.owner_id, 'clawback_debt', p_refund_amount_paise, 'applied',
        'Post-payout refund deduction recorded against future owner settlements'
      ) ON CONFLICT DO NOTHING;
    ELSE
      -- Still pending: deduct net payable directly
      UPDATE public.owner_settlements
      SET gross_amount_paise = GREATEST(0, gross_amount_paise - p_refund_amount_paise),
          net_payable_paise = GREATEST(0, net_payable_paise - p_refund_amount_paise),
          updated_at = timezone('utc'::text, now())
      WHERE id = v_settlement.id;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'refund_id', v_refund.id,
    'amount_paise', p_refund_amount_paise,
    'payment_id', v_payment.id
  );
END;
$$;

REVOKE ALL ON FUNCTION public.record_confirmed_payment_refund FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_confirmed_payment_refund TO service_role;

-- ============================================================================
-- 16. ROW LEVEL SECURITY (RLS) POLICIES ON ALL FINTECH TABLES
-- ============================================================================

ALTER TABLE public.owner_payment_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rent_invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_checkout_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_webhook_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_refunds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_commission_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_commissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_settlements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_settlement_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_settlement_adjustments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.financial_ledger_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_reconciliation_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.refund_reconciliation_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_audit_logs ENABLE ROW LEVEL SECURITY;

-- 16.1 owner_payment_accounts
DROP POLICY IF EXISTS "Owners can view own payment account" ON public.owner_payment_accounts;
CREATE POLICY "Owners can view own payment account"
  ON public.owner_payment_accounts FOR SELECT
  USING (auth.uid() = owner_id OR public.is_admin());

-- 16.2 rent_invoices
DROP POLICY IF EXISTS "Students and owners can view their own rent invoices" ON public.rent_invoices;
CREATE POLICY "Students and owners can view their own rent invoices"
  ON public.rent_invoices FOR SELECT
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());

-- 16.3 payment_checkout_attempts
DROP POLICY IF EXISTS "Students can view own checkout attempts" ON public.payment_checkout_attempts;
CREATE POLICY "Students can view own checkout attempts"
  ON public.payment_checkout_attempts FOR SELECT
  USING (auth.uid() = student_id OR public.is_admin());

-- 16.4 payment_refunds
DROP POLICY IF EXISTS "Students, owners and admins can view refunds" ON public.payment_refunds;
CREATE POLICY "Students, owners and admins can view refunds"
  ON public.payment_refunds FOR SELECT
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());

-- 16.5 platform_commission_rules
DROP POLICY IF EXISTS "Commission rules are viewable by authenticated users" ON public.platform_commission_rules;
CREATE POLICY "Commission rules are viewable by authenticated users"
  ON public.platform_commission_rules FOR SELECT
  USING (auth.role() = 'authenticated');

-- 16.6 platform_commissions
DROP POLICY IF EXISTS "Owners can view their platform commissions" ON public.platform_commissions;
CREATE POLICY "Owners can view their platform commissions"
  ON public.platform_commissions FOR SELECT
  USING (auth.uid() = owner_id OR public.is_admin());

-- 16.7 owner_settlements & items
DROP POLICY IF EXISTS "Owners can view their own settlements" ON public.owner_settlements;
CREATE POLICY "Owners can view their own settlements"
  ON public.owner_settlements FOR SELECT
  USING (auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Owners can view their own settlement items" ON public.owner_settlement_items;
CREATE POLICY "Owners can view their own settlement items"
  ON public.owner_settlement_items FOR SELECT
  USING (
    EXISTS (SELECT 1 FROM public.owner_settlements os WHERE os.id = settlement_id AND os.owner_id = auth.uid())
    OR public.is_admin()
  );

-- 16.8 financial_ledger_entries (Strictly Admin / Service Role)
DROP POLICY IF EXISTS "Ledger entries viewable only by admins" ON public.financial_ledger_entries;
CREATE POLICY "Ledger entries viewable only by admins"
  ON public.financial_ledger_entries FOR SELECT
  USING (public.is_admin());

-- 16.9 payment_webhook_events & reconciliation jobs (Admin only)
DROP POLICY IF EXISTS "Webhook events viewable only by admins" ON public.payment_webhook_events;
CREATE POLICY "Webhook events viewable only by admins"
  ON public.payment_webhook_events FOR SELECT
  USING (public.is_admin());

DROP POLICY IF EXISTS "Reconciliation jobs viewable only by admins" ON public.payment_reconciliation_jobs;
CREATE POLICY "Reconciliation jobs viewable only by admins"
  ON public.payment_reconciliation_jobs FOR SELECT
  USING (public.is_admin());

-- Grant privileges
GRANT SELECT ON public.owner_payment_accounts TO authenticated;
GRANT SELECT ON public.rent_invoices TO authenticated;
GRANT SELECT ON public.payment_checkout_attempts TO authenticated;
GRANT SELECT ON public.payment_refunds TO authenticated;
GRANT SELECT ON public.platform_commission_rules TO authenticated;
GRANT SELECT ON public.platform_commissions TO authenticated;
GRANT SELECT ON public.owner_settlements TO authenticated;
GRANT SELECT ON public.owner_settlement_items TO authenticated;
GRANT SELECT ON public.financial_ledger_entries TO authenticated;

