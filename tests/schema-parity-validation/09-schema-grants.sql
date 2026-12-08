REVOKE ALL ON SCHEMA public FROM PUBLIC, anon, authenticated, service_role; GRANT USAGE ON SCHEMA public TO PUBLIC; GRANT USAGE ON SCHEMA public TO anon; GRANT USAGE ON SCHEMA public TO authenticated; GRANT USAGE ON SCHEMA public TO service_role;
REVOKE ALL ON SCHEMA scansafe_private FROM PUBLIC, anon, authenticated, service_role; GRANT USAGE ON SCHEMA scansafe_private TO authenticated;
