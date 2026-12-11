-- ============================================================================
-- CAMPUSSTAY: MASTER TRANSACTION, PAYMENT BINDING, REFUND & STORAGE HARDENING
-- Final Approved Production Migration
-- ============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- 1. DROP CONFLICTING PERMISSIVE STORAGE POLICIES ON storage.objects
DROP POLICY IF EXISTS "Allow Authenticated Users to Upload" ON storage.objects;
DROP POLICY IF EXISTS "Allow Authenticated Users to Update" ON storage.objects;
DROP POLICY IF EXISTS "Allow Authenticated Users to Delete" ON storage.objects;
DROP POLICY IF EXISTS "Deny verifications in public bucket" ON storage.objects;
DROP POLICY IF EXISTS "Strictly deny verifications in room-images" ON storage.objects;
DROP POLICY IF EXISTS "Allow room-images upload" ON storage.objects;
DROP POLICY IF EXISTS "Allow Public Access to room-images bucket" ON storage.objects;

-- 2. ADMIN ROLES & RBAC AUTHORIZATION SCHEMA
CREATE TABLE IF NOT EXISTS public.admin_user_roles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    role VARCHAR(32) NOT NULL CHECK (role IN ('super_admin', 'finance_admin', 'operations_admin', 'support_agent', 'verification_admin')),
    granted_by UUID REFERENCES public.users(id),
    granted_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    is_active BOOLEAN NOT NULL DEFAULT true,
    CONSTRAINT uq_admin_user_role UNIQUE (user_id, role)
);

CREATE INDEX IF NOT EXISTS idx_aur_user_role ON public.admin_user_roles(user_id, role, is_active);

CREATE TABLE IF NOT EXISTS public.admin_invitations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(255) NOT NULL UNIQUE,
    role VARCHAR(32) NOT NULL CHECK (role IN ('super_admin', 'finance_admin', 'operations_admin', 'support_agent', 'verification_admin')),
    token UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),
    invited_by UUID NOT NULL REFERENCES public.users(id),
    expires_at TIMESTAMPTZ NOT NULL DEFAULT (clock_timestamp() + INTERVAL '7 days'),
    accepted_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE IF NOT EXISTS public.admin_bootstrap_state (
    id INTEGER PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    is_bootstrapped BOOLEAN NOT NULL DEFAULT false,
    bootstrapped_at TIMESTAMPTZ,
    super_admin_id UUID REFERENCES public.users(id)
);
INSERT INTO public.admin_bootstrap_state (id, is_bootstrapped) VALUES (1, false) ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.admin_audit_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    admin_id UUID NOT NULL REFERENCES public.users(id),
    action VARCHAR(64) NOT NULL,
    target_entity VARCHAR(64) NOT NULL,
    target_id UUID,
    details JSONB NOT NULL DEFAULT '{}'::jsonb,
    ip_address VARCHAR(45),
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

-- Backfill existing users with role = 'admin' into admin_user_roles if table is empty
INSERT INTO public.admin_user_roles (user_id, role, is_active)
SELECT id, 'super_admin', true
FROM public.users
WHERE role = 'admin'
ON CONFLICT (user_id, role) DO NOTHING;

-- 3. HARDEN COMMISSION RULES SCHEMA
CREATE TABLE IF NOT EXISTS public.platform_commission_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    rule_name VARCHAR(64) NOT NULL,
    commission_type VARCHAR(16) NOT NULL CHECK (commission_type IN ('percentage', 'fixed')),
    rate NUMERIC(10, 4) NOT NULL CHECK (rate >= 0),
    min_fee_paise BIGINT NOT NULL DEFAULT 0 CHECK (min_fee_paise >= 0),
    max_fee_paise BIGINT NOT NULL DEFAULT 0 CHECK (max_fee_paise >= 0),
    priority INTEGER NOT NULL DEFAULT 100,
    valid_from TIMESTAMPTZ NOT NULL,
    valid_until TIMESTAMPTZ,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

-- Idempotently add missing columns for existing databases (Fixes Error 42703)
ALTER TABLE public.platform_commission_rules 
    ADD COLUMN IF NOT EXISTS priority INTEGER NOT NULL DEFAULT 100,
    ADD COLUMN IF NOT EXISTS valid_from TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    ADD COLUMN IF NOT EXISTS valid_until TIMESTAMPTZ;

-- Seed default standard platform rule if none exists
INSERT INTO public.platform_commission_rules (
    rule_name, commission_type, rate, min_fee_paise, max_fee_paise, priority, valid_from, is_active
) 
SELECT 'Standard Platform 5%', 'percentage', 5.0000, 50000, 500000, 1, '2020-01-01 00:00:00Z', true
WHERE NOT EXISTS (SELECT 1 FROM public.platform_commission_rules WHERE is_active = true);

-- 3. CHECKOUT ATTEMPTS TABLE
CREATE TABLE IF NOT EXISTS public.payment_checkout_attempts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    reservation_token UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),
    booking_id UUID NOT NULL REFERENCES public.bookings(id) ON DELETE RESTRICT,
    invoice_id UUID NOT NULL REFERENCES public.rent_invoices(id) ON DELETE RESTRICT,
    student_id UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
    amount_paise BIGINT NOT NULL CHECK (amount_paise > 0),
    currency VARCHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
    razorpay_order_id VARCHAR(64) UNIQUE,
    status VARCHAR(32) NOT NULL DEFAULT 'initiated' CHECK (
        status IN ('initiated', 'order_created', 'consumed', 'consumed_late', 'expired', 'released', 'failed')
    ),
    expires_at TIMESTAMPTZ NOT NULL,
    consumed_at TIMESTAMPTZ,
    consumed_by_payment_id UUID,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX IF NOT EXISTS idx_pca_booking_status ON public.payment_checkout_attempts(booking_id, status);
CREATE INDEX IF NOT EXISTS idx_pca_invoice_status ON public.payment_checkout_attempts(invoice_id, status);
CREATE INDEX IF NOT EXISTS idx_pca_order_id ON public.payment_checkout_attempts(razorpay_order_id);

-- 4. WEBHOOK LEASE TABLE
CREATE TABLE IF NOT EXISTS public.payment_webhook_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id VARCHAR(128) NOT NULL UNIQUE,
    event_type VARCHAR(64) NOT NULL,
    lease_token UUID,
    lease_expires_at TIMESTAMPTZ,
    status VARCHAR(32) NOT NULL DEFAULT 'Received' CHECK (
        status IN ('Received', 'Processing', 'Processed', 'Failed', 'Ignored')
    ),
    payload JSONB NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0,
    last_error TEXT,
    received_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    processed_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_pwe_event_id ON public.payment_webhook_events(event_id);
CREATE INDEX IF NOT EXISTS idx_pwe_status_lease ON public.payment_webhook_events(status, lease_expires_at);

-- 5. DURABLE PAYMENT REFUNDS TABLE WITH STRICT DISPATCH FENCING
CREATE TABLE IF NOT EXISTS public.payment_refunds (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    idempotency_key VARCHAR(128) NOT NULL UNIQUE,
    dispatch_lease_token UUID,
    dispatch_lease_expires_at TIMESTAMPTZ,
    payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
    invoice_id UUID NOT NULL REFERENCES public.rent_invoices(id) ON DELETE RESTRICT,
    student_id UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
    owner_id UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
    refund_amount_paise BIGINT NOT NULL CHECK (refund_amount_paise > 0),
    currency VARCHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
    reason TEXT NOT NULL,
    status VARCHAR(32) NOT NULL DEFAULT 'Authorized' CHECK (
        status IN ('Authorized', 'Dispatching', 'Dispatch_Pending_Reconciliation', 'Submitted_To_Provider', 'Completed', 'Failed', 'Rejected')
    ),
    razorpay_refund_id VARCHAR(64) UNIQUE,
    provider_status VARCHAR(32),
    initiated_by UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
    failure_reason TEXT,
    dispatch_attempts INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    completed_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_pr_payment_id ON public.payment_refunds(payment_id);
CREATE INDEX IF NOT EXISTS idx_pr_razorpay_refund_id ON public.payment_refunds(razorpay_refund_id);

-- 6. OWNER SETTLEMENT CLAWBACKS TABLE WITH DEDUPLICATION
CREATE TABLE IF NOT EXISTS public.owner_settlement_adjustments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    settlement_id UUID NOT NULL REFERENCES public.owner_settlements(id) ON DELETE RESTRICT,
    refund_id UUID NOT NULL REFERENCES public.payment_refunds(id) ON DELETE RESTRICT,
    owner_id UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
    adjustment_type VARCHAR(32) NOT NULL CHECK (adjustment_type IN ('deduction', 'clawback_debt')),
    amount_paise BIGINT NOT NULL CHECK (amount_paise > 0),
    status VARCHAR(32) NOT NULL DEFAULT 'applied' CHECK (status IN ('applied', 'recovered', 'written_off')),
    notes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT uq_settlement_refund_adjustment UNIQUE (settlement_id, refund_id, adjustment_type)
);

-- 7. COMMISSION ADJUSTMENTS (CREDIT NOTES) LEDGER
CREATE TABLE IF NOT EXISTS public.platform_commission_adjustments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    commission_id UUID NOT NULL REFERENCES public.platform_commissions(id) ON DELETE RESTRICT,
    refund_id UUID NOT NULL REFERENCES public.payment_refunds(id) ON DELETE RESTRICT,
    reversed_commission_paise BIGINT NOT NULL CHECK (reversed_commission_paise >= 0),
    reversed_gst_paise BIGINT NOT NULL CHECK (reversed_gst_paise >= 0),
    credit_note_number VARCHAR(64) NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

-- 8. OVERPAYMENT & LATE CAPTURE RECONCILIATION QUEUE
CREATE TABLE IF NOT EXISTS public.payment_reconciliation_queue (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
    checkout_attempt_id UUID REFERENCES public.payment_checkout_attempts(id) ON DELETE RESTRICT,
    reconciliation_type VARCHAR(32) NOT NULL CHECK (reconciliation_type IN ('overpayment', 'late_capture_refund', 'unassigned_funds')),
    excess_amount_paise BIGINT NOT NULL CHECK (excess_amount_paise > 0),
    status VARCHAR(32) NOT NULL DEFAULT 'Queued' CHECK (status IN ('Queued', 'Refund_Authorized', 'Reconciled', 'Ignored')),
    target_refund_id UUID REFERENCES public.payment_refunds(id),
    notes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

-- 9. PAYMENTS TABLE CONSTRAINTS & COLUMNS
ALTER TABLE public.payments 
    ADD COLUMN IF NOT EXISTS checkout_attempt_id UUID REFERENCES public.payment_checkout_attempts(id),
    ADD COLUMN IF NOT EXISTS used_for_activation BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS provider_payment_status VARCHAR(32) DEFAULT 'captured',
    ADD COLUMN IF NOT EXISTS merchant_account_id VARCHAR(64);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_payments_razorpay_id') THEN
        ALTER TABLE public.payments ADD CONSTRAINT uq_payments_razorpay_id UNIQUE (razorpay_id);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_payments_razorpay_order_id') THEN
        ALTER TABLE public.payments ADD CONSTRAINT uq_payments_razorpay_order_id UNIQUE (razorpay_order_id);
    END IF;
END $$;

-- 10. CHECKOUT RESERVATION RPC
CREATE OR REPLACE FUNCTION public.create_payment_checkout_reservation(
    p_booking_id UUID,
    p_invoice_id UUID,
    p_student_id UUID,
    p_amount_paise BIGINT,
    p_ttl_seconds INTEGER DEFAULT 900
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_booking RECORD;
    v_invoice RECORD;
    v_active_reservations BIGINT;
    v_unpaid_balance BIGINT;
    v_attempt_id UUID;
    v_reservation_token UUID;
    v_expires_at TIMESTAMPTZ;
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    SELECT * INTO v_booking FROM public.bookings WHERE id = p_booking_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Booking % not found', p_booking_id;
    END IF;
    IF v_booking.student_id != p_student_id THEN
        RAISE EXCEPTION 'Student % is not authorized for booking %', p_student_id, p_booking_id;
    END IF;
    IF v_booking.status IN ('Cancelled', 'Terminated', 'Archived') THEN
        RAISE EXCEPTION 'Cannot checkout for inactive booking status: %', v_booking.status;
    END IF;

    SELECT * INTO v_invoice FROM public.rent_invoices WHERE id = p_invoice_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Invoice % not found', p_invoice_id;
    END IF;
    IF v_invoice.booking_id != p_booking_id THEN
        RAISE EXCEPTION 'Invoice % does not belong to booking %', p_invoice_id, p_booking_id;
    END IF;
    IF v_invoice.status = 'Paid' THEN
        RAISE EXCEPTION 'Invoice % is already paid in full', p_invoice_id;
    END IF;

    v_unpaid_balance := v_invoice.total_payable_paise - COALESCE(v_invoice.amount_paid_paise, 0);

    SELECT COALESCE(SUM(amount_paise), 0) INTO v_active_reservations
    FROM public.payment_checkout_attempts
    WHERE invoice_id = p_invoice_id
      AND status IN ('initiated', 'order_created')
      AND expires_at > clock_timestamp();

    IF (v_active_reservations + p_amount_paise) > v_unpaid_balance THEN
        RAISE EXCEPTION 'Checkout amount (% paise) exceeds unreserved invoice balance (% paise)', 
            p_amount_paise, (v_unpaid_balance - v_active_reservations);
    END IF;

    v_expires_at := clock_timestamp() + (p_ttl_seconds || ' seconds')::interval;

    INSERT INTO public.payment_checkout_attempts (
        booking_id,
        invoice_id,
        student_id,
        amount_paise,
        currency,
        status,
        expires_at
    ) VALUES (
        p_booking_id,
        p_invoice_id,
        p_student_id,
        p_amount_paise,
        'INR',
        'initiated',
        v_expires_at
    )
    RETURNING id, reservation_token INTO v_attempt_id, v_reservation_token;

    RETURN jsonb_build_object(
        'success', true,
        'attempt_id', v_attempt_id,
        'reservation_token', v_reservation_token,
        'expires_at', v_expires_at,
        'amount_paise', p_amount_paise,
        'unpaid_balance_paise', v_unpaid_balance
    );
END;
$$;

-- 11. ATTACH ORDER RPC (Transaction Safe Expiry)
CREATE OR REPLACE FUNCTION public.attach_order_to_checkout_reservation(
    p_attempt_id UUID,
    p_reservation_token UUID,
    p_razorpay_order_id VARCHAR(64)
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_attempt RECORD;
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    SELECT * INTO v_attempt 
    FROM public.payment_checkout_attempts 
    WHERE id = p_attempt_id FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'ATTEMPT_NOT_FOUND');
    END IF;
    IF v_attempt.reservation_token != p_reservation_token THEN
        RETURN jsonb_build_object('success', false, 'error', 'INVALID_RESERVATION_TOKEN');
    END IF;
    IF v_attempt.status != 'initiated' THEN
        RETURN jsonb_build_object('success', false, 'error', 'INVALID_STATUS', 'current_status', v_attempt.status);
    END IF;

    IF v_attempt.expires_at <= clock_timestamp() THEN
        UPDATE public.payment_checkout_attempts 
        SET status = 'expired', updated_at = clock_timestamp() 
        WHERE id = p_attempt_id;
        
        RETURN jsonb_build_object('success', false, 'error', 'ATTEMPT_EXPIRED');
    END IF;

    UPDATE public.payment_checkout_attempts
    SET razorpay_order_id = p_razorpay_order_id,
        status = 'order_created',
        updated_at = clock_timestamp()
    WHERE id = p_attempt_id;

    RETURN jsonb_build_object('success', true, 'attempt_id', p_attempt_id, 'razorpay_order_id', p_razorpay_order_id);
END;
$$;

-- 12. MASTER CERTIFIED PAYMENT MUTATION RPC
CREATE OR REPLACE FUNCTION public.record_verified_rent_payment(
    p_attempt_id UUID,
    p_reservation_token UUID,
    p_booking_id UUID,
    p_invoice_id UUID,
    p_student_id UUID,
    p_amount_paise BIGINT,
    p_currency VARCHAR(3),
    p_razorpay_payment_id VARCHAR(64),
    p_razorpay_order_id VARCHAR(64),
    p_razorpay_signature VARCHAR(128),
    p_merchant_key_id VARCHAR(64),
    p_provider_payment_status VARCHAR(32),
    p_method VARCHAR(64) DEFAULT 'Razorpay Gateway'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_attempt RECORD;
    v_booking RECORD;
    v_invoice RECORD;
    v_existing_payment RECORD;
    v_rule RECORD;
    v_commission_paise BIGINT := 0;
    v_gst_paise BIGINT := 0;
    v_net_settlement_paise BIGINT := 0;
    v_payment_id UUID;
    v_settlement_id UUID;
    v_unpaid_paise BIGINT;
    v_applied_paise BIGINT;
    v_excess_paise BIGINT := 0;
    v_is_late_capture BOOLEAN := FALSE;
    v_is_overpaid BOOLEAN := FALSE;
    v_payment_status VARCHAR(32) := 'Successful';
    v_activation_eligible BOOLEAN := FALSE;
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    IF p_provider_payment_status != 'captured' THEN
        RAISE EXCEPTION 'Payment verification rejected: provider status is %, expected captured', p_provider_payment_status;
    END IF;
    IF p_currency != 'INR' THEN
        RAISE EXCEPTION 'Currency mismatch: expected INR, received %', p_currency;
    END IF;
    IF p_merchant_key_id IS NULL OR p_merchant_key_id = '' THEN
        RAISE EXCEPTION 'Security rejection: Merchant credential identifier missing from provider context';
    END IF;

    SELECT * INTO v_existing_payment FROM public.payments WHERE razorpay_id = p_razorpay_payment_id;
    IF FOUND THEN
        RETURN jsonb_build_object(
            'success', true,
            'status', 'already_processed',
            'payment_id', v_existing_payment.id,
            'message', 'Payment already certified and recorded'
        );
    END IF;

    SELECT * INTO v_attempt FROM public.payment_checkout_attempts WHERE id = p_attempt_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Checkout attempt % does not exist', p_attempt_id;
    END IF;
    IF v_attempt.reservation_token != p_reservation_token THEN
        RAISE EXCEPTION 'Security rejection: reservation token mismatch for attempt %', p_attempt_id;
    END IF;
    IF v_attempt.booking_id != p_booking_id THEN
        RAISE EXCEPTION 'Binding rejection: booking_id mismatch';
    END IF;
    IF v_attempt.invoice_id != p_invoice_id THEN
        RAISE EXCEPTION 'Binding rejection: invoice_id mismatch';
    END IF;
    IF v_attempt.student_id != p_student_id THEN
        RAISE EXCEPTION 'Binding rejection: student_id mismatch';
    END IF;
    IF v_attempt.amount_paise != p_amount_paise THEN
        RAISE EXCEPTION 'Binding rejection: amount mismatch';
    END IF;

    IF v_attempt.status = 'consumed' THEN
        RAISE EXCEPTION 'Attempt % has already been consumed by payment %', p_attempt_id, v_attempt.consumed_by_payment_id;
    ELSIF v_attempt.status = 'initiated' THEN
        RAISE EXCEPTION 'Cannot certify payment on uncompleted attempt (status: initiated; order was never attached)';
    ELSIF v_attempt.status IN ('expired', 'released') THEN
        IF v_attempt.expires_at < (clock_timestamp() - INTERVAL '72 hours') THEN
            RAISE EXCEPTION 'Late capture rejected: attempt expired more than 72 hours ago';
        END IF;
        v_is_late_capture := TRUE;
    ELSIF v_attempt.status != 'order_created' THEN
        RAISE EXCEPTION 'Invalid attempt status: %', v_attempt.status;
    END IF;

    IF v_attempt.razorpay_order_id IS DISTINCT FROM p_razorpay_order_id THEN
        RAISE EXCEPTION 'Binding rejection: order_id mismatch (attempt: %, provided: %)', v_attempt.razorpay_order_id, p_razorpay_order_id;
    END IF;

    SELECT * INTO v_booking FROM public.bookings WHERE id = p_booking_id FOR UPDATE;
    SELECT * INTO v_invoice FROM public.rent_invoices WHERE id = p_invoice_id FOR UPDATE;

    v_unpaid_paise := v_invoice.total_payable_paise - COALESCE(v_invoice.amount_paid_paise, 0);

    IF v_unpaid_paise <= 0 THEN
        v_is_overpaid := TRUE;
        v_payment_status := 'Overpaid_Pending_Refund';
        v_applied_paise := 0;
        v_excess_paise := p_amount_paise;
    ELSIF p_amount_paise > v_unpaid_paise THEN
        v_is_overpaid := TRUE;
        v_payment_status := 'Overpaid_Pending_Refund';
        v_applied_paise := v_unpaid_paise;
        v_excess_paise := p_amount_paise - v_unpaid_paise;
    ELSE
        v_applied_paise := p_amount_paise;
        v_excess_paise := 0;
    END IF;

    SELECT * INTO v_rule 
    FROM public.platform_commission_rules 
    WHERE is_active = true 
      AND valid_from <= clock_timestamp()
      AND (valid_until IS NULL OR valid_until > clock_timestamp())
    ORDER BY priority ASC, created_at DESC 
    LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Financial Ledger Error: No active commission rule configured';
    END IF;

    IF v_applied_paise > 0 THEN
        IF v_rule.commission_type = 'percentage' THEN
            v_commission_paise := ROUND((v_applied_paise * v_rule.rate) / 100);
            IF v_rule.max_fee_paise > 0 AND v_commission_paise > v_rule.max_fee_paise THEN
                v_commission_paise := v_rule.max_fee_paise;
            END IF;
            IF v_rule.min_fee_paise > 0 AND v_commission_paise < v_rule.min_fee_paise THEN
                v_commission_paise := v_rule.min_fee_paise;
            END IF;
        ELSIF v_rule.commission_type = 'fixed' THEN
            v_commission_paise := (v_rule.rate * 100)::bigint;
        END IF;

        v_gst_paise := ROUND((v_commission_paise * 18) / 100);
        v_net_settlement_paise := v_applied_paise - (v_commission_paise + v_gst_paise);

        IF v_net_settlement_paise < 0 THEN
            RAISE EXCEPTION 'Accounting Error: Commission (% paise) + GST (% paise) exceeds applied rent (% paise)',
                v_commission_paise, v_gst_paise, v_applied_paise;
        END IF;
    END IF;

    INSERT INTO public.payments (
        booking_id,
        invoice_id,
        student_id,
        checkout_attempt_id,
        amount,
        amount_paise,
        method,
        status,
        provider_payment_status,
        merchant_account_id,
        razorpay_id,
        razorpay_order_id,
        razorpay_signature,
        receipt,
        captured_at
    ) VALUES (
        p_booking_id,
        p_invoice_id,
        p_student_id,
        p_attempt_id,
        (ROUND(p_amount_paise / 100.0))::integer,
        p_amount_paise,
        p_method,
        v_payment_status,
        p_provider_payment_status,
        p_merchant_key_id,
        p_razorpay_payment_id,
        p_razorpay_order_id,
        p_razorpay_signature,
        'REC-' || to_char(clock_timestamp(), 'YYYYMMDD') || '-' || substring(p_razorpay_payment_id from 5 for 8),
        clock_timestamp()
    )
    RETURNING id INTO v_payment_id;

    UPDATE public.payment_checkout_attempts
    SET status = CASE WHEN v_is_late_capture THEN 'consumed_late' ELSE 'consumed' END,
        consumed_at = clock_timestamp(),
        consumed_by_payment_id = v_payment_id,
        updated_at = clock_timestamp()
    WHERE id = p_attempt_id;

    IF v_applied_paise > 0 THEN
        UPDATE public.rent_invoices
        SET amount_paid_paise = amount_paid_paise + v_applied_paise,
            status = CASE WHEN (amount_paid_paise + v_applied_paise) >= total_payable_paise THEN 'Paid' ELSE 'Partially_Paid' END,
            updated_at = clock_timestamp()
        WHERE id = p_invoice_id;

        IF v_invoice.is_move_in = TRUE AND (v_invoice.amount_paid_paise + v_applied_paise) >= v_invoice.total_payable_paise THEN
            v_activation_eligible := TRUE;
        END IF;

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
            v_applied_paise,
            v_commission_paise,
            v_gst_paise,
            v_commission_paise + v_gst_paise,
            'Collected'
        );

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
            'SETTL-' || to_char(clock_timestamp(), 'YYYYMMDD') || '-' || substring(p_razorpay_payment_id from 5 for 8),
            v_booking.owner_id,
            v_payment_id,
            p_invoice_id,
            v_applied_paise,
            v_commission_paise + v_gst_paise,
            0,
            v_net_settlement_paise,
            'Pending',
            'Razorpay Route',
            clock_timestamp()
        )
        RETURNING id INTO v_settlement_id;
    END IF;

    IF v_excess_paise > 0 THEN
        INSERT INTO public.payment_reconciliation_queue (
            payment_id,
            checkout_attempt_id,
            reconciliation_type,
            excess_amount_paise,
            status,
            notes
        ) VALUES (
            v_payment_id,
            p_attempt_id,
            CASE WHEN v_is_late_capture THEN 'late_capture_refund' ELSE 'overpayment' END,
            v_excess_paise,
            'Queued',
            'Excess captured funds of ' || v_excess_paise || ' paise pending administrative refund authorization'
        );
    END IF;

    IF v_activation_eligible AND v_booking.status != 'Active' THEN
        UPDATE public.payments
        SET used_for_activation = TRUE
        WHERE id = v_payment_id;

        UPDATE public.bookings
        SET status = 'Active',
            activation_payment_id = v_payment_id,
            updated_at = clock_timestamp()
        WHERE id = p_booking_id;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'payment_id', v_payment_id,
        'status', v_payment_status,
        'applied_paise', v_applied_paise,
        'excess_paise', v_excess_paise,
        'is_late_capture', v_is_late_capture,
        'booking_activated', v_activation_eligible
    );
END;
$$;

-- 13. BOOKING ACTIVATION INVARIANT TRIGGER
CREATE OR REPLACE FUNCTION public.check_booking_activation_invariant()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_payment RECORD;
    v_invoice RECORD;
BEGIN
    IF NEW.status = 'Active' AND (OLD.status IS DISTINCT FROM 'Active') THEN
        IF NEW.activation_payment_id IS NULL THEN
            RAISE EXCEPTION 'Security Invariant Violation: Direct client activation prohibited. Booking activation requires certified payment.';
        END IF;

        SELECT * INTO v_payment 
        FROM public.payments 
        WHERE id = NEW.activation_payment_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Security Invariant Violation: Activation payment % does not exist', NEW.activation_payment_id;
        END IF;
        IF v_payment.booking_id != NEW.id THEN
            RAISE EXCEPTION 'Security Invariant Violation: Payment % belongs to booking %, not %', 
                v_payment.id, v_payment.booking_id, NEW.id;
        END IF;
        IF v_payment.status != 'Successful' OR v_payment.provider_payment_status != 'captured' THEN
            RAISE EXCEPTION 'Security Invariant Violation: Payment % is not Successful and captured', v_payment.id;
        END IF;
        IF v_payment.used_for_activation IS NOT TRUE THEN
            RAISE EXCEPTION 'Security Invariant Violation: Payment % is not certified for activation', v_payment.id;
        END IF;

        SELECT * INTO v_invoice 
        FROM public.rent_invoices 
        WHERE id = v_payment.invoice_id AND booking_id = NEW.id AND is_move_in = TRUE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Security Invariant Violation: Activation payment must belong to a move-in invoice for booking %', NEW.id;
        END IF;
        IF v_invoice.status != 'Paid' OR v_invoice.amount_paid_paise < v_invoice.total_payable_paise THEN
            RAISE EXCEPTION 'Security Invariant Violation: Move-in invoice % is not paid in full', v_invoice.id;
        END IF;
    END IF;

    IF OLD.status = 'Active' AND NEW.activation_payment_id IS DISTINCT FROM OLD.activation_payment_id THEN
        RAISE EXCEPTION 'Security Invariant Violation: Cannot reassign activation_payment_id on Active booking';
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_booking_activation_invariant ON public.bookings;
CREATE TRIGGER trg_booking_activation_invariant
BEFORE UPDATE ON public.bookings
FOR EACH ROW EXECUTE FUNCTION public.check_booking_activation_invariant();

-- 14. WEBHOOK LEASE ACQUISITION AND COMPLETION
CREATE OR REPLACE FUNCTION public.claim_webhook_event_lease(
    p_event_id VARCHAR(128),
    p_event_type VARCHAR(64),
    p_payload JSONB,
    p_lease_duration_seconds INTEGER DEFAULT 60
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_event RECORD;
    v_token UUID := gen_random_uuid();
    v_expires_at TIMESTAMPTZ := clock_timestamp() + (p_lease_duration_seconds || ' seconds')::interval;
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    INSERT INTO public.payment_webhook_events (
        event_id, event_type, payload, status, lease_token, lease_expires_at, attempts
    ) VALUES (
        p_event_id, p_event_type, p_payload, 'Processing', v_token, v_expires_at, 1
    )
    ON CONFLICT (event_id) DO NOTHING;

    SELECT * INTO v_event FROM public.payment_webhook_events WHERE event_id = p_event_id FOR UPDATE;
    
    IF v_event.status = 'Processed' THEN
        RETURN jsonb_build_object('action', 'IGNORE_ALREADY_PROCESSED');
    END IF;

    IF v_event.status = 'Processing' AND v_event.lease_token IS NOT NULL AND v_event.lease_expires_at > clock_timestamp() THEN
        IF v_event.lease_token = v_token THEN
            RETURN jsonb_build_object('action', 'PROCESS', 'lease_token', v_token);
        ELSE
            RETURN jsonb_build_object('action', 'IGNORE_ACTIVE_LEASE');
        END IF;
    END IF;

    UPDATE public.payment_webhook_events
    SET status = 'Processing',
        lease_token = v_token,
        lease_expires_at = v_expires_at,
        attempts = attempts + 1,
        payload = p_payload
    WHERE event_id = p_event_id;

    RETURN jsonb_build_object('action', 'PROCESS', 'lease_token', v_token);
END;
$$;

CREATE OR REPLACE FUNCTION public.complete_webhook_event_lease(
    p_event_id VARCHAR(128),
    p_lease_token UUID,
    p_status VARCHAR(32),
    p_error TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    UPDATE public.payment_webhook_events
    SET status = p_status,
        lease_token = NULL,
        lease_expires_at = NULL,
        last_error = p_error,
        processed_at = CASE WHEN p_status = 'Processed' THEN clock_timestamp() ELSE processed_at END
    WHERE event_id = p_event_id AND lease_token = p_lease_token;
END;
$$;

-- 15. DURABLE REFUND DISPATCH & FENCING RPCS
CREATE OR REPLACE FUNCTION public.request_payment_refund(
    p_idempotency_key VARCHAR(128),
    p_payment_id UUID,
    p_refund_amount_paise BIGINT,
    p_reason TEXT,
    p_admin_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_admin_role RECORD;
    v_payment RECORD;
    v_completed_paise BIGINT;
    v_pending_paise BIGINT;
    v_refundable_paise BIGINT;
    v_refund_id UUID;
    v_existing_refund RECORD;
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    SELECT * INTO v_admin_role FROM public.admin_user_roles WHERE user_id = p_admin_user_id;
    IF NOT FOUND OR v_admin_role.role NOT IN ('super_admin', 'finance_admin') THEN
        RAISE EXCEPTION 'Unauthorized: Caller does not possess finance administrator role';
    END IF;

    SELECT * INTO v_existing_refund FROM public.payment_refunds WHERE idempotency_key = p_idempotency_key;
    IF FOUND THEN
        IF v_existing_refund.payment_id != p_payment_id OR v_existing_refund.refund_amount_paise != p_refund_amount_paise THEN
            RAISE EXCEPTION 'Idempotency conflict: Key % already exists with differing payment or amount', p_idempotency_key;
        END IF;

        RETURN jsonb_build_object(
            'success', true,
            'status', 'existing',
            'refund_id', v_existing_refund.id,
            'refund_status', v_existing_refund.status,
            'razorpay_refund_id', v_existing_refund.razorpay_refund_id
        );
    END IF;

    SELECT * INTO v_payment FROM public.payments WHERE id = p_payment_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payment % not found', p_payment_id;
    END IF;
    IF v_payment.status NOT IN ('Successful', 'Partially_Refunded', 'Overpaid_Pending_Refund') THEN
        RAISE EXCEPTION 'Cannot refund payment in status %', v_payment.status;
    END IF;

    SELECT 
        COALESCE(SUM(CASE WHEN status = 'Completed' THEN refund_amount_paise ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN status IN ('Authorized', 'Dispatching', 'Dispatch_Pending_Reconciliation', 'Submitted_To_Provider') THEN refund_amount_paise ELSE 0 END), 0)
    INTO v_completed_paise, v_pending_paise
    FROM public.payment_refunds
    WHERE payment_id = p_payment_id;

    v_refundable_paise := v_payment.amount_paise - (v_completed_paise + v_pending_paise);

    IF p_refund_amount_paise > v_refundable_paise THEN
        RAISE EXCEPTION 'Requested refund (% paise) exceeds remaining refundable balance (% paise)', 
            p_refund_amount_paise, v_refundable_paise;
    END IF;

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
        (SELECT owner_id FROM public.bookings WHERE id = v_payment.booking_id),
        p_refund_amount_paise,
        'INR',
        p_reason,
        'Authorized',
        p_admin_user_id
    )
    RETURNING id INTO v_refund_id;

    RETURN jsonb_build_object(
        'success', true,
        'status', 'authorized',
        'refund_id', v_refund_id,
        'remaining_balance_paise', v_refundable_paise - p_refund_amount_paise
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_refund_for_provider_dispatch(
    p_refund_id UUID,
    p_lease_seconds INTEGER DEFAULT 60
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_refund RECORD;
    v_lease_token UUID := gen_random_uuid();
    v_expires_at TIMESTAMPTZ := clock_timestamp() + (p_lease_seconds || ' seconds')::interval;
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    SELECT * INTO v_refund FROM public.payment_refunds WHERE id = p_refund_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Refund record % not found', p_refund_id;
    END IF;

    IF v_refund.status = 'Completed' THEN
        RETURN jsonb_build_object('success', false, 'reason', 'ALREADY_COMPLETED');
    END IF;
    IF v_refund.status = 'Submitted_To_Provider' AND v_refund.razorpay_refund_id IS NOT NULL THEN
        RETURN jsonb_build_object('success', false, 'reason', 'ALREADY_SUBMITTED', 'razorpay_refund_id', v_refund.razorpay_refund_id);
    END IF;

    IF v_refund.status = 'Dispatch_Pending_Reconciliation' OR (v_refund.status = 'Dispatching' AND v_refund.dispatch_attempts > 0) THEN
        RETURN jsonb_build_object(
            'success', false, 
            'reason', 'PENDING_RECONCILIATION_REQUIRED',
            'dispatch_attempts', v_refund.dispatch_attempts
        );
    END IF;

    IF v_refund.status = 'Dispatching' AND v_refund.dispatch_lease_expires_at > clock_timestamp() THEN
        RETURN jsonb_build_object('success', false, 'reason', 'DISPATCH_IN_PROGRESS');
    END IF;

    UPDATE public.payment_refunds
    SET status = 'Dispatching',
        dispatch_lease_token = v_lease_token,
        dispatch_lease_expires_at = v_expires_at,
        dispatch_attempts = dispatch_attempts + 1,
        updated_at = clock_timestamp()
    WHERE id = p_refund_id;

    RETURN jsonb_build_object(
        'success', true,
        'lease_token', v_lease_token,
        'payment_id', v_refund.payment_id,
        'refund_amount_paise', v_refund.refund_amount_paise,
        'idempotency_key', v_refund.idempotency_key
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_refund_dispatch_uncertain(
    p_refund_id UUID,
    p_lease_token UUID,
    p_error_description TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    UPDATE public.payment_refunds
    SET status = 'Dispatch_Pending_Reconciliation',
        dispatch_lease_token = NULL,
        dispatch_lease_expires_at = NULL,
        failure_reason = p_error_description,
        updated_at = clock_timestamp()
    WHERE id = p_refund_id AND dispatch_lease_token = p_lease_token;
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_refund_submitted_to_provider(
    p_refund_id UUID,
    p_lease_token UUID,
    p_razorpay_refund_id VARCHAR(64),
    p_provider_status VARCHAR(32)
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_updated INTEGER;
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    UPDATE public.payment_refunds
    SET status = 'Submitted_To_Provider',
        razorpay_refund_id = p_razorpay_refund_id,
        provider_status = p_provider_status,
        dispatch_lease_token = NULL,
        dispatch_lease_expires_at = NULL,
        updated_at = clock_timestamp()
    WHERE id = p_refund_id 
      AND dispatch_lease_token = p_lease_token;

    GET DIAGNOSTICS v_updated = ROW_COUNT;
    IF v_updated = 0 THEN
        RAISE EXCEPTION 'Fencing token violation: Stale worker update rejected for refund %', p_refund_id;
    END IF;

    RETURN jsonb_build_object('success', true, 'refund_id', p_refund_id, 'status', 'Submitted_To_Provider');
END;
$$;

-- 16. EXACT MATCHING REFUND CONFIRMATION RPC
CREATE OR REPLACE FUNCTION public.record_confirmed_payment_refund(
    p_razorpay_refund_id VARCHAR(64),
    p_razorpay_payment_id VARCHAR(64),
    p_refund_amount_paise BIGINT,
    p_currency VARCHAR(3),
    p_provider_status VARCHAR(32),
    p_matching_refund_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_refund RECORD;
    v_payment RECORD;
    v_settlement RECORD;
    v_commission RECORD;
    v_total_completed_paise BIGINT;
    v_new_payment_status VARCHAR(32);
    v_reversed_comm_paise BIGINT := 0;
    v_reversed_gst_paise BIGINT := 0;
    v_cn_number VARCHAR(64);
BEGIN
    IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Access Denied: service_role required';
    END IF;

    IF p_currency != 'INR' THEN
        RAISE EXCEPTION 'Currency mismatch on refund: %', p_currency;
    END IF;

    IF p_provider_status NOT IN ('processed', 'failed') THEN
        UPDATE public.payment_refunds
        SET provider_status = p_provider_status,
            updated_at = clock_timestamp()
        WHERE razorpay_refund_id = p_razorpay_refund_id;

        RETURN jsonb_build_object('success', true, 'status', 'provider_status_updated_unsettled');
    END IF;

    SELECT * INTO v_refund 
    FROM public.payment_refunds 
    WHERE razorpay_refund_id = p_razorpay_refund_id FOR UPDATE;

    IF NOT FOUND AND p_matching_refund_id IS NOT NULL THEN
        SELECT * INTO v_refund
        FROM public.payment_refunds
        WHERE id = p_matching_refund_id
          AND status IN ('Authorized', 'Dispatching', 'Dispatch_Pending_Reconciliation', 'Submitted_To_Provider')
        FOR UPDATE;

        IF FOUND THEN
            UPDATE public.payment_refunds SET razorpay_refund_id = p_razorpay_refund_id WHERE id = v_refund.id;
        END IF;
    END IF;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Reconciliation Error: No authorized refund found matching ID %', p_razorpay_refund_id;
    END IF;

    IF v_refund.status = 'Completed' THEN
        RETURN jsonb_build_object('success', true, 'status', 'already_completed');
    END IF;

    IF p_provider_status = 'failed' THEN
        UPDATE public.payment_refunds
        SET status = 'Failed',
            provider_status = 'failed',
            failure_reason = 'Provider reported refund failure',
            updated_at = clock_timestamp()
        WHERE id = v_refund.id;

        RETURN jsonb_build_object('success', true, 'status', 'marked_failed');
    END IF;

    SELECT * INTO v_payment FROM public.payments WHERE id = v_refund.payment_id FOR UPDATE;
    IF v_payment.razorpay_id != p_razorpay_payment_id THEN
        RAISE EXCEPTION 'Payment ID mismatch: expected %, received %', v_payment.razorpay_id, p_razorpay_payment_id;
    END IF;
    IF v_refund.refund_amount_paise != p_refund_amount_paise THEN
        RAISE EXCEPTION 'Refund amount mismatch: recorded %, provider reported %', v_refund.refund_amount_paise, p_refund_amount_paise;
    END IF;

    UPDATE public.payment_refunds
    SET status = 'Completed',
        provider_status = 'processed',
        completed_at = clock_timestamp(),
        updated_at = clock_timestamp()
    WHERE id = v_refund.id;

    SELECT COALESCE(SUM(refund_amount_paise), 0) INTO v_total_completed_paise
    FROM public.payment_refunds
    WHERE payment_id = v_payment.id AND status = 'Completed';

    v_new_payment_status := CASE 
        WHEN v_total_completed_paise >= v_payment.amount_paise THEN 'Refunded'
        ELSE 'Partially_Refunded'
    END;

    UPDATE public.payments
    SET status = v_new_payment_status,
        updated_at = clock_timestamp()
    WHERE id = v_payment.id;

    UPDATE public.rent_invoices
    SET amount_paid_paise = GREATEST(0, amount_paid_paise - p_refund_amount_paise),
        status = CASE 
            WHEN (amount_paid_paise - p_refund_amount_paise) <= 0 THEN 'Issued'
            ELSE 'Partially_Paid'
        END,
        updated_at = clock_timestamp()
    WHERE id = v_payment.invoice_id;

    SELECT * INTO v_settlement FROM public.owner_settlements WHERE payment_id = v_payment.id FOR UPDATE;
    IF FOUND THEN
        IF v_settlement.status = 'Pending' THEN
            IF v_new_payment_status = 'Refunded' THEN
                UPDATE public.owner_settlements
                SET status = 'Reversed',
                    failure_reason = 'Payment refunded prior to disbursement',
                    updated_at = clock_timestamp()
                WHERE id = v_settlement.id;
            ELSE
                UPDATE public.owner_settlements
                SET net_payable_paise = GREATEST(0, net_payable_paise - p_refund_amount_paise),
                    updated_at = clock_timestamp()
                WHERE id = v_settlement.id;
            END IF;
        ELSIF v_settlement.status = 'Completed' THEN
            INSERT INTO public.owner_settlement_adjustments (
                settlement_id,
                refund_id,
                owner_id,
                adjustment_type,
                amount_paise,
                status,
                notes
            ) VALUES (
                v_settlement.id,
                v_refund.id,
                v_settlement.owner_id,
                'clawback_debt',
                p_refund_amount_paise,
                'applied',
                'Clawback created for refund ' || p_razorpay_refund_id || ' after owner settlement payout'
            )
            ON CONFLICT (settlement_id, refund_id, adjustment_type) DO NOTHING;
        END IF;
    END IF;

    SELECT * INTO v_commission FROM public.platform_commissions WHERE payment_id = v_payment.id FOR UPDATE;
    IF FOUND AND v_commission.commission_amount_paise > 0 THEN
        v_reversed_comm_paise := ROUND((v_commission.commission_amount_paise * p_refund_amount_paise)::numeric / v_payment.amount_paise);
        v_reversed_gst_paise := ROUND((v_reversed_comm_paise * 18) / 100);
        v_cn_number := 'CN-' || to_char(clock_timestamp(), 'YYYYMMDD') || '-' || substring(p_razorpay_refund_id from 5 for 8);

        INSERT INTO public.platform_commission_adjustments (
            commission_id,
            refund_id,
            reversed_commission_paise,
            reversed_gst_paise,
            credit_note_number
        ) VALUES (
            v_commission.id,
            v_refund.id,
            v_reversed_comm_paise,
            v_reversed_gst_paise,
            v_cn_number
        )
        ON CONFLICT (credit_note_number) DO NOTHING;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'refund_id', v_refund.id,
        'payment_id', v_payment.id,
        'payment_status', v_new_payment_status,
        'total_refunded_paise', v_total_completed_paise
    );
END;
$$;

-- 17. STORAGE SECURITY: UNIFIED STRICT POLICIES
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'verification-documents',
    'verification-documents',
    false,
    5242880,
    ARRAY['image/jpeg', 'image/png', 'application/pdf']
)
ON CONFLICT (id) DO UPDATE 
SET public = false,
    file_size_limit = 5242880,
    allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'application/pdf'];

UPDATE storage.buckets 
SET allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp']
WHERE id = 'room-images';

ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Allow Public Access to room-images bucket"
ON storage.objects FOR SELECT
USING (bucket_id = 'room-images');

CREATE POLICY "Strictly deny verifications in room-images"
ON storage.objects AS RESTRICTIVE
FOR INSERT
TO authenticated
WITH CHECK (
    bucket_id != 'room-images' OR (
        name NOT LIKE 'verifications/%' 
        AND name NOT LIKE '%/verifications/%'
        AND name NOT LIKE '%.pdf'
    )
);

CREATE POLICY "Allow room-images upload"
ON storage.objects FOR INSERT
TO authenticated
WITH CHECK (
    bucket_id = 'room-images'
    AND (storage.foldername(name))[1] IN ('rooms', 'avatars')
);

CREATE POLICY "Private docs: Admin full access"
ON storage.objects FOR ALL
TO authenticated
USING (
    bucket_id = 'verification-documents'
    AND EXISTS (
        SELECT 1 FROM public.admin_user_roles 
        WHERE user_id = auth.uid() 
          AND role IN ('super_admin', 'finance_admin', 'operations_admin', 'support_agent')
    )
)
WITH CHECK (
    bucket_id = 'verification-documents'
    AND EXISTS (
        SELECT 1 FROM public.admin_user_roles 
        WHERE user_id = auth.uid() 
          AND role IN ('super_admin', 'finance_admin', 'operations_admin', 'support_agent')
    )
);

CREATE POLICY "Private docs: Owner select own documents"
ON storage.objects FOR SELECT
TO authenticated
USING (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[1] = auth.uid()::text
);

CREATE POLICY "Private docs: Owner upload own documents"
ON storage.objects FOR INSERT
TO authenticated
WITH CHECK (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[1] = auth.uid()::text
);

CREATE POLICY "Private docs: Owner delete own documents"
ON storage.objects FOR DELETE
TO authenticated
USING (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[1] = auth.uid()::text
);

-- 18. PRIVILEGE MATRIX
REVOKE ALL ON FUNCTION public.create_payment_checkout_reservation FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.attach_order_to_checkout_reservation FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_verified_rent_payment FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.request_payment_refund FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_refund_for_provider_dispatch FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.mark_refund_dispatch_uncertain FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.mark_refund_submitted_to_provider FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_confirmed_payment_refund FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_webhook_event_lease FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.complete_webhook_event_lease FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.create_payment_checkout_reservation TO service_role;
GRANT EXECUTE ON FUNCTION public.attach_order_to_checkout_reservation TO service_role;
GRANT EXECUTE ON FUNCTION public.record_verified_rent_payment TO service_role;
GRANT EXECUTE ON FUNCTION public.request_payment_refund TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_refund_for_provider_dispatch TO service_role;
GRANT EXECUTE ON FUNCTION public.mark_refund_dispatch_uncertain TO service_role;
GRANT EXECUTE ON FUNCTION public.mark_refund_submitted_to_provider TO service_role;
GRANT EXECUTE ON FUNCTION public.record_confirmed_payment_refund TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_webhook_event_lease TO service_role;
GRANT EXECUTE ON FUNCTION public.complete_webhook_event_lease TO service_role;

REVOKE ALL ON public.payments FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.payment_refunds FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.payment_checkout_attempts FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.payment_webhook_events FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.owner_settlements FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.platform_commissions FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.owner_settlement_adjustments FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.platform_commission_adjustments FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.payment_reconciliation_queue FROM PUBLIC, anon, authenticated;

GRANT SELECT ON public.payments TO authenticated;
GRANT SELECT ON public.payment_refunds TO authenticated;
GRANT SELECT ON public.payment_checkout_attempts TO authenticated;
GRANT SELECT ON public.owner_settlements TO authenticated;
GRANT SELECT ON public.owner_settlement_adjustments TO authenticated;

-- 19. SECURITY-BARRIER VIEWS (PII PROTECTION)
-- Public user profile without Aadhaar, passport, or UPI details
CREATE OR REPLACE VIEW public.user_public_profiles
WITH (security_barrier = true)
AS SELECT 
    id,
    name,
    profile_pic,
    preferences,
    saved_rooms,
    username,
    role,
    verified,
    joined_date
FROM public.users;

-- Counterpart contacts for confirmed/active bookings only
CREATE OR REPLACE VIEW public.booking_counterpart_contacts
WITH (security_barrier = true)
AS SELECT 
    b.id AS booking_id,
    b.room_id,
    b.status AS booking_status,
    s.id AS student_id,
    s.name AS student_name,
    s.phone AS student_phone,
    o.id AS owner_id,
    o.name AS owner_name,
    o.phone AS owner_phone
FROM public.bookings b
JOIN public.users s ON s.id = b.student_id
JOIN public.users o ON o.id = b.owner_id
WHERE b.status IN ('Active', 'Approved', 'Completed');

GRANT SELECT ON public.user_public_profiles TO anon, authenticated;
GRANT SELECT ON public.booking_counterpart_contacts TO authenticated;

-- 20. ADMIN HELPER PROCEDURES
CREATE OR REPLACE FUNCTION public.get_current_user_role()
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_admin_role RECORD;
    v_user_role TEXT;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN 'anon';
    END IF;

    SELECT role INTO v_admin_role
    FROM public.admin_user_roles
    WHERE user_id = auth.uid() AND is_active = true
    LIMIT 1;

    IF FOUND THEN
        RETURN v_admin_role.role;
    END IF;

    SELECT role INTO v_user_role
    FROM public.users
    WHERE id = auth.uid();

    RETURN COALESCE(v_user_role, 'student');
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_current_user_role TO authenticated;

COMMIT;

