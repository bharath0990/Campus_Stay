-- ============================================================================
-- CAMPUSSTAY — STAGE 2: PRE-MIGRATION SAFETY & SCHEMA ALIGNMENT HOTFIX
-- File: scripts/01_pre_migration_safety_hotfix.sql
-- Target: Supabase Production Database (qynghqgbitcbczvfervg)
-- Purpose: Resolves function overload collision (Error 42725), closes unauthenticated
--          RPC vulnerability, and aligns existing table schemas before migrations run.
-- Run Order: Execute via Supabase Dashboard SQL Editor or psql BEFORE Migration 1 & 2.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. DROP INSECURE LEGACY 8-PARAMETER FUNCTION OVERLOAD
-- Prevents ERROR 42725 on REVOKE and eliminates unauthenticated PostgREST RPC backdoor
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.record_verified_rent_payment(uuid, uuid, uuid, bigint, text, text, text, text);

-- ----------------------------------------------------------------------------
-- 2. ALIGN OWNER_SETTLEMENTS TABLE
-- Migration 2 moves payment_id/invoice_id to owner_settlement_items; existing table must allow NULL
-- ----------------------------------------------------------------------------
ALTER TABLE public.owner_settlements ALTER COLUMN payment_id DROP NOT NULL;
ALTER TABLE public.owner_settlements ALTER COLUMN invoice_id DROP NOT NULL;

-- Expand status check constraint to encompass all 8 lifecycle states
ALTER TABLE public.owner_settlements DROP CONSTRAINT IF EXISTS owner_settlements_status_check;
ALTER TABLE public.owner_settlements ADD CONSTRAINT owner_settlements_status_check
  CHECK (status IN ('Pending', 'Eligible', 'Processing', 'Submitted', 'Paid', 'Failed', 'Reversed', 'Reconciliation_Required'));

-- ----------------------------------------------------------------------------
-- 3. ALIGN PLATFORM_COMMISSION_RULES TABLE
-- Ensures columns required by Migration 2 exist before inserts occur (Prevents Error 42703)
-- ----------------------------------------------------------------------------
ALTER TABLE public.platform_commission_rules 
  ADD COLUMN IF NOT EXISTS priority integer NOT NULL DEFAULT 100,
  ADD COLUMN IF NOT EXISTS valid_from timestamp with time zone NOT NULL DEFAULT timezone('utc'::text, now()),
  ADD COLUMN IF NOT EXISTS valid_until timestamp with time zone;

-- Ensure the existing active 5% commission rule has highest priority
UPDATE public.platform_commission_rules 
SET priority = 1 
WHERE is_active = true AND (rule_name ILIKE '%5%' OR rate = 5.00);

-- ----------------------------------------------------------------------------
-- 4. ALIGN PAYMENT_REFUNDS TABLE
-- Adds missing columns required for Edge Function worker leases and idempotency
-- ----------------------------------------------------------------------------
ALTER TABLE public.payment_refunds 
  ADD COLUMN IF NOT EXISTS idempotency_key text,
  ADD COLUMN IF NOT EXISTS dispatch_lease_token uuid,
  ADD COLUMN IF NOT EXISTS dispatch_lease_expires_at timestamptz,
  ADD COLUMN IF NOT EXISTS currency text NOT NULL DEFAULT 'INR',
  ADD COLUMN IF NOT EXISTS provider_status text,
  ADD COLUMN IF NOT EXISTS failure_reason text,
  ADD COLUMN IF NOT EXISTS dispatch_attempts integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now());

-- Add partial unique index for idempotency_key where present
CREATE UNIQUE INDEX IF NOT EXISTS idx_payment_refunds_idempotency_key 
  ON public.payment_refunds (idempotency_key) 
  WHERE idempotency_key IS NOT NULL;

-- ----------------------------------------------------------------------------
-- 5. ALIGN PAYMENT_WEBHOOK_EVENTS TABLE
-- Adds missing columns required for distributed webhook lease locking
-- ----------------------------------------------------------------------------
ALTER TABLE public.payment_webhook_events 
  ADD COLUMN IF NOT EXISTS lease_token uuid,
  ADD COLUMN IF NOT EXISTS lease_expires_at timestamptz,
  ADD COLUMN IF NOT EXISTS attempts integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_error text,
  ADD COLUMN IF NOT EXISTS received_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now());

-- ----------------------------------------------------------------------------
-- 6. VERIFY NO DUPLICATE ROOM REVIEWS
-- Removes any legacy accidental duplicate reviews before unique index is applied in Migration 3
-- ----------------------------------------------------------------------------
DELETE FROM public.room_reviews a
USING public.room_reviews b
WHERE a.id < b.id 
  AND a.room_id = b.room_id 
  AND a.student_id = b.student_id;

COMMIT;

