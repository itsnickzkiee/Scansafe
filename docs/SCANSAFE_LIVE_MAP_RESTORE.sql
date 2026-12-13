-- Production applied; do not rerun.
BEGIN;
SET LOCAL lock_timeout='3s';
CREATE FUNCTION scansafe_private.shared_map_availability()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE spaces jsonb;
BEGIN
 IF auth.uid() IS NULL OR coalesce(public.current_user_role(),'') NOT IN ('evacuee','admin','staff') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Signed-in ScanSafe account required'; END IF;
 IF EXISTS(SELECT 1 FROM public.accommodation_spaces s WHERE s.status<>'inactive' AND (s.capacity IS NULL OR s.current_occupancy IS NULL OR s.capacity<0 OR s.current_occupancy<0 OR s.current_occupancy>s.capacity)) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Live capacity requires reconciliation'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('space_id',s.space_id,'shelter_id',s.shelter_id,'space_code',s.space_code,'space_name',s.space_name,'space_type',s.space_type,'capacity',s.capacity,'current_occupancy',s.current_occupancy,'is_primary',s.is_primary,'status',s.status) ORDER BY s.is_primary DESC,s.space_code,s.space_id),'[]'::jsonb) INTO spaces
 FROM public.accommodation_spaces s WHERE s.status<>'inactive';
 RETURN spaces;
END;
$f$;
CREATE FUNCTION public.get_scansafe_map_availability() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.shared_map_availability(); $f$;
REVOKE ALL ON FUNCTION scansafe_private.shared_map_availability(),public.get_scansafe_map_availability() FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.shared_map_availability(),public.get_scansafe_map_availability() TO authenticated;
DO $v$ BEGIN
 IF has_function_privilege('anon','public.get_scansafe_map_availability()','EXECUTE') OR NOT has_schema_privilege('authenticated','scansafe_private','USAGE') THEN RAISE EXCEPTION 'Map grants invalid'; END IF;
 BEGIN PERFORM public.get_scansafe_map_availability(); RAISE EXCEPTION 'Unauthenticated map access allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $v$;
NOTIFY pgrst,'reload schema';
COMMIT;