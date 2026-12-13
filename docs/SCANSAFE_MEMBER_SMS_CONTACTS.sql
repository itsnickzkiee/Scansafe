-- Applied production migration; historical release evidence, do not rerun.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='20s';
CREATE TABLE scansafe_private.member_sms_contacts(
 person_id uuid PRIMARY KEY REFERENCES scansafe_private.verified_household_members(person_id) ON DELETE CASCADE,
 owner_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
 source_member_id bigint NOT NULL,
 verification_id bigint NOT NULL,
 number text NOT NULL CHECK(number ~ '^09[0-9]{9}$'),
 consent_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE scansafe_private.member_sms_contacts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.member_sms_contacts FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
CREATE FUNCTION scansafe_private.read_member_sms_contacts()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); packet jsonb; result jsonb;
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee account required'; END IF;
 packet:=scansafe_private.read_verified_members(NULL);
 SELECT coalesce(jsonb_agg(jsonb_build_object('person_id',v.person_id,'full_name',m.full_name,'relationship',m.relationship,'masked_number',CASE WHEN c.number IS NOT NULL THEN '*******'||right(c.number,4) END,'enabled',c.person_id IS NOT NULL) ORDER BY m.ordinal),'[]'::jsonb)
 INTO result FROM scansafe_private.verified_household_members v JOIN scansafe_private.household_roster_members m ON m.member_id=v.source_member_id
 LEFT JOIN scansafe_private.member_sms_contacts c ON c.person_id=v.person_id AND c.owner_id=uid AND c.source_member_id=v.source_member_id AND c.verification_id=v.verification_id
 WHERE packet->>'state'='verified' AND v.evacuee_id=(packet->>'evacuee_id')::bigint AND m.ordinal>1;
 RETURN jsonb_build_object('owner_id',uid,'evacuee_id',(packet->>'evacuee_id')::bigint,'state',packet->>'state','members',result);
END;
$f$;
CREATE FUNCTION scansafe_private.set_member_sms_contact(p_person uuid,p_number text,p_consent boolean)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); packet jsonb; v scansafe_private.verified_household_members%rowtype; n text:=btrim(coalesce(p_number,''));
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee account required'; END IF;
 packet:=scansafe_private.read_verified_members(NULL);
 IF packet->>'state'<>'verified' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Current verified household required'; END IF;
 SELECT x.* INTO v FROM scansafe_private.verified_household_members x JOIN scansafe_private.household_roster_members m ON m.member_id=x.source_member_id WHERE x.person_id=p_person AND x.evacuee_id=(packet->>'evacuee_id')::bigint AND m.ordinal>1 FOR UPDATE OF x;
 IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Member not eligible'; END IF;
 IF p_consent IS TRUE THEN
  IF n !~ '^09[0-9]{9}$' THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Valid mobile number required'; END IF;
  INSERT INTO scansafe_private.member_sms_contacts(person_id,owner_id,source_member_id,verification_id,number) VALUES(v.person_id,uid,v.source_member_id,v.verification_id,n)
  ON CONFLICT(person_id) DO UPDATE SET owner_id=excluded.owner_id,source_member_id=excluded.source_member_id,verification_id=excluded.verification_id,number=excluded.number,consent_at=now();
 ELSIF p_consent IS FALSE AND n='' THEN
  DELETE FROM scansafe_private.member_sms_contacts WHERE person_id=p_person AND owner_id=uid;
 ELSE RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Explicit consent or removal required'; END IF;
 RETURN scansafe_private.read_member_sms_contacts();
END;
$f$;
CREATE FUNCTION scansafe_private.household_sms_candidates(p_scope text)
RETURNS TABLE(number text,owner_id uuid,person_id uuid,consent_at timestamptz) LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT p.number,p.owner_id,NULL::uuid,p.updated_at FROM scansafe_private.sms_preferences p JOIN public.profiles pr ON pr.id=p.owner_id AND pr.role='evacuee'
 JOIN public.evacuees e ON e.auth_user_id=p.owner_id
 WHERE p.enabled AND p.number ~ '^09[0-9]{9}$' AND p.number=scansafe_private.sms_number(p.owner_id)
 AND (p_scope='registered' OR (p_scope='approved' AND e.approval_status='approved'))
 UNION ALL
 SELECT c.number,c.owner_id,c.person_id,c.consent_at FROM scansafe_private.member_sms_contacts c
 JOIN scansafe_private.verified_household_members v ON v.person_id=c.person_id AND v.source_member_id=c.source_member_id AND v.verification_id=c.verification_id
 JOIN scansafe_private.household_roster_members m ON m.member_id=v.source_member_id AND m.ordinal>1
 JOIN public.evacuees e ON e.evacuee_id=v.evacuee_id AND e.group_id=v.group_id AND e.auth_user_id=c.owner_id AND e.approval_status='approved'
 JOIN public.profiles pr ON pr.id=c.owner_id AND pr.role='evacuee'
 WHERE p_scope IN ('registered','approved') AND v.source_submission_id=(SELECT s.submission_id FROM scansafe_private.household_roster_submissions s WHERE s.evacuee_id=e.evacuee_id ORDER BY s.revision DESC LIMIT 1)
 AND e.group_size=(SELECT count(*) FROM scansafe_private.verified_household_members x WHERE x.evacuee_id=e.evacuee_id)
 AND NOT EXISTS(SELECT 1 FROM scansafe_private.verified_household_members x WHERE x.evacuee_id=e.evacuee_id AND (x.group_id IS DISTINCT FROM e.group_id OR x.source_submission_id IS DISTINCT FROM v.source_submission_id));
$f$;
CREATE FUNCTION scansafe_private.preview_household_sms_broadcast(p_scope text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); total int; reps int; members int;
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 IF p_scope IS NULL OR p_scope NOT IN ('registered','approved') THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid recipient scope'; END IF;
 SELECT count(DISTINCT c.number),count(DISTINCT c.number) FILTER(WHERE c.person_id IS NULL),count(DISTINCT c.number) FILTER(WHERE c.person_id IS NOT NULL)
 INTO total,reps,members FROM scansafe_private.household_sms_candidates(p_scope) c;
 RETURN jsonb_build_object('owner_id',uid,'scope',p_scope,'eligible_numbers',total,'representative_numbers',reps,'member_numbers',members,'limit',200);
END;
$f$;
CREATE FUNCTION public.get_scansafe_member_sms_contacts() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.read_member_sms_contacts(); $f$;
CREATE FUNCTION public.set_scansafe_member_sms_contact(p_person uuid,p_number text,p_consent boolean) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.set_member_sms_contact(p_person,p_number,p_consent); $f$;
CREATE FUNCTION public.preview_scansafe_household_sms_broadcast(p_scope text) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.preview_household_sms_broadcast(p_scope); $f$;
REVOKE ALL ON FUNCTION scansafe_private.household_sms_candidates(text) FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
REVOKE ALL ON FUNCTION scansafe_private.read_member_sms_contacts(),scansafe_private.set_member_sms_contact(uuid,text,boolean),scansafe_private.preview_household_sms_broadcast(text),public.get_scansafe_member_sms_contacts(),public.set_scansafe_member_sms_contact(uuid,text,boolean),public.preview_scansafe_household_sms_broadcast(text) FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.read_member_sms_contacts(),scansafe_private.set_member_sms_contact(uuid,text,boolean),scansafe_private.preview_household_sms_broadcast(text),public.get_scansafe_member_sms_contacts(),public.set_scansafe_member_sms_contact(uuid,text,boolean),public.preview_scansafe_household_sms_broadcast(text) TO authenticated;
DO $verify$ BEGIN
 IF has_table_privilege('authenticated','scansafe_private.member_sms_contacts','SELECT') OR has_function_privilege('authenticated','scansafe_private.household_sms_candidates(text)','EXECUTE') OR has_function_privilege('anon','public.preview_scansafe_household_sms_broadcast(text)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected recipient access'; END IF;
 BEGIN PERFORM scansafe_private.read_member_sms_contacts(); RAISE EXCEPTION 'Unauthenticated access not blocked'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM scansafe_private.preview_household_sms_broadcast('approved'); RAISE EXCEPTION 'Unauthenticated preview not blocked'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $verify$;
COMMIT;