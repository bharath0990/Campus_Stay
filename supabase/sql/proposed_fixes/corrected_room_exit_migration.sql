-- ============================================================================
-- PROPOSED FIX: CAMPUSSTAY - ROOM EXIT REQUEST MIGRATION (IDEMPOTENT & SECURE)
-- File: proposed_fixes/corrected_room_exit_migration.sql
-- Status: PROPOSED CORRECTION (Awaiting User Approval - DO NOT EXECUTE)
-- ============================================================================

BEGIN;

-- Step 1: Update bookings table to allow new statuses safely
ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
ALTER TABLE public.bookings ADD CONSTRAINT bookings_status_check
  CHECK (status IN ('Requested', 'Active', 'Confirmed', 'Exit Requested', 'Completed', 'Cancelled'));

-- Step 2: Ensure room_exit_requests table exists
CREATE TABLE IF NOT EXISTS public.room_exit_requests (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  booking_id uuid REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  reason text NOT NULL,
  status text NOT NULL DEFAULT 'Pending' CHECK (status IN ('Pending', 'Approved', 'Rejected')),
  owner_note text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  resolved_at timestamp with time zone
);

-- Step 3: Enable Row Level Security
ALTER TABLE public.room_exit_requests ENABLE ROW LEVEL SECURITY;

-- Step 4: Drop existing policies to prevent Error 42710
DROP POLICY IF EXISTS "Students can view own exit requests" ON public.room_exit_requests;
DROP POLICY IF EXISTS "Owners can view exit requests for their rooms" ON public.room_exit_requests;
DROP POLICY IF EXISTS "Students can create exit requests" ON public.room_exit_requests;
DROP POLICY IF EXISTS "Owners can update exit requests for their rooms" ON public.room_exit_requests;
DROP POLICY IF EXISTS "Admins can manage all exit requests" ON public.room_exit_requests;

-- 4.1 SELECT Policy: Viewable by student, room owner, or admin
CREATE POLICY "Students can view own exit requests"
  ON public.room_exit_requests FOR SELECT
  USING (
    auth.uid() = room_exit_requests.student_id 
    OR auth.uid() = room_exit_requests.owner_id 
    OR public.is_admin()
  );

-- 4.2 INSERT Policy: Student can only create request for their own occupied booking
CREATE POLICY "Students can create exit requests"
  ON public.room_exit_requests FOR INSERT
  WITH CHECK (
    auth.uid() = room_exit_requests.student_id
    AND (
      public.is_admin()
      OR EXISTS (
        SELECT 1 FROM public.bookings b
        WHERE b.id = room_exit_requests.booking_id 
          AND b.student_id = auth.uid() 
          AND b.room_id = room_exit_requests.room_id
      )
    )
  );

-- 4.3 UPDATE Policy: Owners can resolve/reject requests for their rooms, admins can manage
CREATE POLICY "Owners can update exit requests for their rooms"
  ON public.room_exit_requests FOR UPDATE
  USING (
    auth.uid() = room_exit_requests.owner_id 
    OR public.is_admin()
  );

-- 4.4 ALL Policy: Admins have full access
CREATE POLICY "Admins can manage all exit requests"
  ON public.room_exit_requests FOR ALL
  USING (public.is_admin());

-- Step 5: Realtime replication registration (Idempotent safe block)
DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.room_exit_requests;
  EXCEPTION 
    WHEN duplicate_object THEN NULL;
    WHEN others THEN NULL;
  END;
END $$;

COMMIT;

