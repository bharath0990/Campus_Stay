-- ============================================================================
-- CAMPUSSTAY: COMPLETE RENT PAYMENT AND OWNER SETTLEMENT DATABASE MIGRATION
-- ============================================================================
-- Precision: All monetary amounts in financial ledger tables use integer paise (INR).
-- Strict idempotency, atomic ledger transitions, and secure RLS enforcement.
-- ============================================================================

-- 1. OWNER PAYMENT ACCOUNTS (KYC & Verified Bank Accounts for Payouts)
CREATE TABLE IF NOT EXISTS public.owner_payment_accounts (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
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

-- 2. RENT INVOICES (Authoritative Monthly Rent Due Ledger)
CREATE TABLE IF NOT EXISTS public.rent_invoices (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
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
    CHECK (status IN ('Draft', 'Issued', 'Partially Paid', 'Paid', 'Overdue', 'Cancelled')),
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  CONSTRAINT unique_booking_billing_month UNIQUE (booking_id, billing_month)
);

-- 3. EXTEND PAYMENTS TABLE FOR ROBUST FINANCIAL LEDGER
ALTER TABLE public.payments 
  ADD COLUMN IF NOT EXISTS invoice_id uuid REFERENCES public.rent_invoices(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS amount_paise bigint,
  ADD COLUMN IF NOT EXISTS currency text DEFAULT 'INR',
  ADD COLUMN IF NOT EXISTS razorpay_order_id text,
  ADD COLUMN IF NOT EXISTS razorpay_signature text,
  ADD COLUMN IF NOT EXISTS failure_reason text,
  ADD COLUMN IF NOT EXISTS captured_at timestamp with time zone,
  ADD COLUMN IF NOT EXISTS idempotency_key text UNIQUE;

-- Backfill amount_paise for existing records if null
UPDATE public.payments 
SET amount_paise = (amount * 100)::bigint 
WHERE amount_paise IS NULL AND amount IS NOT NULL;

-- 4. OWNER SETTLEMENTS (Transfers & Payouts Tracking)
CREATE TABLE IF NOT EXISTS public.owner_settlements (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  settlement_number text UNIQUE NOT NULL, -- e.g. "SETTL-2026-9F83D"
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  payment_id uuid REFERENCES public.payments(id) ON DELETE RESTRICT NOT NULL,
  invoice_id uuid REFERENCES public.rent_invoices(id) ON DELETE RESTRICT NOT NULL,
  gross_amount_paise bigint NOT NULL CHECK (gross_amount_paise > 0),
  commission_amount_paise bigint NOT NULL DEFAULT 0,
  gateway_fee_paise bigint NOT NULL DEFAULT 0,
  net_payable_paise bigint NOT NULL CHECK (net_payable_paise > 0),
  status text NOT NULL DEFAULT 'Pending' 
    CHECK (status IN ('Pending', 'Processing', 'Completed', 'Failed', 'Reversed')),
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

-- 5. PLATFORM COMMISSION RULES & EARNINGS LEDGER
CREATE TABLE IF NOT EXISTS public.platform_commission_rules (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  rule_name text NOT NULL,
  is_active boolean DEFAULT true,
  commission_type text NOT NULL CHECK (commission_type IN ('percentage', 'fixed')),
  rate numeric(5,2) NOT NULL DEFAULT 5.00 CHECK (rate >= 0), -- e.g. 5.00 for 5% or 400.00 for ₹400
  min_fee_paise bigint DEFAULT 0,
  max_fee_paise bigint DEFAULT 0,
  applicable_role text DEFAULT 'owner',
  created_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- Seed default commission rule if none exists (5% platform fee)
INSERT INTO public.platform_commission_rules (rule_name, is_active, commission_type, rate, min_fee_paise, max_fee_paise)
SELECT 'Standard Marketplace Commission (5%)', true, 'percentage', 5.00, 0, 500000
WHERE NOT EXISTS (SELECT 1 FROM public.platform_commission_rules);

CREATE TABLE IF NOT EXISTS public.platform_commissions (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  payment_id uuid REFERENCES public.payments(id) ON DELETE RESTRICT NOT NULL UNIQUE,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  rule_id uuid REFERENCES public.platform_commission_rules(id) ON DELETE SET NULL,
  gross_amount_paise bigint NOT NULL,
  commission_amount_paise bigint NOT NULL,
  gst_amount_paise bigint NOT NULL DEFAULT 0,
  net_commission_paise bigint NOT NULL,
  status text NOT NULL DEFAULT 'Collected' CHECK (status IN ('Collected', 'Refunded', 'Adjusted')),
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 6. PAYMENT WEBHOOK EVENTS (Strict Idempotency Table)
CREATE TABLE IF NOT EXISTS public.payment_webhook_events (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  event_id text UNIQUE NOT NULL, -- Razorpay event id (e.g. evt_xxxx)
  event_type text NOT NULL,
  payload jsonb NOT NULL,
  status text NOT NULL DEFAULT 'Received' CHECK (status IN ('Received', 'Processed', 'Ignored', 'Failed')),
  error_message text,
  processed_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 7. PAYMENT REFUNDS TABLE
CREATE TABLE IF NOT EXISTS public.payment_refunds (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  payment_id uuid REFERENCES public.payments(id) ON DELETE RESTRICT NOT NULL,
  invoice_id uuid REFERENCES public.rent_invoices(id) ON DELETE RESTRICT NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  refund_amount_paise bigint NOT NULL CHECK (refund_amount_paise > 0),
  reason text NOT NULL,
  razorpay_refund_id text UNIQUE,
  status text NOT NULL DEFAULT 'Initiated' 
    CHECK (status IN ('Initiated', 'Processing', 'Completed', 'Failed')),
  initiated_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  commission_adjustment_paise bigint DEFAULT 0,
  completed_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 8. PAYMENT AUDIT LOGS (Immutable FinTech Ledger Logs)
CREATE TABLE IF NOT EXISTS public.payment_audit_logs (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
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

-- ============================================================================
-- 9. ATOMIC STORED PROCEDURE: RECORD VERIFIED RENT PAYMENT
-- ============================================================================
-- This executes atomically on the server side to guarantee that:
-- 1. Invoice is marked as Paid.
-- 2. Payment is recorded with status 'Successful'.
-- 3. Platform commission is computed and recorded.
-- 4. Owner settlement entry is generated with status 'Pending'.
-- 5. Booking is marked as 'Active' if not already.
-- ============================================================================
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
AS $$
DECLARE
  v_booking record;
  v_invoice record;
  v_rule record;
  v_commission_paise bigint := 0;
  v_net_payable_paise bigint;
  v_payment_id uuid;
  v_settlement_id uuid;
  v_settlement_number text;
  v_receipt_text text;
BEGIN
  -- 1. Retrieve Booking details
  SELECT * INTO v_booking FROM public.bookings WHERE id = p_booking_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Booking not found for ID: %', p_booking_id;
  END IF;

  -- 2. Retrieve or validate Invoice details
  IF p_invoice_id IS NOT NULL THEN
    SELECT * INTO v_invoice FROM public.rent_invoices WHERE id = p_invoice_id;
  ELSE
    SELECT * INTO v_invoice FROM public.rent_invoices 
    WHERE booking_id = p_booking_id AND status != 'Paid'
    ORDER BY created_at DESC LIMIT 1;
  END IF;

  -- 3. Fetch active Commission Rule
  SELECT * INTO v_rule FROM public.platform_commission_rules WHERE is_active = true LIMIT 1;
  IF FOUND THEN
    IF v_rule.commission_type = 'percentage' THEN
      v_commission_paise := ROUND((p_amount_paise * v_rule.rate) / 100);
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

  -- 4. Insert Verified Payment
  INSERT INTO public.payments (
    booking_id,
    invoice_id,
    student_id,
    amount,
    amount_paise,
    method,
    status,
    razorpay_id,
    razorpay_order_id,
    razorpay_signature,
    receipt,
    captured_at
  ) VALUES (
    p_booking_id,
    v_invoice.id,
    p_student_id,
    (p_amount_paise / 100)::integer,
    p_amount_paise,
    p_method,
    'Successful',
    p_razorpay_payment_id,
    p_razorpay_order_id,
    p_razorpay_signature,
    v_receipt_text,
    now()
  )
  RETURNING id INTO v_payment_id;

  -- 5. Update Rent Invoice status
  IF v_invoice.id IS NOT NULL THEN
    UPDATE public.rent_invoices
    SET 
      status = 'Paid',
      amount_paid_paise = amount_paid_paise + p_amount_paise,
      updated_at = now()
    WHERE id = v_invoice.id;
  END IF;

  -- 6. Record Platform Commission
  INSERT INTO public.platform_commissions (
    payment_id,
    owner_id,
    rule_id,
    gross_amount_paise,
    commission_amount_paise,
    gst_amount_paise,
    net_commission_paise,
    status
  ) VALUES (
    v_payment_id,
    v_booking.owner_id,
    v_rule.id,
    p_amount_paise,
    v_commission_paise,
    0,
    v_commission_paise,
    'Collected'
  );

  -- 7. Generate Owner Settlement Entry
  v_settlement_number := 'SETTL-' || to_char(now(), 'YYYYMMDD') || '-' || substring(p_razorpay_payment_id from 5 for 8);

  INSERT INTO public.owner_settlements (
    settlement_number,
    owner_id,
    payment_id,
    invoice_id,
    gross_amount_paise,
    commission_amount_paise,
    gateway_fee_paise,
    net_payable_paise,
    status,
    settlement_method,
    initiated_at
  ) VALUES (
    v_settlement_number,
    v_booking.owner_id,
    v_payment_id,
    v_invoice.id,
    p_amount_paise,
    v_commission_paise,
    0,
    v_net_payable_paise,
    'Pending',
    'Razorpay Route',
    now()
  )
  RETURNING id INTO v_settlement_id;

  -- 8. Activate Booking if not Active
  IF v_booking.status != 'Active' THEN
    UPDATE public.bookings
    SET status = 'Active'
    WHERE id = p_booking_id;
  END IF;

  -- 9. Insert notifications for Student and Owner
  INSERT INTO public.notifications (user_id, type, title, message)
  VALUES (
    p_student_id,
    'payment_success',
    'Rent Payment Successful',
    'Your rent payment of ₹' || (p_amount_paise / 100)::text || ' was captured successfully. Receipt: ' || p_razorpay_payment_id
  );

  INSERT INTO public.notifications (user_id, type, title, message)
  VALUES (
    v_booking.owner_id,
    'rent_received',
    'New Rent Received',
    'Rent payment of ₹' || (p_amount_paise / 100)::text || ' received from student. Net settlement payable: ₹' || (v_net_payable_paise / 100)::text || ' (Pending bank settlement).'
  );

  -- 10. Audit Log
  INSERT INTO public.payment_audit_logs (
    entity_name, entity_id, action, actor_id, actor_role, new_state
  ) VALUES (
    'payments', v_payment_id, 'RENT_PAYMENT_CAPTURED', p_student_id, 'student',
    jsonb_build_object(
      'payment_id', v_payment_id,
      'amount_paise', p_amount_paise,
      'commission_paise', v_commission_paise,
      'settlement_id', v_settlement_id,
      'status', 'Successful'
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'paymentId', v_payment_id,
    'settlementId', v_settlement_id,
    'settlementNumber', v_settlement_number,
    'grossAmount', p_amount_paise / 100,
    'commission', v_commission_paise / 100,
    'netPayable', v_net_payable_paise / 100
  );
END;
$$;

-- ============================================================================
-- 10. ROW LEVEL SECURITY (RLS) POLICIES
-- ============================================================================

ALTER TABLE public.owner_payment_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rent_invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_settlements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_commission_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_commissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_webhook_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_refunds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_audit_logs ENABLE ROW LEVEL SECURITY;

-- 10.1 Owner Payment Accounts
DROP POLICY IF EXISTS "Owners can view own payment account" ON public.owner_payment_accounts;
CREATE POLICY "Owners can view own payment account"
  ON public.owner_payment_accounts FOR SELECT
  USING (auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Owners can insert own payment account" ON public.owner_payment_accounts;
CREATE POLICY "Owners can insert own payment account"
  ON public.owner_payment_accounts FOR INSERT
  WITH CHECK (auth.uid() = owner_id);

DROP POLICY IF EXISTS "Owners can update own payment account details" ON public.owner_payment_accounts;
CREATE POLICY "Owners can update own payment account details"
  ON public.owner_payment_accounts FOR UPDATE
  USING (auth.uid() = owner_id OR public.is_admin())
  WITH CHECK (auth.uid() = owner_id OR public.is_admin());

-- 10.2 Rent Invoices
DROP POLICY IF EXISTS "Invoices viewable by participating student, owner or admin" ON public.rent_invoices;
CREATE POLICY "Invoices viewable by participating student, owner or admin"
  ON public.rent_invoices FOR SELECT
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Admins or owners can manage rent invoices" ON public.rent_invoices;
CREATE POLICY "Admins or owners can manage rent invoices"
  ON public.rent_invoices FOR ALL
  USING (auth.uid() = owner_id OR public.is_admin())
  WITH CHECK (auth.uid() = owner_id OR public.is_admin());

-- 10.3 Owner Settlements
DROP POLICY IF EXISTS "Settlements viewable by owner or admin" ON public.owner_settlements;
CREATE POLICY "Settlements viewable by owner or admin"
  ON public.owner_settlements FOR SELECT
  USING (auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Admins can update settlements" ON public.owner_settlements;
CREATE POLICY "Admins can update settlements"
  ON public.owner_settlements FOR UPDATE
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- 10.4 Platform Commission Rules & Earnings
DROP POLICY IF EXISTS "Commission rules viewable by anyone authenticated" ON public.platform_commission_rules;
CREATE POLICY "Commission rules viewable by anyone authenticated"
  ON public.platform_commission_rules FOR SELECT
  USING (auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Only Admins can modify commission rules" ON public.platform_commission_rules;
CREATE POLICY "Only Admins can modify commission rules"
  ON public.platform_commission_rules FOR ALL
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Platform commissions viewable by owner or admin" ON public.platform_commissions;
CREATE POLICY "Platform commissions viewable by owner or admin"
  ON public.platform_commissions FOR SELECT
  USING (auth.uid() = owner_id OR public.is_admin());

-- 10.5 Payment Webhook Events & Audit Logs
DROP POLICY IF EXISTS "Webhook events only viewable by admin" ON public.payment_webhook_events;
CREATE POLICY "Webhook events only viewable by admin"
  ON public.payment_webhook_events FOR SELECT
  USING (public.is_admin());

DROP POLICY IF EXISTS "Audit logs viewable by admin" ON public.payment_audit_logs;
CREATE POLICY "Audit logs viewable by admin"
  ON public.payment_audit_logs FOR SELECT
  USING (public.is_admin());

-- 10.6 Payment Refunds
DROP POLICY IF EXISTS "Refunds viewable by student, owner, or admin" ON public.payment_refunds;
CREATE POLICY "Refunds viewable by student, owner, or admin"
  ON public.payment_refunds FOR SELECT
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());

-- Notify PostgREST to reload schema
NOTIFY pgrst, 'reload schema';
