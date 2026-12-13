-- Applied production migration. Historical release evidence; do not rerun.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='20s';
CREATE FUNCTION scansafe_private.household_visit_history(p_evacuee_id bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); e public.evacuees%rowtype; op bigint; sid bigint; admitted timestamptz; people jsonb;
BEGIN
 IF uid IS NULL THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Sign in required'; END IF;
 IF p_evacuee_id IS NULL THEN
  SELECT * INTO e FROM public.evacuees WHERE auth_user_id=uid ORDER BY evacuee_id DESC LIMIT 1;
 ELSE
  IF NOT coalesce(public.is_staff(),false) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Staff access required'; END IF;
  SELECT * INTO e FROM public.evacuees WHERE evacuee_id=p_evacuee_id;
 END IF;
 IF e.evacuee_id IS NULL OR e.group_id IS NULL THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='Linked household unavailable'; END IF;
 SELECT operation_id INTO op FROM public.scansafe_operations WHERE status='active';
 SELECT stay_id,admitted_at INTO sid,admitted FROM public.scansafe_operation_stays WHERE operation_id=op AND group_id=e.group_id AND status='assigned' AND released_at IS NULL;
 WITH roster AS (
 SELECT x.person_id,m.full_name,m.relationship,m.ordinal FROM scansafe_private.verified_household_members x
 JOIN scansafe_private.household_roster_members m ON m.member_id=x.source_member_id
 WHERE x.evacuee_id=e.evacuee_id AND x.group_id=e.group_id AND e.approval_status='approved'
 ), known AS (
 SELECT person_id,full_name,relationship,ordinal,true AS current_member FROM roster
 UNION ALL
 SELECT DISTINCT v.person_id,'Historical member', 'Historical record', 2147483647,false
 FROM scansafe_private.member_visits v JOIN public.scansafe_operation_stays s ON s.stay_id=v.stay_id
 WHERE s.group_id=e.group_id AND NOT EXISTS(SELECT 1 FROM roster r WHERE r.person_id=v.person_id)
 ), member_rows AS (
 SELECT k.person_id,k.full_name,k.relationship,k.ordinal,k.current_member,
 CASE WHEN NOT k.current_member THEN 'historical' WHEN sid IS NULL THEN 'no_active_stay' WHEN cur.visit_id IS NULL THEN 'not_arrived' WHEN cur.departed_at IS NULL THEN 'inside' ELSE 'checked_out' END AS status,
 cur.arrived_at,cur.departed_at,
 (SELECT count(*) FROM scansafe_private.member_visits v JOIN public.scansafe_operation_stays s ON s.stay_id=v.stay_id WHERE s.group_id=e.group_id AND v.person_id=k.person_id) AS visit_count,
 coalesce((SELECT jsonb_agg(to_jsonb(h) ORDER BY h.arrived_at DESC,h.visit_id DESC) FROM (
 SELECT v.visit_id,v.arrived_at,v.departed_at,v.departure_reason,s.operation_id,v.admission_started_at
 FROM scansafe_private.member_visits v JOIN public.scansafe_operation_stays s ON s.stay_id=v.stay_id
 WHERE s.group_id=e.group_id AND v.person_id=k.person_id ORDER BY v.arrived_at DESC,v.visit_id DESC LIMIT 100
 ) h),'[]'::jsonb) AS visits
 FROM known k LEFT JOIN LATERAL (
 SELECT v.visit_id,v.arrived_at,v.departed_at FROM scansafe_private.member_visits v
 WHERE v.stay_id=sid AND v.admission_started_at=admitted AND v.person_id=k.person_id ORDER BY v.arrived_at DESC,v.visit_id DESC LIMIT 1
 ) cur ON true
 )
 SELECT coalesce(jsonb_agg(to_jsonb(r)-'ordinal' ORDER BY r.ordinal,r.person_id),'[]'::jsonb) INTO people FROM member_rows r;
 RETURN jsonb_build_object('viewer_id',uid,'evacuee_id',e.evacuee_id,'group_id',e.group_id,'representative',e.full_name,'declared_size',e.group_size,'operation_id',op,'active_stay',sid IS NOT NULL,'members',people);
END;
$f$;
REVOKE ALL ON FUNCTION scansafe_private.household_visit_history(bigint) FROM PUBLIC,anon,authenticated,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.household_visit_history(bigint) TO authenticated;
CREATE FUNCTION public.get_scansafe_household_visit_history(p_evacuee_id bigint DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$
SELECT scansafe_private.household_visit_history(p_evacuee_id);
$f$;
REVOKE ALL ON FUNCTION public.get_scansafe_household_visit_history(bigint) FROM PUBLIC,anon,authenticated,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION public.get_scansafe_household_visit_history(bigint) TO authenticated;
DO $verify$ BEGIN
 IF has_function_privilege('anon','public.get_scansafe_household_visit_history(bigint)','EXECUTE') OR NOT has_function_privilege('authenticated','public.get_scansafe_household_visit_history(bigint)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected permissions'; END IF;
 BEGIN PERFORM scansafe_private.household_visit_history(NULL::bigint); RAISE EXCEPTION 'Unauthenticated access not blocked'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $verify$;
COMMIT;