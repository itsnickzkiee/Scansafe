-- Applied production migration. Historical release evidence; do not rerun.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='20s';
CREATE FUNCTION scansafe_private.attendance_report_detail(p_start date,p_end date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE summary jsonb; details jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT coalesce(public.is_staff(),false) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Staff access required'; END IF;
 summary:=scansafe_private.attendance_report(p_start,p_end);
 WITH events AS (
 SELECT v.visit_id,v.person_id,v.stay_id,v.arrived_at AS event_at,'arrival'::text AS kind FROM scansafe_private.member_visits v
 UNION ALL
 SELECT v.visit_id,v.person_id,v.stay_id,v.departed_at,'departure'::text FROM scansafe_private.member_visits v WHERE v.departed_at IS NOT NULL
 ), recent AS (
 SELECT * FROM events e WHERE (p_start IS NULL OR (e.event_at AT TIME ZONE 'Asia/Manila')::date>=p_start) AND (p_end IS NULL OR (e.event_at AT TIME ZONE 'Asia/Manila')::date<=p_end)
 ORDER BY event_at DESC,visit_id DESC,kind LIMIT 1000
 ), labeled AS (
 SELECT e.visit_id,e.person_id,e.event_at,e.kind,s.group_id,s.operation_id,s.full_name AS representative,coalesce(m.full_name,'Historical member') AS member_name,coalesce(m.relationship,'Historical record') AS relationship
 FROM recent e JOIN public.scansafe_operation_stays s ON s.stay_id=e.stay_id
 LEFT JOIN scansafe_private.verified_household_members x ON x.person_id=e.person_id AND x.group_id=s.group_id
 LEFT JOIN scansafe_private.household_roster_members m ON m.member_id=x.source_member_id
 )
 SELECT coalesce(jsonb_agg(to_jsonb(l) ORDER BY l.group_id,l.event_at DESC,l.visit_id DESC,l.kind),'[]'::jsonb) INTO details FROM labeled l;
 RETURN summary||jsonb_build_object('events',details,'detail_limit',1000,'snapshot_at',statement_timestamp());
END;
$f$;
REVOKE ALL ON FUNCTION scansafe_private.attendance_report_detail(date,date) FROM PUBLIC,anon,authenticated,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.attendance_report_detail(date,date) TO authenticated;
CREATE FUNCTION public.get_scansafe_attendance_report_detail(p_start date DEFAULT NULL,p_end date DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$
SELECT scansafe_private.attendance_report_detail(p_start,p_end);
$f$;
REVOKE ALL ON FUNCTION public.get_scansafe_attendance_report_detail(date,date) FROM PUBLIC,anon,authenticated,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION public.get_scansafe_attendance_report_detail(date,date) TO authenticated;
DO $verify$ BEGIN
 IF has_function_privilege('anon','public.get_scansafe_attendance_report_detail(date,date)','EXECUTE') OR NOT has_function_privilege('authenticated','public.get_scansafe_attendance_report_detail(date,date)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected access'; END IF;
 BEGIN PERFORM scansafe_private.attendance_report_detail(NULL,NULL); RAISE EXCEPTION 'Unauthenticated access not blocked'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $verify$;
COMMIT;