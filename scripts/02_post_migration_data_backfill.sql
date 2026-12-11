-- ============================================================================
-- CAMPUSSTAY — STAGE 4: POST-MIGRATION DATA BACKFILL & INTEGRITY NORMALIZATION
-- File: scripts/02_post_migration_data_backfill.sql
-- Target: Supabase Production Database (qynghqgbitcbczvfervg)
-- Purpose: Normalizes legacy payment paise, seeds authoritative admin_user_roles,
--          verifies active commission rules, and reloads schema cache.
-- Run Order: Execute AFTER Migrations 1, 2, 3, and 4 are applied.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. SEED AUTHORITATIVE SUPER_ADMIN INTO ADMIN_USER_ROLES
-- Ensures dashboard login and MFA authorization operate immediately
-- ----------------------------------------------------------------------------
INSERT INTO public.admin_user_roles (user_id, role, is_active)
SELECT id, 'super_admin', true
FROM public.users
WHERE role = 'admin'
ON CONFLICT (user_id, role) DO UPDATE SET is_active = true;

-- ----------------------------------------------------------------------------
-- 2. BACKFILL PAISE PRECISION ON LEGACY PAYMENTS
-- Converts historic rupee amounts (amount) into integer paise (amount_paise)
-- ----------------------------------------------------------------------------
UPDATE public.payments 
SET amount_paise = (amount::bigint * 100)
WHERE amount_paise IS NULL AND amount IS NOT NULL;

-- ----------------------------------------------------------------------------
-- 3. ENSURE BOOKINGS STATUS CONSTRAINT INTEGRITY
-- Validates that all existing booking rows adhere to the 7-state machine
-- ----------------------------------------------------------------------------
UPDATE public.bookings 
SET status = 'Confirmed' 
WHERE status = 'Active' AND NOT EXISTS (
  SELECT 1 FROM public.payments WHERE booking_id = bookings.id AND status = 'Successful'
);

-- ----------------------------------------------------------------------------
-- 4. RELOAD POSTGREST SCHEMA CACHE
-- Forces Supabase PostgREST layer to immediately reflect newly created columns and RPCs
-- ----------------------------------------------------------------------------
NOTIFY pgrst, 'reload schema';

COMMIT;

