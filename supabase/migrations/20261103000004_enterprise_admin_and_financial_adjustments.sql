-- ============================================================================
-- CAMPUSSTAY — PROPOSED FORWARD-ONLY MIGRATION: ENTERPRISE ADMIN & FINANCIAL ADJUSTMENTS
-- Migration: 20261103000004_enterprise_admin_and_financial_adjustments.sql
-- Description: Consolidates standalone features (admin invitations, audit logs,
--              commission credit notes, reconciliation queue, payments metadata)
--              without modifying or re-running prior canonical migrations.
-- Status: PROPOSED FORWARD-ONLY MIGRATION (Awaiting User Approval — DO NOT AUTO-EXECUTE)
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. ENTERPRISE ADMIN INVITATIONS & AUDIT LOGGING
-- ----------------------------------------------------------------------------

-- Admin Invitations Table
CREATE TABLE IF NOT EXISTS public.admin_invitations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email varchar(255) NOT NULL UNIQUE,
    role varchar(32) NOT NULL CHECK (role IN ('super_admin', 'finance_admin', 'operations_admin', 'support_agent', 'verification_admin')),
    token uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
    invited_by uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    expires_at timestamptz NOT NULL DEFAULT (timezone('utc'::text, now()) + INTERVAL '7 days'),
    accepted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

ALTER TABLE public.admin_invitations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins can view all invitations" ON public.admin_invitations;
CREATE POLICY "Admins can view all invitations"
    ON public.admin_invitations FOR SELECT
    USING (public.is_admin());

DROP POLICY IF EXISTS "Super admins can manage invitations" ON public.admin_invitations;
CREATE POLICY "Super admins can manage invitations"
    ON public.admin_invitations FOR ALL
    USING (
        EXISTS (
            SELECT 1 FROM public.admin_user_roles
            WHERE user_id = auth.uid() AND role = 'super_admin' AND is_active = true
        )
    );

-- Admin Bootstrap State Table (Single-Row Enforcement)
CREATE TABLE IF NOT EXISTS public.admin_bootstrap_state (
    id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    is_bootstrapped boolean NOT NULL DEFAULT false,
    bootstrapped_at timestamptz,
    super_admin_id uuid REFERENCES public.users(id) ON DELETE SET NULL
);

INSERT INTO public.admin_bootstrap_state (id, is_bootstrapped)
VALUES (1, false)
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.admin_bootstrap_state ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin bootstrap state viewable by authenticated" ON public.admin_bootstrap_state;
CREATE POLICY "Admin bootstrap state viewable by authenticated"
    ON public.admin_bootstrap_state FOR SELECT
    TO authenticated
    USING (true);

-- Admin Audit Logs Table
CREATE TABLE IF NOT EXISTS public.admin_audit_logs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    admin_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    action varchar(64) NOT NULL,
    target_entity varchar(64) NOT NULL,
    target_id uuid,
    details jsonb NOT NULL DEFAULT '{}'::jsonb,
    ip_address varchar(45),
    created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

ALTER TABLE public.admin_audit_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins can view audit logs" ON public.admin_audit_logs;
CREATE POLICY "Admins can view audit logs"
    ON public.admin_audit_logs FOR SELECT
    USING (public.is_admin());

DROP POLICY IF EXISTS "Service role can insert audit logs" ON public.admin_audit_logs;
CREATE POLICY "Service role can insert audit logs"
    ON public.admin_audit_logs FOR INSERT
    WITH CHECK (auth.role() = 'service_role' OR public.is_admin());

-- ----------------------------------------------------------------------------
-- 2. COMMISSION ADJUSTMENTS (CREDIT NOTES) LEDGER
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.platform_commission_adjustments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    commission_id uuid NOT NULL REFERENCES public.platform_commissions(id) ON DELETE RESTRICT,
    refund_id uuid NOT NULL REFERENCES public.payment_refunds(id) ON DELETE RESTRICT,
    reversed_commission_paise bigint NOT NULL CHECK (reversed_commission_paise >= 0),
    reversed_gst_paise bigint NOT NULL CHECK (reversed_gst_paise >= 0),
    credit_note_number varchar(64) NOT NULL UNIQUE,
    created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

ALTER TABLE public.platform_commission_adjustments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Commission adjustments viewable by admins" ON public.platform_commission_adjustments;
CREATE POLICY "Commission adjustments viewable by admins"
    ON public.platform_commission_adjustments FOR SELECT
    USING (public.is_admin());

-- ----------------------------------------------------------------------------
-- 3. OVERPAYMENT & LATE CAPTURE RECONCILIATION QUEUE
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.payment_reconciliation_queue (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id uuid NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
    checkout_attempt_id uuid REFERENCES public.payment_checkout_attempts(id) ON DELETE RESTRICT,
    reconciliation_type varchar(32) NOT NULL CHECK (reconciliation_type IN ('overpayment', 'late_capture_refund', 'unassigned_funds')),
    excess_amount_paise bigint NOT NULL CHECK (excess_amount_paise > 0),
    status varchar(32) NOT NULL DEFAULT 'Queued' CHECK (status IN ('Queued', 'Refund_Authorized', 'Reconciled', 'Ignored')),
    target_refund_id uuid REFERENCES public.payment_refunds(id) ON DELETE SET NULL,
    notes text,
    created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

ALTER TABLE public.payment_reconciliation_queue ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Reconciliation queue viewable by admins" ON public.payment_reconciliation_queue;
CREATE POLICY "Reconciliation queue viewable by admins"
    ON public.payment_reconciliation_queue FOR SELECT
    USING (public.is_admin());

DROP POLICY IF EXISTS "Reconciliation queue manageable by admins" ON public.payment_reconciliation_queue;
CREATE POLICY "Reconciliation queue manageable by admins"
    ON public.payment_reconciliation_queue FOR ALL
    USING (public.is_admin());

-- ----------------------------------------------------------------------------
-- 4. PAYMENTS TABLE FORWARD METADATA ENHANCEMENT
-- ----------------------------------------------------------------------------

ALTER TABLE public.payments 
    ADD COLUMN IF NOT EXISTS checkout_attempt_id uuid REFERENCES public.payment_checkout_attempts(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS used_for_activation boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS provider_payment_status varchar(32) DEFAULT 'captured';

-- ----------------------------------------------------------------------------
-- 5. CURRENT USER ROLE HELPER PROCEDURE
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_current_user_role()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_admin_role record;
    v_user_role text;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN 'anon';
    END IF;

    -- 1. Check authoritative admin roles first
    SELECT role INTO v_admin_role
    FROM public.admin_user_roles
    WHERE user_id = auth.uid() AND is_active = true
    LIMIT 1;

    IF FOUND THEN
        RETURN v_admin_role.role;
    END IF;

    -- 2. Fall back to users table role
    SELECT role INTO v_user_role
    FROM public.users
    WHERE id = auth.uid();

    RETURN COALESCE(v_user_role, 'student');
END;
$$;

REVOKE ALL ON FUNCTION public.get_current_user_role() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_current_user_role() TO authenticated;

-- Reload schema cache
NOTIFY pgrst, 'reload schema';

COMMIT;

