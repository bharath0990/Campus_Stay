-- ============================================================================
-- CAMPUSSTAY - ROOM VERIFICATION & SECURITY POLICY UPDATES (RECONSTRUCTED)
-- File: proposed_fixes/recovered_room_verification_and_security_policy_updates.sql
-- Description: Authoritative local reconstruction of the missing Supabase Dashboard
--              SQL Editor query titled "Room Verification & Security Policy Updates".
-- Status: RECONSTRUCTED & HARDENED (Idempotent DDL with explicit guards)
-- ============================================================================

BEGIN;

-- 1. Ensure geolocation columns exist in public.rooms
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS latitude NUMERIC(9, 6);
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS longitude NUMERIC(9, 6);

-- 2. Ensure verified column exists on public.rooms with safe default
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS verified BOOLEAN NOT NULL DEFAULT false;

-- 3. Room Verification Guard Function (Security Definer)
CREATE OR REPLACE FUNCTION public.check_room_update_permissions()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  -- Check if caller possesses administrator privileges
  IF NOT public.is_admin() THEN
    -- Disallow non-admins from altering verified badge status
    IF OLD.verified <> NEW.verified THEN
      RAISE EXCEPTION 'Security Policy Violation: Only administrators can modify room verification status';
    END IF;

    -- Disallow reassignment of room ownership
    IF OLD.owner_id <> NEW.owner_id THEN
      RAISE EXCEPTION 'Security Policy Violation: Cannot reassign room ownership';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- 4. Bind Verification Trigger to public.rooms
DROP TRIGGER IF EXISTS trg_room_verification_guard ON public.rooms;
CREATE TRIGGER trg_room_verification_guard
  BEFORE UPDATE ON public.rooms
  FOR EACH ROW 
  EXECUTE PROCEDURE public.check_room_update_permissions();

-- 5. Secure Room UPDATE Policy (Enforces Owner or Admin)
DROP POLICY IF EXISTS "Owners can update their own rooms" ON public.rooms;
CREATE POLICY "Owners can update their own rooms"
  ON public.rooms FOR UPDATE
  USING (auth.uid() = owner_id OR public.is_admin())
  WITH CHECK (auth.uid() = owner_id OR public.is_admin());

-- 6. Storage Security Policy Updates for Room Images
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'room-images',
  'room-images',
  true,
  10485760, -- 10MB limit
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO NOTHING;

-- Drop permissive storage upload policies
DROP POLICY IF EXISTS "Allow Public Access to room-images bucket" ON storage.objects;
DROP POLICY IF EXISTS "Allow Authenticated Users to Upload" ON storage.objects;
DROP POLICY IF EXISTS "Allow Authenticated Users to Update" ON storage.objects;
DROP POLICY IF EXISTS "Allow Authenticated Users to Delete" ON storage.objects;

-- Recreate isolated storage policies
CREATE POLICY "Allow Public Access to room-images bucket"
  ON storage.objects FOR SELECT
  USING (bucket_id = 'room-images');

CREATE POLICY "Allow Authenticated Users to Upload"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'room-images' 
    AND auth.role() = 'authenticated'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text 
      OR (storage.foldername(name))[1] IN ('rooms', 'avatars', 'chat')
    )
  );

CREATE POLICY "Allow Authenticated Users to Update"
  ON storage.objects FOR UPDATE
  USING (
    bucket_id = 'room-images'
    AND auth.role() = 'authenticated'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR auth.uid() = owner
      OR public.is_admin()
    )
  );

-- 7. Invalidate PostgREST Schema Cache
NOTIFY pgrst, 'reload schema';

COMMIT;

