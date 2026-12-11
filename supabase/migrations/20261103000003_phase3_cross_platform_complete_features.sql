-- ============================================================================
-- CAMPUSSTAY — PHASE 3 DATABASE MIGRATION: CROSS-PLATFORM COMPLETE APPLICATION
-- File: 20261103000003_phase3_cross_platform_complete_features.sql
-- Description: Unifies booking state machine, verified review eligibility,
--              realtime chat sync, event-driven notifications, and privacy policies.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. UNIFIED BOOKING STATE MACHINE SPECIFICATION
-- ----------------------------------------------------------------------------

-- Ensure check constraint on bookings.status covers the complete state machine
ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
ALTER TABLE public.bookings ADD CONSTRAINT bookings_status_check
  CHECK (status IN ('Requested', 'Confirmed', 'Active', 'Rejected', 'Cancelled', 'Exit Requested', 'Completed'));

-- Ensure room reviews count column exists on rooms table
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS reviews_count integer DEFAULT 0;
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS rating numeric DEFAULT 5.0;

-- ----------------------------------------------------------------------------
-- 2. VERIFIED TENANT REVIEW INTEGRITY INVARIANT & TRIGGERS
-- ----------------------------------------------------------------------------

-- Ensure room_reviews table exists with proper schema
CREATE TABLE IF NOT EXISTS public.room_reviews (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  student_name text NOT NULL,
  rating integer NOT NULL CHECK (rating BETWEEN 1 AND 5),
  comment text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- Unique index to prevent duplicate reviews by the same student on the same room
CREATE UNIQUE INDEX IF NOT EXISTS idx_room_reviews_unique_tenant 
  ON public.room_reviews (room_id, student_id);

-- Invariant function: verify that student has or had a legitimate booking before reviewing
CREATE OR REPLACE FUNCTION public.check_review_eligibility_invariant()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_booking_count integer := 0;
BEGIN
  -- Admins bypass verification check
  IF public.is_admin() THEN
    RETURN NEW;
  END IF;

  -- Verify authenticated caller is the student submitting review
  IF auth.uid() IS DISTINCT FROM NEW.student_id THEN
    RAISE EXCEPTION 'Security Policy Violation: Cannot submit a review on behalf of another user';
  END IF;

  -- Verify student has a Confirmed, Active, or Completed booking for this room
  SELECT COUNT(*) INTO v_booking_count
  FROM public.bookings
  WHERE room_id = NEW.room_id
    AND student_id = NEW.student_id
    AND status IN ('Confirmed', 'Active', 'Completed');

  IF v_booking_count = 0 THEN
    RAISE EXCEPTION 'Review Eligibility Error: Only verified tenants with a Confirmed, Active, or Completed booking for this room can submit a review.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_check_review_eligibility ON public.room_reviews;
CREATE TRIGGER trg_check_review_eligibility
  BEFORE INSERT OR UPDATE ON public.room_reviews
  FOR EACH ROW
  EXECUTE FUNCTION public.check_review_eligibility_invariant();

-- Rating aggregator function: automatically update room rating & reviews_count
CREATE OR REPLACE FUNCTION public.sync_room_rating_summary()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_target_room_id uuid;
  v_avg_rating numeric;
  v_count integer;
BEGIN
  v_target_room_id := COALESCE(NEW.room_id, OLD.room_id);

  SELECT 
    COALESCE(ROUND(AVG(rating)::numeric, 1), 5.0),
    COUNT(*)
  INTO v_avg_rating, v_count
  FROM public.room_reviews
  WHERE room_id = v_target_room_id;

  UPDATE public.rooms
  SET rating = v_avg_rating,
      reviews_count = v_count
  WHERE id = v_target_room_id;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_room_rating_summary ON public.room_reviews;
CREATE TRIGGER trg_sync_room_rating_summary
  AFTER INSERT OR UPDATE OR DELETE ON public.room_reviews
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_room_rating_summary();

-- Row-Level Security for room_reviews
ALTER TABLE public.room_reviews ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Room reviews are readable by everyone" ON public.room_reviews;
CREATE POLICY "Room reviews are readable by everyone"
  ON public.room_reviews FOR SELECT
  USING (true);

DROP POLICY IF EXISTS "Eligible students can submit reviews" ON public.room_reviews;
CREATE POLICY "Eligible students can submit reviews"
  ON public.room_reviews FOR INSERT
  WITH CHECK (
    auth.uid() = student_id
    AND (
      public.is_admin()
      OR EXISTS (
        SELECT 1 FROM public.bookings
        WHERE room_id = room_reviews.room_id
          AND student_id = auth.uid()
          AND status IN ('Confirmed', 'Active', 'Completed')
      )
    )
  );

DROP POLICY IF EXISTS "Students can update their own reviews" ON public.room_reviews;
CREATE POLICY "Students can update their own reviews"
  ON public.room_reviews FOR UPDATE
  USING (auth.uid() = student_id OR public.is_admin());

DROP POLICY IF EXISTS "Students can delete their own reviews" ON public.room_reviews;
CREATE POLICY "Students can delete their own reviews"
  ON public.room_reviews FOR DELETE
  USING (auth.uid() = student_id OR public.is_admin());

-- ----------------------------------------------------------------------------
-- 3. REALTIME CHAT METADATA SYNCHRONIZATION TRIGGER
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.sync_chat_last_message()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.chats
  SET last_message = NEW.text,
      last_message_at = NEW.created_at
  WHERE id = NEW.chat_id;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_chat_last_message ON public.messages;
CREATE TRIGGER trg_sync_chat_last_message
  AFTER INSERT ON public.messages
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_chat_last_message();

-- ----------------------------------------------------------------------------
-- 4. SYSTEM-WIDE EVENT NOTIFICATION TRIGGER ON BOOKINGS
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.handle_booking_event_notifications()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_room_title text := 'Property Listing';
  v_student_name text := 'Student';
  v_owner_name text := 'Property Owner';
BEGIN
  -- Retrieve room and user names if available
  SELECT COALESCE(title, 'Property Listing') INTO v_room_title FROM public.rooms WHERE id = NEW.room_id;
  SELECT COALESCE(name, 'Student') INTO v_student_name FROM public.users WHERE id = NEW.student_id;
  SELECT COALESCE(name, 'Property Owner') INTO v_owner_name FROM public.users WHERE id = NEW.owner_id;

  -- Event A: New Booking Requested (INSERT)
  IF (TG_OP = 'INSERT') AND (NEW.status = 'Requested') THEN
    INSERT INTO public.notifications (user_id, type, title, message)
    VALUES (
      NEW.owner_id,
      'booking_requested',
      'New Booking Request',
      v_student_name || ' has submitted a booking request for ' || v_room_title || '.'
    );
    RETURN NEW;
  END IF;

  -- Event B: Booking State Changed (UPDATE)
  IF (TG_OP = 'UPDATE') AND (OLD.status IS DISTINCT FROM NEW.status) THEN
    
    -- Owner Approves -> Confirmed (awaiting payment)
    IF (OLD.status = 'Requested' AND NEW.status = 'Confirmed') THEN
      INSERT INTO public.notifications (user_id, type, title, message)
      VALUES (
        NEW.student_id,
        'booking_confirmed',
        'Booking Approved!',
        'Your booking request for ' || v_room_title || ' was approved. Please complete payment to activate your stay.'
      );
    
    -- Owner or Student Declines / Rejects / Cancels
    ELSIF (OLD.status = 'Requested' AND NEW.status IN ('Cancelled', 'Rejected')) THEN
      INSERT INTO public.notifications (user_id, type, title, message)
      VALUES (
        NEW.student_id,
        'booking_declined',
        'Booking Request Update',
        'Your booking request for ' || v_room_title || ' has been ' || LOWER(NEW.status) || '.'
      );
    
    -- Certified Payment Activates Booking -> Active
    ELSIF (OLD.status <> 'Active' AND NEW.status = 'Active') THEN
      INSERT INTO public.notifications (user_id, type, title, message)
      VALUES (
        NEW.owner_id,
        'booking_activated',
        'Tenant Confirmed & Active',
        'Rent payment certified for ' || v_student_name || ' in ' || v_room_title || '. Booking is now Active.'
      );
      INSERT INTO public.notifications (user_id, type, title, message)
      VALUES (
        NEW.student_id,
        'booking_activated',
        'Welcome to CampusStay!',
        'Your room booking for ' || v_room_title || ' is officially Active. Enjoy your stay!'
      );
    
    -- Student Submits Exit Request -> Exit Requested
    ELSIF (OLD.status = 'Active' AND NEW.status = 'Exit Requested') THEN
      INSERT INTO public.notifications (user_id, type, title, message)
      VALUES (
        NEW.owner_id,
        'exit_requested',
        'Room Exit Request',
        v_student_name || ' has requested to exit room ' || v_room_title || '.'
      );
    
    -- Owner Approves Exit -> Completed
    ELSIF (OLD.status = 'Exit Requested' AND NEW.status = 'Completed') THEN
      INSERT INTO public.notifications (user_id, type, title, message)
      VALUES (
        NEW.student_id,
        'exit_completed',
        'Stay Completed',
        'Your exit from ' || v_room_title || ' has been approved. Your stay is now completed.'
      );
    END IF;

  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_booking_status_notification ON public.bookings;
CREATE TRIGGER trg_booking_status_notification
  AFTER INSERT OR UPDATE OF status ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_booking_event_notifications();

-- ----------------------------------------------------------------------------
-- 5. REALTIME REPLICATION RE-REGISTRATION
-- ----------------------------------------------------------------------------

DO $$
BEGIN
  -- Safely drop old registrations if needed
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.room_reviews; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.complaints; EXCEPTION WHEN others THEN NULL; END;
END $$;

ALTER PUBLICATION supabase_realtime ADD TABLE public.room_reviews;
ALTER PUBLICATION supabase_realtime ADD TABLE public.complaints;

-- Reload PostgREST schema cache
NOTIFY pgrst, 'reload schema';

