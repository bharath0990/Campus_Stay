-- =============================================================
-- CAMPUSSTAY: Master PostgreSQL Database Schema Definition
-- =============================================================

-- Enable necessary PostgreSQL extensions
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- 1. Users Table (inherits from auth.users via triggers)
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

-- Ensure columns exist in case of iterative upgrades
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS username text UNIQUE;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS blocked boolean DEFAULT false;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS upi_id text;

-- 2. Rooms Table (Includes coordinates for exact location mapping & capacity)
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

-- 3. Bookings Table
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

-- 4. Payments Table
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

-- 5. Owner Payouts Table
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

-- 6. Chats Table
CREATE TABLE IF NOT EXISTS public.chats (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  participants uuid[] NOT NULL,
  last_message text,
  last_message_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 7. Messages Table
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

-- 8. Maintenance Tickets Table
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

-- 9. Notifications Table
CREATE TABLE IF NOT EXISTS public.notifications (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  user_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  type text NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  read boolean DEFAULT false,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 10. Colleges Table
CREATE TABLE IF NOT EXISTS public.colleges (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  name text NOT NULL,
  location text,
  latitude numeric(9,6),
  longitude numeric(9,6)
);

-- 11. Admin Complaints Table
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

-- 12. Room Expenses Table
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

-- 13. Room Bills Table (electricity, maid, wifi)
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

-- 14. Room Reviews Table
CREATE TABLE IF NOT EXISTS public.room_reviews (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  room_id uuid REFERENCES public.rooms(id) ON DELETE CASCADE NOT NULL,
  student_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  student_name text NOT NULL,
  rating integer NOT NULL CHECK (rating BETWEEN 1 AND 5),
  comment text,
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- 15. Roommate Friends Table
CREATE TABLE IF NOT EXISTS public.roommate_friends (
  id uuid DEFAULT uuid_generate_v4() PRIMARY KEY,
  user_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  friend_id uuid REFERENCES public.users(id) ON DELETE CASCADE NOT NULL,
  status text DEFAULT 'pending' NOT NULL CHECK (status IN ('pending', 'accepted', 'rejected')),
  created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
  UNIQUE(user_id, friend_id)
);

-- 16. Deletion Requests Table (Admin-reviewed room deletion workflow)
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

-- 17. Room Exit Requests Table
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

-- 18. Payment Mandates Table (Supports Bank Auto-Debit & NACH)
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

-- 19. Ensure Storage Bucket exists for Room and Profile Media
INSERT INTO storage.buckets (id, name, public)
VALUES ('room-images', 'room-images', true)
ON CONFLICT (id) DO UPDATE SET public = true;
