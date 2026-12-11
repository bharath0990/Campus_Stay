-- =============================================================
-- CAMPUSSTAY: Database Triggers & Stored Functions (Hardened)
-- =============================================================

-- 1. Sync auth.users with public.users on signup
-- SECURITY: Disallows self-escalation to admin role via client metadata or open domain patterns
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER 
LANGUAGE plpgsql 
SECURITY DEFINER 
SET search_path = public, pg_temp
AS $$
DECLARE
  default_role text;
  username_base text;
  unique_username text;
BEGIN
  -- Determine role based on metadata (defaults to 'student')
  default_role := coalesce(new.raw_user_meta_data->>'role', 'student');
  
  -- Explicitly forbid self-assignment of 'admin' role through client signup
  IF default_role = 'admin' THEN
    default_role := 'student';
  END IF;

  -- Ensure role is valid
  IF default_role NOT IN ('student', 'owner') THEN
    default_role := 'student';
  END IF;

  -- Format username
  username_base := lower(regexp_replace(coalesce(new.raw_user_meta_data->>'name', split_part(new.email, '@', 1)), '[^a-zA-Z0-9]', '', 'g'));
  IF length(username_base) = 0 THEN
    username_base := 'user';
  END IF;
  unique_username := username_base || '_' || substring(new.id::text, 1, 5);

  INSERT INTO public.users (
    id,
    name,
    email,
    phone,
    role,
    profile_pic,
    verified,
    trust_score,
    username,
    blocked
  ) VALUES (
    new.id,
    coalesce(new.raw_user_meta_data->>'name', split_part(new.email, '@', 1)),
    new.email,
    coalesce(new.raw_user_meta_data->>'phone', new.phone, ''),
    default_role,
    coalesce(
      new.raw_user_meta_data->>'avatar_url',
      new.raw_user_meta_data->>'picture',
      'https://api.dicebear.com/7.x/adventurer/png?seed=' || new.id
    ),
    false,
    85,
    unique_username,
    false
  )
  ON CONFLICT (id) DO UPDATE SET
    name = EXCLUDED.name,
    email = EXCLUDED.email,
    phone = COALESCE(NULLIF(EXCLUDED.phone, ''), public.users.phone);

  -- Create welcome notification
  INSERT INTO public.notifications (user_id, type, title, message)
  VALUES (
    new.id,
    'system',
    'Welcome to CampusStay!',
    'Your profile has been created successfully as a ' || default_role || '.'
  );

  RETURN new;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE PROCEDURE public.handle_new_user();


-- 2. Maintenance SLA escalation handler
CREATE OR REPLACE FUNCTION public.escalate_ticket_sla()
RETURNS TRIGGER 
LANGUAGE plpgsql 
SECURITY DEFINER 
SET search_path = public, pg_temp
AS $$
BEGIN
  IF old.status = 'Open' AND new.status = 'Escalated' THEN
    -- Alert landlord
    INSERT INTO public.notifications (user_id, type, title, message)
    VALUES (
      new.owner_id,
      'sla_breach',
      '⚠️ SLA ESCALATION ALARM',
      'Maintenance Ticket #' || new.id || ' was escalated due to non-response inside 24 hours.'
    );

    -- Reduce owner trust score by 5 points (minimum limit 50)
    UPDATE public.users
    SET trust_score = greatest(50, trust_score - 5)
    WHERE id = new.owner_id;
  END IF;

  RETURN new;
END;
$$;

DROP TRIGGER IF EXISTS on_maintenance_escalated ON public.maintenance;
CREATE TRIGGER on_maintenance_escalated
  AFTER UPDATE ON public.maintenance
  FOR EACH ROW EXECUTE PROCEDURE public.escalate_ticket_sla();


-- 3. Prevent non-admin users from escalating their own role, verification, trust score, or unblocking themselves
CREATE OR REPLACE FUNCTION public.check_user_role_update()
RETURNS TRIGGER 
LANGUAGE plpgsql 
SECURITY DEFINER 
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_admin() THEN
    IF old.role <> new.role THEN
      RAISE EXCEPTION 'Security Policy Violation: Unauthorized to modify role column';
    END IF;
    IF old.verified <> new.verified THEN
      RAISE EXCEPTION 'Security Policy Violation: Unauthorized to modify verified column';
    END IF;
    IF old.trust_score <> new.trust_score THEN
      RAISE EXCEPTION 'Security Policy Violation: Unauthorized to modify trust_score column';
    END IF;
    IF coalesce(old.blocked, false) <> coalesce(new.blocked, false) THEN
      RAISE EXCEPTION 'Security Policy Violation: Unauthorized to modify blocked column';
    END IF;
  END IF;
  RETURN new;
END;
$$;

DROP TRIGGER IF EXISTS on_user_profile_update ON public.users;
CREATE TRIGGER on_user_profile_update
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE PROCEDURE public.check_user_role_update();


-- 4. HARDENED BOOKING ACTIVATION INVARIANT (DEF-FIN-01 / DEF-DB-04)
-- Replaces unsafe automatic on_payment_success trigger
DROP TRIGGER IF EXISTS on_payment_success ON public.payments;
DROP FUNCTION IF EXISTS public.handle_payment_success();

CREATE OR REPLACE FUNCTION public.check_booking_activation_invariant()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  -- Prevent non-admins from tampering with rent amount on existing booking
  IF OLD.rent <> NEW.rent AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Security Policy Violation: Rent cannot be modified on an existing booking';
  END IF;

  -- Ensure booking is only set to Active if verified payment exists or service_role/admin
  IF NEW.status = 'Active' AND OLD.status <> 'Active' THEN
    IF NOT public.is_admin() AND (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN
      IF NOT EXISTS (
        SELECT 1 FROM public.payments p
        WHERE p.booking_id = NEW.id 
          AND p.status = 'Successful' 
          AND p.student_id = NEW.student_id
      ) THEN
        RAISE EXCEPTION 'Security Policy Violation: Booking cannot be activated without verified payment';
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


-- 5. ROOM VERIFICATION GUARD (DEF-DB-03)
-- Prevents room owners from verifying their own listings without administrative approval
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


-- 6. Notify roommates when a maintenance ticket is resolved
CREATE OR REPLACE FUNCTION public.notify_students_maintenance_resolved()
RETURNS TRIGGER 
LANGUAGE plpgsql 
SECURITY DEFINER 
SET search_path = public, pg_temp
AS $$
DECLARE
  roommate_rec RECORD;
BEGIN
  IF old.status <> 'Resolved' AND new.status = 'Resolved' THEN
    FOR roommate_rec IN 
      SELECT student_id FROM public.bookings 
      WHERE room_id = new.room_id AND status IN ('Active', 'Confirmed')
    LOOP
      INSERT INTO public.notifications (user_id, type, title, message)
      VALUES (
        roommate_rec.student_id,
        'maintenance_resolved',
        '🛠️ Maintenance Issue Solved',
        'The maintenance ticket "' || new.issue || '" has been resolved. Report: ' || coalesce(new.resolution_notes, 'Issue cleared.')
      );
    END LOOP;
  END IF;
  RETURN new;
END;
$$;

DROP TRIGGER IF EXISTS on_maintenance_resolved ON public.maintenance;
CREATE TRIGGER on_maintenance_resolved
  AFTER UPDATE ON public.maintenance
  FOR EACH ROW EXECUTE PROCEDURE public.notify_students_maintenance_resolved();


-- 7. Trigger to recalculate average rating on rooms table upon review changes
CREATE OR REPLACE FUNCTION public.update_room_average_rating()
RETURNS TRIGGER 
LANGUAGE plpgsql 
SECURITY DEFINER 
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.rooms
  SET rating = (
    SELECT COALESCE(ROUND(AVG(rating)::numeric, 2), 5.0)
    FROM public.room_reviews
    WHERE room_id = COALESCE(new.room_id, old.room_id)
  )
  WHERE id = COALESCE(new.room_id, old.room_id);
  RETURN COALESCE(new, old);
END;
$$;

DROP TRIGGER IF EXISTS on_room_review_added ON public.room_reviews;
CREATE TRIGGER on_room_review_added
  AFTER INSERT OR UPDATE OR DELETE ON public.room_reviews
  FOR EACH ROW EXECUTE PROCEDURE public.update_room_average_rating();


-- 8. Admin notification trigger when a new deletion request is created
CREATE OR REPLACE FUNCTION public.notify_admin_on_deletion_request()
RETURNS TRIGGER 
LANGUAGE plpgsql 
SECURITY DEFINER 
SET search_path = public, pg_temp
AS $$
BEGIN
  INSERT INTO public.notifications (user_id, type, title, message)
  SELECT id, 'deletion_request',
    '🗑️ Room Deletion Request',
    'Owner ' || (SELECT name FROM public.users WHERE id = NEW.owner_id) ||
    ' has requested deletion of room: ' || NEW.room_title || '. Reason: ' || NEW.reason
  FROM public.users
  WHERE role = 'admin';

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_deletion_request_created ON public.deletion_requests;
CREATE TRIGGER on_deletion_request_created
  AFTER INSERT ON public.deletion_requests
  FOR EACH ROW EXECUTE PROCEDURE public.notify_admin_on_deletion_request();
