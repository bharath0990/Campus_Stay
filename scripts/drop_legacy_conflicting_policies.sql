-- Drop existing policies that will be recreated cleanly by Migration 1
DROP POLICY IF EXISTS "Users can view own profile or admins can view all" ON public.users;
DROP POLICY IF EXISTS "Notifications insertable only by admin or service_role" ON public.notifications;
DROP POLICY IF EXISTS "room-images: public view" ON storage.objects;
DROP POLICY IF EXISTS "verification-docs: view" ON storage.objects;
DROP POLICY IF EXISTS "lease-docs: view" ON storage.objects;
DROP POLICY IF EXISTS "room-images: isolated upload" ON storage.objects;
DROP POLICY IF EXISTS "verification-docs: isolated upload" ON storage.objects;
DROP POLICY IF EXISTS "lease-docs: isolated upload" ON storage.objects;
DROP POLICY IF EXISTS "storage: owner isolated update" ON storage.objects;
DROP POLICY IF EXISTS "storage: owner isolated delete" ON storage.objects;

