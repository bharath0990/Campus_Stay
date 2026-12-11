# DEPRECATED: Firebase Backend

> [!WARNING]
> This folder contains legacy Firebase Realtime Database and Cloud Firestore security rules from an earlier iteration of CampusStay.
> 
> **The active, production backend for CampusStay is Supabase (PostgreSQL 15, GoTrue Auth, Realtime WAL replication, Storage, and Deno Edge Functions).**
>
> Please refer to:
> - `supabase_setup.sql`: Unified PostgreSQL database initialization script.
> - `supabase_backend/`: Modular PostgreSQL schemas, triggers, and RLS policies.
> - `supabase/functions/`: Deno Edge Functions for roommate matching, pricing intelligence, Razorpay order generation, signature verification, and email dispatch.
