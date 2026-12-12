-- =============================================================
-- CAMPUSSTAY UNIFIED DATABASE SETUP SCRIPT (MASTER)
-- Copy and paste this complete script in your Supabase SQL Editor.
-- =============================================================

-- Enable necessary PostgreSQL extensions
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- =============================================================
-- 1. TABLES DEFINITIONS
-- =============================================================

-- 1.1 Users Table (inherits from auth.users via triggers)
CREATE TABLE IF NOT EXISTS public.users (
  id uuid PRIMARY KEY REFERENCES auth.users ON DELETE CASCADE,
  name text NOT NULL,
  email text UNIQUE NOT NULL,
  phone text,
  role text NOT NULL CHECK (role IN ('student', 'owner', 'admin')),
  profile_pic text,
  verified boolean DEFAULT false,
  verification_docs text[] DEFAULT '{}',
  trust_score integer DEFAULT 85 CHECK (trust_score BETWEEN 0 AND 100),
  joined_date timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  preferences jsonb DEFAULT '{"budgetMin": 2000, "budgetMax": 15000, "sleepHabit": "flexible", "dietary": "any", "cleanliness": "medium", "socialStatus": "medium"}'::jsonb,
  saved_rooms uuid[] DEFAULT '{}',
  username text UNIQUE,
  blocked boolean DEFAULT false,
  upi_id text
);

ALTER TABLE public.users ADD COLUMN IF NOT EXISTS username text UNIQUE;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS blocked boolean DEFAULT false;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS upi_id text;

-- 1.2 Rooms Table
CREATE TABLE IF NOT EXISTS public.rooms (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  title text NOT NULL,
  description text,
  city text NOT NULL,
  detailed_address text NOT NULL,
  rent integer NOT NULL CHECK (rent > 0),
  amenities text[] DEFAULT '{}',
  images text[] DEFAULT '{}',
  available boolean DEFAULT true,
  verified boolean DEFAULT false,
  rating numeric(3,2) DEFAULT 5.0 CHECK (rating BETWEEN 0.0 AND 5.0),
  latitude numeric(9,6),
  longitude numeric(9,6),
  capacity integer DEFAULT 4,
  deposit integer DEFAULT 0
);

ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS latitude numeric(9,6);
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS longitude numeric(9,6);
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS capacity integer DEFAULT 4;
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS deposit integer DEFAULT 0;

-- 1.3 Bookings Table
CREATE TABLE IF NOT EXISTS public.bookings (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  status text NOT NULL CHECK (status IN ('Requested', 'Active', 'Confirmed', 'Exit Requested', 'Completed', 'Cancelled')),
  move_in_date timestamp with time zone NOT NULL,
  rental_agreement_url text,
  rent integer NOT NULL,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
ALTER TABLE public.bookings ADD CONSTRAINT bookings_status_check
  CHECK (status IN ('Requested', 'Active', 'Confirmed', 'Exit Requested', 'Completed', 'Cancelled'));

-- 1.4 Payments Table
CREATE TABLE IF NOT EXISTS public.payments (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  booking_id uuid REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  amount integer NOT NULL CHECK (amount > 0),
  method text NOT NULL CHECK (method IN ('UPI', 'Card', 'NetBanking', 'Wallet', 'Razorpay Gateway')),
  status text NOT NULL CHECK (status IN ('Pending', 'Successful', 'Failed', 'Refunded')),
  razorpay_id text UNIQUE,
  receipt text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 1.5 Owner Payouts Table
CREATE TABLE IF NOT EXISTS public.payouts (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  amount integer NOT NULL CHECK (amount > 0),
  payout_method text NOT NULL,
  account_details text NOT NULL,
  status text NOT NULL DEFAULT 'Processing' CHECK (status IN ('Processing', 'Completed', 'Failed')),
  reference_id text UNIQUE,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 1.6 Chats Table
CREATE TABLE IF NOT EXISTS public.chats (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  participants uuid[] NOT NULL,
  last_message text,
  last_message_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 1.7 Messages Table
CREATE TABLE IF NOT EXISTS public.messages (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  chat_id uuid REFERENCES public.chats(id) ON DELETE CASCADE NOT NULL,
  sender_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  sender_name text NOT NULL,
  text text NOT NULL,
  image_url text,
  is_read boolean DEFAULT false,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS is_read boolean DEFAULT false;

-- 1.8 Maintenance Tickets Table
CREATE TABLE IF NOT EXISTS public.maintenance (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  status text NOT NULL CHECK (status IN ('Open', 'Acknowledged', 'Escalated', 'Resolved')),
  issue text NOT NULL,
  room_address text NOT NULL,
  photos text[] DEFAULT '{}',
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  resolved_at timestamp with time zone,
  resolution_notes text
);

ALTER TABLE public.maintenance ADD COLUMN IF NOT EXISTS resolution_notes text;

-- 1.9 Notifications Table
CREATE TABLE IF NOT EXISTS public.notifications (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  user_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  type text NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  read boolean DEFAULT false,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 1.10 Colleges Table
CREATE TABLE IF NOT EXISTS public.colleges (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  name text NOT NULL,
  location text,
  latitude numeric(9,6),
  longitude numeric(9,6)
);

-- 1.11 Admin Complaints Table
CREATE TABLE IF NOT EXISTS public.complaints (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  complainant_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  type text NOT NULL,
  description text NOT NULL,
  status text NOT NULL CHECK (status IN ('Open', 'Resolved')),
  sla text NOT NULL,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 1.12 Room Expenses Table
CREATE TABLE IF NOT EXISTS public.room_expenses (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  description text NOT NULL,
  amount integer NOT NULL CHECK (amount > 0),
  paid_by uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  settled boolean DEFAULT false,
  settled_at timestamp with time zone,
  transaction_ref text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

ALTER TABLE public.room_expenses ADD COLUMN IF NOT EXISTS settled boolean DEFAULT false;
ALTER TABLE public.room_expenses ADD COLUMN IF NOT EXISTS settled_at timestamp with time zone;
ALTER TABLE public.room_expenses ADD COLUMN IF NOT EXISTS transaction_ref text;

-- 1.13 Room Bills Table
CREATE TABLE IF NOT EXISTS public.room_bills (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  electricity_bill integer DEFAULT 0,
  maid_bill integer DEFAULT 0,
  wifi_bill integer DEFAULT 0,
  billing_month text NOT NULL,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  CONSTRAINT unique_room_month UNIQUE (room_id, billing_month)
);

-- 1.14 Room Reviews Table
CREATE TABLE IF NOT EXISTS public.room_reviews (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  student_name text NOT NULL,
  rating integer NOT NULL CHECK (rating BETWEEN 1 AND 5),
  comment text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 1.15 Roommate Friends Table
CREATE TABLE IF NOT EXISTS public.roommate_friends (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  user_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  friend_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  status text DEFAULT 'pending' NOT NULL CHECK (status IN ('pending', 'accepted', 'rejected')),
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  UNIQUE(user_id, friend_id)
);

-- 1.16 Deletion Requests Table
CREATE TABLE IF NOT EXISTS public.deletion_requests (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  room_id uuid REFERENCES public.rooms(id) ON DELETE SET NULL,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  room_title text NOT NULL,
  room_address text NOT NULL,
  reason text NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
  admin_notes text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  processed_at timestamp with time zone
);

-- 1.17 Room Exit Requests Table
CREATE TABLE IF NOT EXISTS public.room_exit_requests (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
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

-- 1.18 Payment Mandates Table
CREATE TABLE IF NOT EXISTS public.payment_mandates (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  mandate_id text UNIQUE NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  owner_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  booking_id uuid REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  amount integer NOT NULL CHECK (amount > 0),
  day_of_month integer NOT NULL CHECK (day_of_month BETWEEN 1 AND 31),
  payment_method text NOT NULL CHECK (payment_method IN ('UPI', 'NACH')),
  status text NOT NULL DEFAULT 'Active' CHECK (status IN ('Active', 'Paused', 'Cancelled')),
  next_debit_date timestamp with time zone NOT NULL,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 1.19 Ensure Storage Bucket
INSERT INTO storage.buckets (id, name, public)
VALUES ('room-images', 'room-images', true)
ON CONFLICT (id) DO UPDATE SET public = true;


-- =============================================================
-- 2. ROW LEVEL SECURITY (RLS) POLICIES
-- =============================================================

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

-- Helper validation: Check if authenticated user is admin
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM public.users
    WHERE id = auth.uid() AND role = 'admin'
  );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Helper: Fetch room IDs for confirmed tenants
CREATE OR REPLACE FUNCTION public.get_user_room_ids(user_id uuid)
RETURNS SETOF uuid AS $$
  SELECT room_id FROM public.bookings
  WHERE student_id = user_id AND status IN ('Active', 'Confirmed');
$$ LANGUAGE sql SECURITY DEFINER;

-- 2.1 Users Policies
DROP POLICY IF EXISTS "Users profiles are viewable by authenticated users" ON public.users;
DROP POLICY IF EXISTS "Users profiles are viewable by everyone" ON public.users;
CREATE POLICY "Users profiles are viewable by authenticated users"
  ON public.users FOR SELECT
  USING (auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Users can update their own profile" ON public.users;
CREATE POLICY "Users can update their own profile"
  ON public.users FOR UPDATE
  USING (auth.uid() = id OR public.is_admin())
  WITH CHECK (auth.uid() = id OR public.is_admin());

DROP POLICY IF EXISTS "Users can insert their own profile" ON public.users;
CREATE POLICY "Users can insert their own profile"
  ON public.users FOR INSERT
  WITH CHECK (auth.uid() = id OR public.is_admin());

-- 2.2 Rooms Policies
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

-- 2.3 Bookings Policies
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

-- 2.4 Payments Policies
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

DROP POLICY IF EXISTS "Students can register payments" ON public.payments;
CREATE POLICY "Students can register payments"
  ON public.payments FOR INSERT
  WITH CHECK (auth.uid() = student_id);

DROP POLICY IF EXISTS "Admins can update payments" ON public.payments;
CREATE POLICY "Admins can update payments"
  ON public.payments FOR UPDATE
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- 2.5 Owner Payouts Policies
DROP POLICY IF EXISTS "Owners can manage payouts" ON public.payouts;
CREATE POLICY "Owners can manage payouts"
  ON public.payouts FOR ALL
  USING (auth.uid() = owner_id OR public.is_admin())
  WITH CHECK (auth.uid() = owner_id OR public.is_admin());

-- 2.6 Chats Policies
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

-- 2.7 Messages Policies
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

-- 2.8 Maintenance Policies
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

-- 2.9 Notifications Policies
DROP POLICY IF EXISTS "Notifications viewable by recipient" ON public.notifications;
DROP POLICY IF EXISTS "Notifications are viewable by recipient" ON public.notifications;
CREATE POLICY "Notifications are viewable by recipient"
  ON public.notifications FOR SELECT
  USING (auth.uid() = user_id OR public.is_admin());

DROP POLICY IF EXISTS "Notifications can be inserted by authenticated users" ON public.notifications;
DROP POLICY IF EXISTS "Notifications can be inserted by anyone authenticated" ON public.notifications;
CREATE POLICY "Notifications can be inserted by authenticated users"
  ON public.notifications FOR INSERT
  WITH CHECK (auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Notifications can be updated by recipient" ON public.notifications;
CREATE POLICY "Notifications can be updated by recipient"
  ON public.notifications FOR UPDATE
  USING (auth.uid() = user_id OR public.is_admin());

DROP POLICY IF EXISTS "Notifications can be deleted by recipient" ON public.notifications;
CREATE POLICY "Notifications can be deleted by recipient"
  ON public.notifications FOR DELETE
  USING (auth.uid() = user_id OR public.is_admin());

-- 2.10 Colleges Policies
DROP POLICY IF EXISTS "Colleges list readable by all authenticated users" ON public.colleges;
CREATE POLICY "Colleges list readable by all authenticated users"
  ON public.colleges FOR SELECT
  USING (auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Only admins can manage colleges database" ON public.colleges;
CREATE POLICY "Only admins can manage colleges database"
  ON public.colleges FOR ALL
  USING (public.is_admin());

-- 2.11 Complaints Policies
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

-- 2.12 Room Expenses Policies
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

-- 2.13 Room Bills Policies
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

-- 2.14 Room Reviews Policies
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

-- 2.15 Roommate Friends Policies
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

-- 2.16 Room Deletion Requests Policies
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

-- 2.17 Room Exit Requests Policies
DROP POLICY IF EXISTS "Students can view own exit requests" ON public.room_exit_requests;
CREATE POLICY "Students can view own exit requests"
  ON public.room_exit_requests FOR SELECT
  USING (auth.uid() = student_id OR auth.uid() = owner_id OR public.is_admin());

DROP POLICY IF EXISTS "Students can create exit requests" ON public.room_exit_requests;
CREATE POLICY "Students can create exit requests"
  ON public.room_exit_requests FOR INSERT
  WITH CHECK (
    auth.uid() = room_exit_requests.student_id
    AND (
      public.is_admin()
      OR EXISTS (
        SELECT 1 FROM public.bookings b
        WHERE b.id = room_exit_requests.booking_id AND b.student_id = auth.uid() AND b.room_id = room_exit_requests.room_id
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

-- 2.18 Payment Mandates Policies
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

-- 2.19 Storage Bucket Policies
DROP POLICY IF EXISTS "Allow Public Access to room-images bucket" ON storage.objects;
CREATE POLICY "Allow Public Access to room-images bucket"
  ON storage.objects FOR SELECT
  USING (bucket_id = 'room-images');

DROP POLICY IF EXISTS "Allow Authenticated Users to Upload" ON storage.objects;
CREATE POLICY "Allow Authenticated Users to Upload"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'room-images' 
    AND auth.role() = 'authenticated'
  );

DROP POLICY IF EXISTS "Allow Owners to Update Their Images" ON storage.objects;
CREATE POLICY "Allow Owners to Update Their Images"
  ON storage.objects FOR UPDATE
  USING (
    bucket_id = 'room-images'
    AND (
      auth.uid() = owner
      OR (storage.foldername(name))[1] = auth.uid()::text
      OR public.is_admin()
    )
  );

DROP POLICY IF EXISTS "Allow Owners to Delete Their Images" ON storage.objects;
CREATE POLICY "Allow Owners to Delete Their Images"
  ON storage.objects FOR DELETE
  USING (
    bucket_id = 'room-images'
    AND (
      auth.uid() = owner
      OR (storage.foldername(name))[1] = auth.uid()::text
      OR public.is_admin()
    )
  );


-- =============================================================
-- 3. TRIGGERS & FUNCTIONS
-- =============================================================

-- 3.1 Sync auth.users with public.users on signup
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
DECLARE
  default_role text;
  username_base text;
  unique_username text;
BEGIN
  default_role := coalesce(new.raw_user_meta_data->>'role', 'student');
  
  -- Prevent privilege escalation on signup
  IF default_role = 'admin' THEN
    default_role := 'student';
  END IF;

  IF default_role NOT IN ('student', 'owner') THEN
    default_role := 'student';
  END IF;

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

  INSERT INTO public.notifications (user_id, type, title, message)
  VALUES (
    new.id,
    'system',
    'Welcome to CampusStay!',
    'Your profile has been created successfully as a ' || default_role || '.'
  );

  RETURN new;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE PROCEDURE public.handle_new_user();


-- 3.2 Maintenance SLA escalation handler
CREATE OR REPLACE FUNCTION public.escalate_ticket_sla()
RETURNS TRIGGER AS $$
BEGIN
  IF old.status = 'Open' AND new.status = 'Escalated' THEN
    INSERT INTO public.notifications (user_id, type, title, message)
    VALUES (
      new.owner_id,
      'sla_breach',
      '⚠️ SLA ESCALATION ALARM',
      'Maintenance Ticket #' || new.id || ' was escalated due to non-response inside 24 hours.'
    );

    UPDATE public.users
    SET trust_score = greatest(50, trust_score - 5)
    WHERE id = new.owner_id;
  END IF;

  RETURN new;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_maintenance_escalated ON public.maintenance;
CREATE TRIGGER on_maintenance_escalated
  AFTER UPDATE ON public.maintenance
  FOR EACH ROW EXECUTE PROCEDURE public.escalate_ticket_sla();


-- 3.3 Role escalation and security protection
CREATE OR REPLACE FUNCTION public.check_user_role_update()
RETURNS TRIGGER AS $$
BEGIN
  IF NOT public.is_admin() THEN
    IF old.role <> new.role THEN
      RAISE EXCEPTION 'Unauthorized to modify role column';
    END IF;
    IF old.verified <> new.verified THEN
      RAISE EXCEPTION 'Unauthorized to modify verified column';
    END IF;
    IF old.trust_score <> new.trust_score THEN
      RAISE EXCEPTION 'Unauthorized to modify trust_score column';
    END IF;
    IF coalesce(old.blocked, false) <> coalesce(new.blocked, false) THEN
      RAISE EXCEPTION 'Unauthorized to modify blocked column';
    END IF;
  END IF;
  RETURN new;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_user_profile_update ON public.users;
CREATE TRIGGER on_user_profile_update
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE PROCEDURE public.check_user_role_update();


-- 3.4 Automate booking status transitions on payment success
CREATE OR REPLACE FUNCTION public.handle_payment_success()
RETURNS TRIGGER AS $$
BEGIN
  IF new.status = 'Successful' THEN
    UPDATE public.bookings
    SET status = 'Active'
    WHERE id = new.booking_id;
  END IF;
  RETURN new;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_payment_success ON public.payments;
CREATE TRIGGER on_payment_success
  AFTER INSERT OR UPDATE ON public.payments
  FOR EACH ROW EXECUTE PROCEDURE public.handle_payment_success();


-- 3.5 Notify roommates when maintenance ticket is resolved
CREATE OR REPLACE FUNCTION public.notify_students_maintenance_resolved()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_maintenance_resolved ON public.maintenance;
CREATE TRIGGER on_maintenance_resolved
  AFTER UPDATE ON public.maintenance
  FOR EACH ROW EXECUTE PROCEDURE public.notify_students_maintenance_resolved();


-- 3.6 Recalculate room rating on review added/updated/deleted
CREATE OR REPLACE FUNCTION public.update_room_average_rating()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_room_review_added ON public.room_reviews;
CREATE TRIGGER on_room_review_added
  AFTER INSERT OR UPDATE OR DELETE ON public.room_reviews
  FOR EACH ROW EXECUTE PROCEDURE public.update_room_average_rating();


-- 3.7 Admin notification trigger on room deletion request
CREATE OR REPLACE FUNCTION public.notify_admin_on_deletion_request()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_deletion_request_created ON public.deletion_requests;
CREATE TRIGGER on_deletion_request_created
  AFTER INSERT ON public.deletion_requests
  FOR EACH ROW EXECUTE PROCEDURE public.notify_admin_on_deletion_request();


-- =============================================================
-- 4. REALTIME CONFIGURATION
-- =============================================================

DO $$
BEGIN
  -- Safe drop to prevent duplicate table subscription errors
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.rooms; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.bookings; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.chats; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.messages; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.maintenance; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.notifications; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.room_bills; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.room_expenses; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.roommate_friends; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.deletion_requests; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.room_exit_requests; EXCEPTION WHEN others THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime DROP TABLE public.users; EXCEPTION WHEN others THEN NULL; END;
END $$;

-- Register all live tables into supabase_realtime replication
ALTER PUBLICATION supabase_realtime ADD TABLE public.rooms;
ALTER PUBLICATION supabase_realtime ADD TABLE public.bookings;
ALTER PUBLICATION supabase_realtime ADD TABLE public.chats;
ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
ALTER PUBLICATION supabase_realtime ADD TABLE public.maintenance;
ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
ALTER PUBLICATION supabase_realtime ADD TABLE public.room_bills;
ALTER PUBLICATION supabase_realtime ADD TABLE public.room_expenses;
ALTER PUBLICATION supabase_realtime ADD TABLE public.roommate_friends;
ALTER PUBLICATION supabase_realtime ADD TABLE public.deletion_requests;
ALTER PUBLICATION supabase_realtime ADD TABLE public.room_exit_requests;
ALTER PUBLICATION supabase_realtime ADD TABLE public.users;

-- Reload PostgREST schema cache to ensure all client APIs resolve immediately
NOTIFY pgrst, 'reload schema';
