DO $$ 
BEGIN 
  DROP POLICY IF EXISTS "test_policy" ON storage.objects; 
  CREATE POLICY "test_policy" ON storage.objects FOR SELECT USING (true); 
  DROP POLICY IF EXISTS "test_policy" ON storage.objects; 
END $$;

