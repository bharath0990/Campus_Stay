-- =============================================================
-- CAMPUSSTAY: Master Row Level Security (RLS) Policies
-- =============================================================

-- Enable Row Level Security (RLS) for all tables
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bookings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payouts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.chats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.maintenance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.colleges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.complaints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_expenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_bills ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.roommate_friends ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.deletion_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_exit_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_mandates ENABLE ROW LEVEL SECURITY;

-- -------------------------------------------------------------
-- Helper Functions (Security Definer)
-- -------------------------------------------------------------

-- 1. Check if authenticated user is admin
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM public.users
    WHERE id = auth.uid() AND role = 'admin'
  );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 2. Fetch room IDs where user is an active/confirmed tenant (prevents RLS recursion)
CREATE OR REPLACE FUNCTION public.get_user_room_ids(user_id uuid)
RETURNS SETOF uuid AS $$
  SELECT room_id FROM public.bookings
  WHERE student_id = user_id AND status IN ('Active', 'Confirmed');
$$ LANGUAGE sql SECURITY DEFINER;


-- -------------------------------------------------------------
-- 1. Users Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Users profiles are viewable by authenticated users" ON public.users;
DROP POLICY IF EXISTS "Users profiles are viewable by everyone" ON public.users;
DROP POLICY IF EXISTS "Users can view own profile or admins can view all" ON public.users;
CREATE POLICY "Users can view own profile or admins can view all"
  ON public.users FOR SELECT
  USING (auth.uid() = id OR public.is_admin());

DROP POLICY IF EXISTS "Users can update their own profile" ON public.users;
CREATE POLICY "Users can update their own profile"
  ON public.users FOR UPDATE
  USING (auth.uid() = id OR public.is_admin())
  WITH CHECK (auth.uid() = id OR public.is_admin());

DROP POLICY IF EXISTS "Users can insert their own profile" ON public.users;
CREATE POLICY "Users can insert their own profile"
  ON public.users FOR INSERT
  WITH CHECK (auth.uid() = id OR public.is_admin());


-- -------------------------------------------------------------
-- 2. Rooms Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Rooms are viewable by everyone authenticated" ON public.rooms;
DROP POLICY IF EXISTS "Rooms are viewable by everyone" ON public.rooms;
CREATE POLICY "Rooms are viewable by everyone"
  ON public.rooms FOR SELECT
  USING (true);

DROP POLICY IF EXISTS "Owners can create rooms" ON public.rooms;
CREATE POLICY "Owners can create rooms"
  ON public.rooms FOR INSERT
  WITH CHECK (auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Owners can update their own rooms" ON public.rooms;
CREATE POLICY "Owners can update their own rooms"
  ON public.rooms FOR UPDATE
  USING (auth.uid() = owner_id OR public.is_admin())
  WITH CHECK (auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Owners can delete their own rooms" ON public.rooms;
CREATE POLICY "Owners can delete their own rooms"
  ON public.rooms FOR DELETE
  USING (auth.uid() = owner_id OR public.is_admin());


-- -------------------------------------------------------------
-- 3. Bookings Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Bookings are viewable by student, owner, or admin" ON public.bookings;
CREATE POLICY "Bookings are viewable by student, owner, or admin"
  ON public.bookings FOR SELECT
  USING (
    auth.uid() = student_id 
    OR auth.uid() = owner_id 
    OR public.is_admin()
    OR room_id IN (SELECT public.get_user_room_ids(auth.uid()))
  );

DROP POLICY IF EXISTS "Students can request bookings" ON public.bookings;
CREATE POLICY "Students can request bookings"
  ON public.bookings FOR INSERT
  WITH CHECK (auth.uid() = student_id);

DROP POLICY IF EXISTS "Parties can modify booking status" ON public.bookings;
CREATE POLICY "Parties can modify booking status"
  ON public.bookings FOR UPDATE
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());


-- -------------------------------------------------------------
-- 4. Payments Policies
-- -------------------------------------------------------------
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

-- SECURITY: Revoke direct client INSERT/UPDATE on public.payments.
-- Payments must strictly be created by verified server-side Edge Functions with service_role.
DROP POLICY IF EXISTS "Students can register payments" ON public.payments;
REVOKE INSERT, UPDATE, DELETE ON public.payments FROM anon, authenticated;
GRANT SELECT ON public.payments TO authenticated;

DROP POLICY IF EXISTS "Admins can update payments" ON public.payments;
CREATE POLICY "Admins can update payments"
  ON public.payments FOR UPDATE
  USING (public.is_admin())
  WITH CHECK (public.is_admin());


-- -------------------------------------------------------------
-- 5. Owner Payouts Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Owners can manage payouts" ON public.payouts;
CREATE POLICY "Owners can manage payouts"
  ON public.payouts FOR ALL
  USING (auth.uid() = owner_id OR public.is_admin())
  WITH CHECK (auth.uid() = owner_id OR public.is_admin());


-- -------------------------------------------------------------
-- 6. Chats Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Chats viewable by participants or admin" ON public.chats;
CREATE POLICY "Chats viewable by participants or admin"
  ON public.chats FOR SELECT
  USING (auth.uid() = ANY(participants) OR public.is_admin());

DROP POLICY IF EXISTS "Users can open chats" ON public.chats;
CREATE POLICY "Users can open chats"
  ON public.chats FOR INSERT
  WITH CHECK (auth.uid() = ANY(participants));

DROP POLICY IF EXISTS "Users can update chats they participate in" ON public.chats;
CREATE POLICY "Users can update chats they participate in"
  ON public.chats FOR UPDATE
  USING (auth.uid() = ANY(participants) OR public.is_admin());


-- -------------------------------------------------------------
-- 7. Messages Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Messages viewable by chat participants" ON public.messages;
CREATE POLICY "Messages viewable by chat participants"
  ON public.messages FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.chats
      WHERE id = chat_id AND auth.uid() = ANY(participants)
    )
    OR public.is_admin()
  );

DROP POLICY IF EXISTS "Users can post chat messages" ON public.messages;
CREATE POLICY "Users can post chat messages"
  ON public.messages FOR INSERT
  WITH CHECK (
    auth.uid() = sender_id AND
    EXISTS (
      SELECT 1 FROM public.chats
      WHERE id = chat_id AND auth.uid() = ANY(participants)
    )
  );

DROP POLICY IF EXISTS "Users can update own messages read status" ON public.messages;
CREATE POLICY "Users can update own messages read status"
  ON public.messages FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM public.chats
      WHERE id = chat_id AND auth.uid() = ANY(participants)
    )
  );


-- -------------------------------------------------------------
-- 8. Maintenance Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Tickets viewable by student, owner, or admin" ON public.maintenance;
CREATE POLICY "Tickets viewable by student, owner, or admin"
  ON public.maintenance FOR SELECT
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Students can file maintenance tickets" ON public.maintenance;
CREATE POLICY "Students can file maintenance tickets"
  ON public.maintenance FOR INSERT
  WITH CHECK (auth.uid() = student_id);

DROP POLICY IF EXISTS "Tickets updateable by student, owner, or admin" ON public.maintenance;
CREATE POLICY "Tickets updateable by student, owner, or admin"
  ON public.maintenance FOR UPDATE
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());


-- -------------------------------------------------------------
-- 9. Notifications Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Notifications viewable by recipient" ON public.notifications;
DROP POLICY IF EXISTS "Notifications are viewable by recipient" ON public.notifications;
CREATE POLICY "Notifications are viewable by recipient"
  ON public.notifications FOR SELECT
  USING (auth.uid() = user_id OR public.is_admin());

DROP POLICY IF EXISTS "Notifications can be inserted by authenticated users" ON public.notifications;
DROP POLICY IF EXISTS "Notifications can be inserted by anyone authenticated" ON public.notifications;
DROP POLICY IF EXISTS "Notifications insertable only by admin or service_role" ON public.notifications;
CREATE POLICY "Notifications insertable only by admin or service_role"
  ON public.notifications FOR INSERT
  WITH CHECK (
    public.is_admin() 
    OR (auth.jwt()->>'role') = 'service_role'
    OR auth.uid() = user_id
  );

DROP POLICY IF EXISTS "Notifications can be updated by recipient" ON public.notifications;
CREATE POLICY "Notifications can be updated by recipient"
  ON public.notifications FOR UPDATE
  USING (auth.uid() = user_id OR public.is_admin());

DROP POLICY IF EXISTS "Notifications can be deleted by recipient" ON public.notifications;
CREATE POLICY "Notifications can be deleted by recipient"
  ON public.notifications FOR DELETE
  USING (auth.uid() = user_id OR public.is_admin());


-- -------------------------------------------------------------
-- 10. Colleges Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Colleges list readable by all authenticated users" ON public.colleges;
CREATE POLICY "Colleges list readable by all authenticated users"
  ON public.colleges FOR SELECT
  USING (auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Only admins can manage colleges database" ON public.colleges;
CREATE POLICY "Only admins can manage colleges database"
  ON public.colleges FOR ALL
  USING (public.is_admin());


-- -------------------------------------------------------------
-- 11. Complaints Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Complaints viewable by complainant or admin" ON public.complaints;
CREATE POLICY "Complaints viewable by complainant or admin"
  ON public.complaints FOR SELECT
  USING (auth.uid() = complainant_id OR public.is_admin());

DROP POLICY IF EXISTS "Users can log complaints" ON public.complaints;
CREATE POLICY "Users can log complaints"
  ON public.complaints FOR INSERT
  WITH CHECK (auth.uid() = complainant_id);

DROP POLICY IF EXISTS "Admins can update complaints" ON public.complaints;
CREATE POLICY "Admins can update complaints"
  ON public.complaints FOR UPDATE
  USING (public.is_admin())
  WITH CHECK (public.is_admin());


-- -------------------------------------------------------------
-- 12. Room Expenses Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Room expenses are readable by roommates, owner, or admin" ON public.room_expenses;
CREATE POLICY "Room expenses are readable by roommates, owner, or admin"
  ON public.room_expenses FOR SELECT
  USING (
    public.is_admin()
    OR room_id IN (SELECT public.get_user_room_ids(auth.uid()))
    OR EXISTS (SELECT 1 FROM public.rooms r WHERE r.id = room_id AND r.owner_id = auth.uid())
  );

DROP POLICY IF EXISTS "Room expenses are insertable by roommates" ON public.room_expenses;
CREATE POLICY "Room expenses are insertable by roommates"
  ON public.room_expenses FOR INSERT
  WITH CHECK (
    auth.uid() = paid_by
    AND (
      public.is_admin()
      OR room_id IN (SELECT public.get_user_room_ids(auth.uid()))
    )
  );

DROP POLICY IF EXISTS "Room expenses are manageable by author or admin" ON public.room_expenses;
CREATE POLICY "Room expenses are manageable by author or admin"
  ON public.room_expenses FOR UPDATE
  USING (
    auth.uid() = paid_by
    OR room_id IN (SELECT public.get_user_room_ids(auth.uid()))
    OR public.is_admin()
  );

DROP POLICY IF EXISTS "Room expenses are deletable by author or admin" ON public.room_expenses;
CREATE POLICY "Room expenses are deletable by author or admin"
  ON public.room_expenses FOR DELETE
  USING (auth.uid() = paid_by OR public.is_admin());


-- -------------------------------------------------------------
-- 13. Room Bills Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Room bills are readable by roommates, owner, or admin" ON public.room_bills;
CREATE POLICY "Room bills are readable by roommates, owner, or admin"
  ON public.room_bills FOR SELECT
  USING (
    public.is_admin()
    OR room_id IN (SELECT public.get_user_room_ids(auth.uid()))
    OR EXISTS (SELECT 1 FROM public.rooms r WHERE r.id = room_id AND r.owner_id = auth.uid())
  );

DROP POLICY IF EXISTS "Room bills are manageable by roommates, owner, or admin" ON public.room_bills;
CREATE POLICY "Room bills are manageable by roommates, owner, or admin"
  ON public.room_bills FOR ALL
  USING (
    public.is_admin()
    OR room_id IN (SELECT public.get_user_room_ids(auth.uid()))
    OR EXISTS (SELECT 1 FROM public.rooms r WHERE r.id = room_id AND r.owner_id = auth.uid())
  )
  WITH CHECK (
    public.is_admin()
    OR room_id IN (SELECT public.get_user_room_ids(auth.uid()))
    OR EXISTS (SELECT 1 FROM public.rooms r WHERE r.id = room_id AND r.owner_id = auth.uid())
  );


-- -------------------------------------------------------------
-- 14. Room Reviews Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Reviews are readable by everyone" ON public.room_reviews;
CREATE POLICY "Reviews are readable by everyone"
  ON public.room_reviews FOR SELECT
  USING (true);

DROP POLICY IF EXISTS "Students can insert reviews" ON public.room_reviews;
CREATE POLICY "Students can insert reviews"
  ON public.room_reviews FOR INSERT
  WITH CHECK (auth.uid() = student_id);

DROP POLICY IF EXISTS "Students can update their own reviews" ON public.room_reviews;
CREATE POLICY "Students can update their own reviews"
  ON public.room_reviews FOR UPDATE
  USING (auth.uid() = student_id OR public.is_admin());

DROP POLICY IF EXISTS "Students can delete their own reviews" ON public.room_reviews;
CREATE POLICY "Students can delete their own reviews"
  ON public.room_reviews FOR DELETE
  USING (auth.uid() = student_id OR public.is_admin());


-- -------------------------------------------------------------
-- 15. Roommate Friends Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Users can view their own friends" ON public.roommate_friends;
CREATE POLICY "Users can view their own friends"
  ON public.roommate_friends FOR SELECT
  USING (auth.uid() = user_id OR auth.uid() = friend_id OR public.is_admin());

DROP POLICY IF EXISTS "Users can add friends" ON public.roommate_friends;
CREATE POLICY "Users can add friends"
  ON public.roommate_friends FOR INSERT
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can update friends" ON public.roommate_friends;
CREATE POLICY "Users can update friends"
  ON public.roommate_friends FOR UPDATE
  USING (auth.uid() = friend_id OR public.is_admin());

DROP POLICY IF EXISTS "Users can remove friends" ON public.roommate_friends;
CREATE POLICY "Users can remove friends"
  ON public.roommate_friends FOR DELETE
  USING (auth.uid() = user_id OR auth.uid() = friend_id OR public.is_admin());


-- -------------------------------------------------------------
-- 16. Room Deletion Requests Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Owners can request room deletion" ON public.deletion_requests;
CREATE POLICY "Owners can request room deletion"
  ON public.deletion_requests FOR INSERT
  WITH CHECK (
    auth.uid() = owner_id 
    AND (
      public.is_admin()
      OR EXISTS (
        SELECT 1 FROM public.rooms r
        WHERE r.id = room_id AND r.owner_id = auth.uid()
      )
    )
  );

DROP POLICY IF EXISTS "Owners can view their own deletion requests" ON public.deletion_requests;
CREATE POLICY "Owners can view their own deletion requests"
  ON public.deletion_requests FOR SELECT
  USING (auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Admins can update deletion requests" ON public.deletion_requests;
CREATE POLICY "Admins can update deletion requests"
  ON public.deletion_requests FOR UPDATE
  USING (public.is_admin())
  WITH CHECK (public.is_admin());


-- -------------------------------------------------------------
-- 17. Room Exit Requests Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Students can view own exit requests" ON public.room_exit_requests;
CREATE POLICY "Students can view own exit requests"
  ON public.room_exit_requests FOR SELECT
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Students can create exit requests" ON public.room_exit_requests;
CREATE POLICY "Students can create exit requests"
  ON public.room_exit_requests FOR INSERT
  WITH CHECK (
    auth.uid() = student_id
    AND (
      public.is_admin()
      OR EXISTS (
        SELECT 1 FROM public.bookings b
        WHERE b.id = booking_id AND b.student_id = auth.uid() AND b.room_id = room_id
      )
    )
  );

DROP POLICY IF EXISTS "Owners can update exit requests for their rooms" ON public.room_exit_requests;
CREATE POLICY "Owners can update exit requests for their rooms"
  ON public.room_exit_requests FOR UPDATE
  USING (auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Admins can manage all exit requests" ON public.room_exit_requests;
CREATE POLICY "Admins can manage all exit requests"
  ON public.room_exit_requests FOR ALL
  USING (public.is_admin());


-- -------------------------------------------------------------
-- 18. Payment Mandates Policies
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Mandates viewable by student, owner, or admin" ON public.payment_mandates;
CREATE POLICY "Mandates viewable by student, owner, or admin"
  ON public.payment_mandates FOR SELECT
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Students can create mandates" ON public.payment_mandates;
CREATE POLICY "Students can create mandates"
  ON public.payment_mandates FOR INSERT
  WITH CHECK (auth.uid() = student_id);

DROP POLICY IF EXISTS "Parties can update mandates" ON public.payment_mandates;
CREATE POLICY "Parties can update mandates"
  ON public.payment_mandates FOR UPDATE
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());


-- -------------------------------------------------------------
-- 19. Storage Objects Policies (Isolated Buckets & Strict RLS)
-- -------------------------------------------------------------
DROP POLICY IF EXISTS "Allow Public Access to room-images bucket" ON storage.objects;
DROP POLICY IF EXISTS "Allow Authenticated Users to Upload" ON storage.objects;
DROP POLICY IF EXISTS "Allow Owners to Update Their Images" ON storage.objects;
DROP POLICY IF EXISTS "Allow Owners to Delete Their Images" ON storage.objects;
DROP POLICY IF EXISTS "room-images: public view" ON storage.objects;
DROP POLICY IF EXISTS "verification-docs: view" ON storage.objects;
DROP POLICY IF EXISTS "lease-docs: view" ON storage.objects;
DROP POLICY IF EXISTS "room-images: isolated upload" ON storage.objects;
DROP POLICY IF EXISTS "verification-docs: isolated upload" ON storage.objects;
DROP POLICY IF EXISTS "lease-docs: isolated upload" ON storage.objects;
DROP POLICY IF EXISTS "storage: owner isolated update" ON storage.objects;
DROP POLICY IF EXISTS "storage: owner isolated delete" ON storage.objects;

-- SELECT Policies
CREATE POLICY "room-images: public view"
  ON storage.objects FOR SELECT
  USING (bucket_id = 'room-images');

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

CREATE POLICY "lease-docs: view"
  ON storage.objects FOR SELECT
  USING (
    bucket_id = 'lease-documents'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text 
      OR auth.uid() = owner 
      OR public.is_admin()
    )
  );

-- INSERT Policies (Isolated per folder)
CREATE POLICY "room-images: isolated upload"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'room-images' 
    AND auth.role() = 'authenticated'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text 
      OR (storage.foldername(name))[1] IN ('rooms', 'avatars')
    )
  );

CREATE POLICY "verification-docs: isolated upload"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'verification-documents'
    AND auth.role() = 'authenticated'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

CREATE POLICY "lease-docs: isolated upload"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'lease-documents'
    AND auth.role() = 'authenticated'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

-- UPDATE & DELETE Policies (Owner/admin only)
CREATE POLICY "storage: owner isolated update"
  ON storage.objects FOR UPDATE
  USING (
    auth.role() = 'authenticated'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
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
      OR auth.uid() = owner
      OR public.is_admin()
    )
  );
