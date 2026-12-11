-- ============================================================================
-- CAMPUSSTAY: PHASE 1 CRITICAL SECURITY & DATABASE INTEGRITY REMEDIATION
-- Migration Version: 20261103000001
-- Scope:
--   1. DEF-FIN-01: Eliminate Client Payment Forgery & Unsafe Booking Auto-Activation
--   2. DEF-SEC-02: Protect User Personal Information (PII) & Public Discovery Views
--   3. DEF-SEC-03: Storage Security & Strict Object Isolation
--   4. DEF-SEC-07: Harden SECURITY DEFINER search_path across all functions
--   5. DEF-DB-03 / DEF-DB-04: Prevent Room Self-Verification & Booking Manipulation
-- ============================================================================

-- Ensure required cryptographic extensions
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. DEF-SEC-07: HARDEN ALL SECURITY DEFINER FUNCTIONS WITH EXPLICIT SEARCH_PATH
-- ============================================================================

-- Ensure admin role table exists for deterministic role checks (DEF-DEP-01 remediation)
CREATE TABLE IF NOT EXISTS public.admin_user_roles (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  role text NOT NULL CHECK (role IN ('super_admin', 'finance_admin', 'operations_admin', 'support_admin')),
  is_active boolean DEFAULT true NOT NULL,
  assigned_by uuid REFERENCES public.users(id),
  assigned_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  UNIQUE (user_id, role)
);
ALTER TABLE public.admin_user_roles ENABLE ROW LEVEL SECURITY;

-- 1.1 Helper: Check if current authenticated user is an administrator
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_is_admin boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN false;
  END IF;

  -- 1. Check admin_user_roles with safe dynamic execution (prevents static relation dependency errors)
  IF EXISTS (
    SELECT 1 FROM information_schema.tables 
    WHERE table_schema = 'public' AND table_name = 'admin_user_roles'
  ) THEN
    EXECUTE 'SELECT EXISTS (
      SELECT 1 FROM public.admin_user_roles
      WHERE user_id = $1 
        AND is_active = true 
        AND role IN (''super_admin'', ''finance_admin'', ''operations_admin'')
    )'
    INTO v_is_admin
    USING auth.uid();

    IF v_is_admin THEN
      RETURN true;
    END IF;
  END IF;

  -- 2. Fallback to public.users legacy role column
  SELECT EXISTS (
    SELECT 1 FROM public.users
    WHERE id = auth.uid() 
      AND role = 'admin' 
      AND coalesce(blocked, false) = false
  ) INTO v_is_admin;

  RETURN coalesce(v_is_admin, false);
END;
$$;

-- 1.2 Helper: Fetch active room IDs for a student (prevents RLS recursion)
CREATE OR REPLACE FUNCTION public.get_user_room_ids(user_id uuid)
RETURNS SETOF uuid
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
STABLE
AS $$
  SELECT room_id FROM public.bookings
  WHERE student_id = user_id AND status IN ('Active', 'Confirmed');
$$;

-- 1.3 Trigger: Check user profile updates (forbids self-escalation)
CREATE OR REPLACE FUNCTION public.check_user_role_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_admin() THEN
    IF old.role <> new.role THEN
      RAISE EXCEPTION 'Security Policy Violation: Unauthorized modification of role column';
    END IF;
    IF old.verified <> new.verified THEN
      RAISE EXCEPTION 'Security Policy Violation: Unauthorized modification of verified column';
    END IF;
    IF old.trust_score <> new.trust_score THEN
      RAISE EXCEPTION 'Security Policy Violation: Unauthorized modification of trust_score column';
    END IF;
    IF coalesce(old.blocked, false) <> coalesce(new.blocked, false) THEN
      RAISE EXCEPTION 'Security Policy Violation: Unauthorized modification of blocked column';
    END IF;
  END IF;
  RETURN new;
END;
$$;

-- Re-apply trigger to users table
DROP TRIGGER IF EXISTS on_user_profile_update ON public.users;
CREATE TRIGGER on_user_profile_update
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE PROCEDURE public.check_user_role_update();


-- ============================================================================
-- 2. DEF-FIN-01: ELIMINATE CLIENT PAYMENT FORGERY & SECURE BOOKING ACTIVATION
-- ============================================================================

-- 2.1 Revoke direct client INSERT, UPDATE, and DELETE privileges on public.payments
-- Payments must strictly be inserted/updated by verified Edge Functions using service_role
ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS currency text DEFAULT 'INR' NOT NULL;
REVOKE INSERT, UPDATE, DELETE ON public.payments FROM anon, authenticated;
GRANT SELECT ON public.payments TO authenticated;

-- 2.2 Drop permissive client INSERT policy on payments
DROP POLICY IF EXISTS "Students can register payments" ON public.payments;
DROP POLICY IF EXISTS "Students can insert their own payments" ON public.payments;

-- 2.3 Ensure payments SELECT policy allows only the paying student, property owner, or admin
DROP POLICY IF EXISTS "Payments are viewable by paying student, landlord, or admin" ON public.payments;
CREATE POLICY "Payments are viewable by paying student, landlord, or admin"
  ON public.payments FOR SELECT
  USING (
    auth.uid() = student_id 
    OR EXISTS (
      SELECT 1 FROM public.bookings b
      WHERE b.id = booking_id AND b.owner_id = auth.uid()
    ) 
    OR public.is_admin()
  );

-- 2.4 Drop insecure database trigger that automatically activated bookings on client payment insert
DROP TRIGGER IF EXISTS on_payment_success ON public.payments;
DROP FUNCTION IF EXISTS public.handle_payment_success();

-- 2.5 Ensure strengthened invariant trigger on bookings to prevent premature or unverified activation
CREATE OR REPLACE FUNCTION public.check_booking_activation_invariant()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_certified_count integer := 0;
  v_certified_sum bigint := 0;
  v_required_paise bigint := 0;
BEGIN
  -- 1. Disallow arbitrary rent modifications after booking creation by non-admins
  IF OLD.rent <> NEW.rent AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Security Policy Violation: Rent cannot be modified on an existing booking';
  END IF;

  -- 2. Allow legitimate owner approval: Requested -> Confirmed (does NOT activate booking)
  IF OLD.status = 'Requested' AND NEW.status = 'Confirmed' THEN
    RETURN NEW;
  END IF;

  -- 3. Allow cancellation / decline from pending states
  IF OLD.status IN ('Requested', 'Confirmed') AND NEW.status = 'Cancelled' THEN
    RETURN NEW;
  END IF;

  -- 4. Allow legitimate tenancy exit request workflows
  IF OLD.status = 'Active' AND NEW.status = 'Exit Requested' THEN
    RETURN NEW;
  END IF;

  IF OLD.status = 'Exit Requested' AND NEW.status IN ('Active', 'Completed') THEN
    RETURN NEW;
  END IF;

  -- 5. Transition to 'Active' strictly requires verified payment certification
  IF NEW.status = 'Active' AND OLD.status <> 'Active' THEN
    IF NOT public.is_admin() AND (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
      v_required_paise := coalesce(NEW.rent, 0) * 100;

      SELECT 
        count(*),
        coalesce(sum(amount * 100), 0)
      INTO
        v_certified_count,
        v_certified_sum
      FROM public.payments p
      WHERE p.booking_id = NEW.id 
        AND p.student_id = NEW.student_id
        AND p.status = 'Successful'
        AND p.currency = 'INR';

      IF v_certified_count = 0 THEN
        RAISE EXCEPTION 'Security Policy Violation: Booking cannot be activated without verified payment (no successful payment found for booking %)', NEW.id;
      END IF;

      -- Enforce payment amount coverage (prevent partial payment bypass)
      IF v_required_paise > 0 AND v_certified_sum < v_required_paise THEN
        RAISE EXCEPTION 'Security Policy Violation: Insufficient payment for booking activation. Required: % paise, Certified: % paise', v_required_paise, v_certified_sum;
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_booking_activation_invariant ON public.bookings;
CREATE TRIGGER trg_booking_activation_invariant
  BEFORE UPDATE ON public.bookings
  FOR EACH ROW EXECUTE PROCEDURE public.check_booking_activation_invariant();

-- 2.6 Authoritative RPC for server-side payment certification & atomic activation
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
  v_payment_id uuid;
  v_amount_rupees integer;
BEGIN
  -- Verify caller is service_role or admin
  IF NOT public.is_admin() AND (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Security Policy Violation: record_verified_rent_payment is restricted to service_role';
  END IF;

  -- Input validations
  IF p_booking_id IS NULL OR p_student_id IS NULL OR p_amount_paise IS NULL OR p_razorpay_payment_id IS NULL THEN
    RAISE EXCEPTION 'Missing mandatory payment certification parameters';
  END IF;

  IF coalesce(p_currency, 'INR') <> 'INR' THEN
    RAISE EXCEPTION 'Unsupported payment currency: %', p_currency;
  END IF;

  -- Check idempotent duplicate payment record
  SELECT id INTO v_payment_id FROM public.payments WHERE razorpay_id = p_razorpay_payment_id;
  IF v_payment_id IS NOT NULL THEN
    RETURN jsonb_build_object(
      'success', true,
      'payment_id', v_payment_id,
      'duplicate', true,
      'booking_activated', true
    );
  END IF;

  -- Validate booking existence and student ownership
  SELECT * INTO v_booking FROM public.bookings WHERE id = p_booking_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Booking not found: %', p_booking_id;
  END IF;

  IF v_booking.student_id <> p_student_id THEN
    RAISE EXCEPTION 'Student ID mismatch on booking %', p_booking_id;
  END IF;

  v_amount_rupees := (p_amount_paise / 100)::integer;

  -- Insert certified payment
  INSERT INTO public.payments (
    booking_id,
    student_id,
    amount,
    method,
    status,
    razorpay_id,
    receipt,
    created_at
  ) VALUES (
    p_booking_id,
    p_student_id,
    v_amount_rupees,
    coalesce(p_method, 'Razorpay Gateway'),
    'Successful',
    p_razorpay_payment_id,
    'rec_' || p_razorpay_payment_id,
    timezone('utc'::text, now())
  ) RETURNING id INTO v_payment_id;

  -- Atomically activate booking
  UPDATE public.bookings
  SET status = 'Active',
      updated_at = timezone('utc'::text, now())
  WHERE id = p_booking_id;

  RETURN jsonb_build_object(
    'success', true,
    'payment_id', v_payment_id,
    'applied_paise', p_amount_paise,
    'booking_activated', true
  );
END;
$$;

-- Restrict RPC strictly to service_role
REVOKE ALL ON FUNCTION public.record_verified_rent_payment FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_verified_rent_payment TO service_role;


-- ============================================================================
-- 3. DEF-SEC-02: PROTECT USER PERSONAL INFORMATION (PII)
-- ============================================================================

-- 3.1 Revoke open access from anon on public.users
REVOKE ALL ON public.users FROM anon;
REVOKE SELECT ON public.users FROM anon;
GRANT SELECT, UPDATE ON public.users TO authenticated;

-- 3.2 Drop overly permissive SELECT policies on public.users
DROP POLICY IF EXISTS "Users profiles are viewable by everyone" ON public.users;
DROP POLICY IF EXISTS "Users profiles are viewable by authenticated users" ON public.users;

-- 3.3 Create hardened owner/admin-only SELECT policy on public.users
CREATE POLICY "Users can view own profile or admins can view all"
  ON public.users FOR SELECT
  USING (auth.uid() = id OR public.is_admin());

-- 3.4 Create public discovery view with security barrier (EXCLUDES phone, email, verification_docs, upi_id)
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
  trust_score,
  joined_date
FROM public.users;

GRANT SELECT ON public.user_public_profiles TO anon, authenticated;

-- 3.5 Create counterpart contact view strictly for confirmed/active/completed bookings
CREATE OR REPLACE VIEW public.booking_counterpart_contacts
WITH (security_barrier = true)
AS SELECT 
  b.id AS booking_id,
  b.room_id,
  b.status AS booking_status,
  s.id AS student_id,
  s.name AS student_name,
  s.phone AS student_phone,
  s.email AS student_email,
  o.id AS owner_id,
  o.name AS owner_name,
  o.phone AS owner_phone,
  o.email AS owner_email
FROM public.bookings b
JOIN public.users s ON s.id = b.student_id
JOIN public.users o ON o.id = b.owner_id
WHERE (auth.uid() = s.id OR auth.uid() = o.id OR public.is_admin())
  AND b.status IN ('Active', 'Confirmed', 'Completed');

GRANT SELECT ON public.booking_counterpart_contacts TO authenticated;


-- ============================================================================
-- 4. DEF-SEC-03: STORAGE BUCKETS & ISOLATED RLS POLICIES
-- ============================================================================

-- 4.1 Ensure buckets exist with appropriate public/private flags and size limits
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'room-images',
  'room-images',
  true,
  10485760, -- 10MB limit
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE 
SET public = true,
    file_size_limit = 10485760,
    allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp'];

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'verification-documents',
  'verification-documents',
  false, -- STRICTLY PRIVATE
  10485760, -- 10MB limit
  ARRAY['image/jpeg', 'image/png', 'application/pdf']
)
ON CONFLICT (id) DO UPDATE 
SET public = false,
    file_size_limit = 10485760,
    allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'application/pdf'];

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'lease-documents',
  'lease-documents',
  false, -- STRICTLY PRIVATE
  10485760, -- 10MB limit
  ARRAY['image/png', 'application/pdf']
)
ON CONFLICT (id) DO UPDATE 
SET public = false,
    file_size_limit = 10485760,
    allowed_mime_types = ARRAY['image/png', 'application/pdf'];

-- 4.2 Enable RLS on storage.objects
DO $$ BEGIN ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY; EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 4.3 Drop dangerous permissive storage policies
DROP POLICY IF EXISTS "Allow Authenticated Users to Update" ON storage.objects;
DROP POLICY IF EXISTS "Allow Authenticated Users to Delete" ON storage.objects;
DROP POLICY IF EXISTS "Allow Authenticated Users to Upload" ON storage.objects;
DROP POLICY IF EXISTS "Allow Public Access to room-images bucket" ON storage.objects;
DROP POLICY IF EXISTS "Allow Owners to Update Their Images" ON storage.objects;
DROP POLICY IF EXISTS "Allow Owners to Delete Their Images" ON storage.objects;
DROP POLICY IF EXISTS "Allow room-images upload" ON storage.objects;
DROP POLICY IF EXISTS "Strictly deny verifications in room-images" ON storage.objects;
DROP POLICY IF EXISTS "verification-docs: view" ON storage.objects;
DROP POLICY IF EXISTS "verification-docs: upload" ON storage.objects;
DROP POLICY IF EXISTS "lease-docs: view" ON storage.objects;
DROP POLICY IF EXISTS "lease-docs: upload" ON storage.objects;

-- 4.4 SELECT Policies
-- Public images in room-images are viewable by anyone
CREATE POLICY "room-images: public view"
  ON storage.objects FOR SELECT
  USING (bucket_id = 'room-images');

-- Verification docs readable only by file owner or admin
CREATE POLICY "verification-docs: view"
  ON storage.objects FOR SELECT
  USING (
    bucket_id = 'verification-documents'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text 
      OR auth.uid() = owner 
      OR public.is_admin()
    )
  );

-- Lease contracts readable only by tenant student, confirmed room owner, or admin
CREATE POLICY "lease-docs: view"
  ON storage.objects FOR SELECT
  USING (
    bucket_id = 'lease-documents'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text 
      OR auth.uid() = owner 
      OR public.is_admin()
      OR EXISTS (
        SELECT 1 FROM public.bookings b
        WHERE b.student_id::text = (storage.foldername(name))[1]
          AND b.owner_id = auth.uid()
          AND b.status IN ('Confirmed', 'Active', 'Completed')
      )
    )
  );

-- 4.5 INSERT Policies
-- room-images: user uploads to their own user-id folder, rooms/{owner_id}/, chat/{user_id}/, or avatars/
CREATE POLICY "room-images: isolated upload"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'room-images' 
    AND auth.role() = 'authenticated'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text 
      OR (
        (storage.foldername(name))[1] = 'rooms'
        AND (
          (storage.foldername(name))[2] = auth.uid()::text
          OR (storage.foldername(name))[2] IS NULL
          OR public.is_admin()
        )
      )
      OR (
        (storage.foldername(name))[1] = 'chat'
        AND (
          (storage.foldername(name))[2] = auth.uid()::text
          OR public.is_admin()
        )
      )
      OR (
        (storage.foldername(name))[1] = 'avatars'
        AND (
          (storage.foldername(name))[2] = auth.uid()::text
          OR name LIKE 'avatars/' || auth.uid()::text || '%'
          OR public.is_admin()
        )
      )
    )
  );

-- verification-documents: isolated upload to user's own folder
CREATE POLICY "verification-docs: isolated upload"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'verification-documents'
    AND auth.role() = 'authenticated'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

-- lease-documents: isolated upload to user's own folder
CREATE POLICY "lease-docs: isolated upload"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'lease-documents'
    AND auth.role() = 'authenticated'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

-- 4.6 UPDATE & DELETE Policies: Owner-isolated only
CREATE POLICY "storage: owner isolated update"
  ON storage.objects FOR UPDATE
  USING (
    auth.role() = 'authenticated'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR (
        (storage.foldername(name))[1] IN ('rooms', 'chat', 'avatars')
        AND (storage.foldername(name))[2] = auth.uid()::text
      )
      OR auth.uid() = owner
      OR public.is_admin()
    )
  );

CREATE POLICY "storage: owner isolated delete"
  ON storage.objects FOR DELETE
  USING (
    auth.role() = 'authenticated'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR (
        (storage.foldername(name))[1] IN ('rooms', 'chat', 'avatars')
        AND (storage.foldername(name))[2] = auth.uid()::text
      )
      OR auth.uid() = owner
      OR public.is_admin()
    )
  );


-- ============================================================================
-- 5. DEF-DB-03: PREVENT PROPERTY OWNERS FROM SELF-VERIFYING ROOMS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.check_room_update_permissions()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_admin() THEN
    IF OLD.verified <> NEW.verified THEN
      RAISE EXCEPTION 'Security Policy Violation: Only administrators can modify room verification status';
    END IF;
    IF OLD.owner_id <> NEW.owner_id THEN
      RAISE EXCEPTION 'Security Policy Violation: Cannot reassign room ownership';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_room_verification_guard ON public.rooms;
CREATE TRIGGER trg_room_verification_guard
  BEFORE UPDATE ON public.rooms
  FOR EACH ROW EXECUTE PROCEDURE public.check_room_update_permissions();


-- ============================================================================
-- 6. DEF-SEC-06: PREVENT NOTIFICATION IMPERSONATION
-- ============================================================================

-- Notifications can only be created by system/triggers (service_role) or admins
DROP POLICY IF EXISTS "Notifications can be inserted by authenticated users" ON public.notifications;
DROP POLICY IF EXISTS "Notifications can be inserted by anyone authenticated" ON public.notifications;

CREATE POLICY "Notifications insertable only by admin or service_role"
  ON public.notifications FOR INSERT
  WITH CHECK (
    public.is_admin() 
    OR (auth.jwt()->>'role') = 'service_role'
    OR auth.uid() = user_id -- Self-notifications allowed
  );
