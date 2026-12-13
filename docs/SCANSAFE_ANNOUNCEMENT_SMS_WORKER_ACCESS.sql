-- Applied production migration. Do not rerun.
BEGIN;
SET LOCAL lock_timeout='3s';
ALTER FUNCTION public.claim_scansafe_announcement_sms() SECURITY DEFINER;
ALTER FUNCTION public.finish_scansafe_announcement_sms(bigint,uuid,text,text) SECURITY DEFINER;
-- Public wrappers are service-role-only and the private functions independently check the signed JWT role.
REVOKE ALL ON FUNCTION public.claim_scansafe_announcement_sms(),public.finish_scansafe_announcement_sms(bigint,uuid,text,text) FROM PUBLIC,anon,authenticated,scansafe_ilp_service;
DO $v$ BEGIN
 IF has_function_privilege('authenticated','public.claim_scansafe_announcement_sms()','EXECUTE') OR NOT has_function_privilege('service_role','public.claim_scansafe_announcement_sms()','EXECUTE') THEN RAISE EXCEPTION 'Unexpected worker access'; END IF;
 BEGIN PERFORM public.claim_scansafe_announcement_sms(); RAISE EXCEPTION 'Unauthenticated claim not blocked'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $v$;
COMMIT;