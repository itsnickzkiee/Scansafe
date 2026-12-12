-- Staging-only bridge. Restricted credential deliberately not provisioned.
CREATE ROLE scansafe_ilp_staging_service NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA scansafe_private TO scansafe_ilp_staging_service;

CREATE FUNCTION scansafe_private.ilp_staging_authorize(p_actor uuid,p_session uuid)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF p_actor IS NULL OR p_session IS NULL OR NOT EXISTS (
   SELECT 1 FROM auth.sessions s JOIN auth.users u ON u.id=s.user_id
   WHERE s.id=p_session AND s.user_id=p_actor
     AND (s.not_after IS NULL OR s.not_after>pg_catalog.clock_timestamp())
     AND u.deleted_at IS NULL AND u.is_anonymous IS FALSE
     AND (u.banned_until IS NULL OR u.banned_until<=pg_catalog.clock_timestamp())
     AND u.role='authenticated'
 ) THEN
   RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Active authenticated session required';
 END IF;
 -- Only the trusted service may invoke the two entrypoints. The service
 -- must first verify the bearer token against staging Auth, then bind the
 -- session ID from that exact verified token. Neither value is a client input.
 PERFORM pg_catalog.set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
 PERFORM pg_catalog.set_config('request.jwt.claims',
   pg_catalog.jsonb_build_object('sub',p_actor::text,'role','authenticated','session_id',p_session::text)::text,true);
 IF auth.uid() IS DISTINCT FROM p_actor OR NOT coalesce(public.is_staff(),false) THEN
   RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Staff access required';
 END IF;
END$f$;

CREATE FUNCTION scansafe_private.ilp_staging_snapshot(p_actor uuid,p_session uuid,p_barcode text,p_review text,p_people uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM scansafe_private.ilp_staging_authorize(p_actor,p_session);
 RETURN scansafe_private.ilp_arrival_snapshot(p_barcode,p_review,p_people);
END$f$;

CREATE FUNCTION scansafe_private.ilp_staging_commit(p_actor uuid,p_session uuid,p_barcode text,p_review text,p_people uuid[],p_revision text,p_space bigint,p_version text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM scansafe_private.ilp_staging_authorize(p_actor,p_session);
 RETURN scansafe_private.ilp_commit_arrival(p_barcode,p_review,p_people,p_revision,p_space,p_version);
END$f$;

REVOKE ALL ON FUNCTION scansafe_private.ilp_staging_authorize(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_staging_service;
REVOKE ALL ON FUNCTION scansafe_private.ilp_staging_snapshot(uuid,uuid,text,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION scansafe_private.ilp_staging_commit(uuid,uuid,text,text,uuid[],text,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scansafe_private.ilp_staging_snapshot(uuid,uuid,text,text,uuid[]) TO scansafe_ilp_staging_service;
GRANT EXECUTE ON FUNCTION scansafe_private.ilp_staging_commit(uuid,uuid,text,text,uuid[],text,bigint,text) TO scansafe_ilp_staging_service;