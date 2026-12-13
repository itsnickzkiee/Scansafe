-- Production applied. Do not rerun manually.
BEGIN;
SET LOCAL lock_timeout='3s';
REVOKE EXECUTE ON FUNCTION public.current_user_role(),public.is_staff() FROM PUBLIC,anon;
DO $v$
BEGIN
 IF has_function_privilege('anon','public.current_user_role()','EXECUTE') OR has_function_privilege('anon','public.is_staff()','EXECUTE') THEN RAISE EXCEPTION 'Anonymous role helper still callable'; END IF;
 IF NOT has_function_privilege('authenticated','public.current_user_role()','EXECUTE') OR NOT has_function_privilege('authenticated','public.is_staff()','EXECUTE') OR NOT has_function_privilege('service_role','public.current_user_role()','EXECUTE') OR NOT has_function_privilege('service_role','public.is_staff()','EXECUTE') THEN RAISE EXCEPTION 'Required role helper grants missing'; END IF;
END $v$;
NOTIFY pgrst,'reload schema';
COMMIT;