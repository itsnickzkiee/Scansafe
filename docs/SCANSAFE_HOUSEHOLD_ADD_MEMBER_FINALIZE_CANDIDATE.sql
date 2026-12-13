-- CANDIDATE ONLY. Apply after SCANSAFE_HOUSEHOLD_ADD_MEMBER_REQUEST_CANDIDATE.sql.
-- Supports unassigned households and same-space expansion of a verified active whole-household reservation.
-- Existing assignment and attendance history remain immutable.
BEGIN;
ALTER TABLE scansafe_private.household_add_requests DROP CONSTRAINT household_add_requests_status_check;
ALTER TABLE scansafe_private.household_add_requests ADD CONSTRAINT household_add_requests_status_check CHECK(status IN ('pending','authorized','submitted','rejected','cancelled','expired','completed'));
ALTER TABLE scansafe_private.household_add_requests ADD COLUMN completed_at timestamptz, ADD COLUMN completed_by uuid REFERENCES public.profiles(id), ADD COLUMN new_person_id uuid REFERENCES scansafe_private.verified_household_members(person_id), ADD COLUMN applied_revision integer;
ALTER TABLE scansafe_private.household_add_requests ADD CONSTRAINT household_add_completed_fields CHECK(status<>'completed' OR (completed_at IS NOT NULL AND completed_by IS NOT NULL AND new_person_id IS NOT NULL AND applied_revision=roster_revision+1));
CREATE TABLE scansafe_private.household_add_events(
 request_id bigint PRIMARY KEY REFERENCES scansafe_private.household_add_requests(request_id),
 evacuee_id bigint NOT NULL REFERENCES public.evacuees(evacuee_id),
 group_id bigint NOT NULL REFERENCES public.evacuee_groups(group_id),
 actor_id uuid NOT NULL REFERENCES public.profiles(id),
 transaction_id bigint NOT NULL,
 old_submission_id bigint NOT NULL REFERENCES scansafe_private.household_roster_submissions(submission_id),
 new_revision integer NOT NULL,
 verification_id bigint NOT NULL REFERENCES scansafe_private.registration_verifications(verification_id),
 old_mapping jsonb NOT NULL,
 capacity_before jsonb,
 new_assignment_id bigint REFERENCES public.accommodation_assignments(assignment_id),
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(evacuee_id,new_revision)
);
ALTER TABLE scansafe_private.household_add_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.household_add_events FROM PUBLIC,anon,authenticated;

-- Preserve the original same-person correction guard. An addition needs its own
-- internal audit event AND current approved submitted request in the same transaction.
CREATE OR REPLACE FUNCTION scansafe_private.block_verified_roster_revision() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF EXISTS(SELECT 1 FROM scansafe_private.verified_household_members WHERE evacuee_id=NEW.evacuee_id)
 AND NOT (public.current_user_role()='admin' AND (
 EXISTS(SELECT 1 FROM scansafe_private.roster_reconciliation_events x WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.new_revision=NEW.revision AND x.action='same_person_correction' AND x.actor_id=auth.uid() AND x.transaction_id=txid_current())
 OR EXISTS(SELECT 1 FROM scansafe_private.household_add_events x JOIN scansafe_private.household_add_requests r ON r.request_id=x.request_id WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.new_revision=NEW.revision AND x.actor_id=auth.uid() AND x.transaction_id=txid_current() AND r.status='submitted' AND r.evacuee_id=x.evacuee_id AND r.group_id=x.group_id AND r.roster_revision+1=NEW.revision)
 )) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Verified household identities require an authorized reviewed transaction'; END IF;
 RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION scansafe_private.carry_reconciled_contact() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u scansafe_private.household_contact_updates%rowtype; v uuid;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM scansafe_private.roster_reconciliation_events x WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.action='same_person_correction' AND x.new_revision=NEW.revision AND x.actor_id=auth.uid() AND x.transaction_id=txid_current())
 AND NOT EXISTS(SELECT 1 FROM scansafe_private.household_add_events x WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.new_revision=NEW.revision AND x.actor_id=auth.uid() AND x.transaction_id=txid_current()) THEN RETURN NEW; END IF;
 SELECT auth_user_id INTO v FROM public.evacuees WHERE evacuee_id=NEW.evacuee_id;
 SELECT * INTO u FROM scansafe_private.household_contact_updates WHERE evacuee_id=NEW.evacuee_id ORDER BY revision DESC LIMIT 1;
 IF FOUND AND u.owner_id=v AND u.group_id=NEW.group_id AND u.roster_revision=NEW.revision-1 AND u.primary_contact=NEW.primary_contact THEN
 INSERT INTO scansafe_private.household_contact_updates(evacuee_id,group_id,owner_id,revision,roster_revision,primary_contact) VALUES(NEW.evacuee_id,NEW.group_id,v,u.revision+1,NEW.revision,u.primary_contact);
 END IF;
 RETURN NEW;
END $$;

-- Existing capacity/attendance state, never writes or infers physical presence.
CREATE FUNCTION scansafe_private.member_add_capacity_context(p_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE r scansafe_private.household_add_requests%rowtype; e public.evacuees%rowtype; a public.accommodation_assignments%rowtype; st public.scansafe_operation_stays%rowtype; sp public.accommodation_spaces%rowtype; op bigint; reserved bigint; present_count integer; b text; mobility boolean;
BEGIN
 IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 SELECT * INTO r FROM scansafe_private.household_add_requests WHERE request_id=p_id;
 IF NOT FOUND OR r.status<>'submitted' THEN RETURN jsonb_build_object('blocker','Submitted request required'); END IF;
 SELECT * INTO e FROM public.evacuees WHERE evacuee_id=r.evacuee_id AND group_id=r.group_id AND auth_user_id=r.owner_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('blocker','Household link changed'); END IF;
 IF EXISTS(SELECT 1 FROM split_stage.reservations WHERE group_id=e.group_id AND status<>'released') OR EXISTS(SELECT 1 FROM scansafe_private.household_split_proposals WHERE group_id=e.group_id) THEN RETURN jsonb_build_object('blocker','Split or managed reservation requires advanced reconciliation'); END IF;
 IF (SELECT count(*) FROM public.accommodation_assignments WHERE group_id=e.group_id AND assignment_status='active')=0 THEN
  b:=scansafe_private.roster_reconciliation_blocker(e.group_id);
  IF b IS NOT NULL OR EXISTS(SELECT 1 FROM scansafe_private.manual_allocation_reviews WHERE group_id=e.group_id) THEN RETURN jsonb_build_object('blocker','Prior operational history without an active whole-household assignment requires advanced reconciliation'); END IF;
  RETURN jsonb_build_object('blocker',NULL,'mode','unassigned','current_size',e.group_size,'proposed_size',e.group_size+1);
 END IF;
 IF (SELECT count(*) FROM public.accommodation_assignments WHERE group_id=e.group_id AND assignment_status='active')<>1 THEN RETURN jsonb_build_object('blocker','Ambiguous active assignments require reconciliation'); END IF;
 SELECT operation_id INTO op FROM public.scansafe_operations WHERE status='active';
 SELECT * INTO a FROM public.accommodation_assignments WHERE group_id=e.group_id AND assignment_status='active';
 SELECT * INTO st FROM public.scansafe_operation_stays WHERE group_id=e.group_id AND operation_id=op;
 SELECT * INTO sp FROM public.accommodation_spaces WHERE space_id=a.space_id;
 IF op IS NULL OR a.operation_id IS DISTINCT FROM op OR st.stay_id IS NULL OR st.status IS DISTINCT FROM 'assigned' OR st.released_at IS NOT NULL OR e.current_status IS DISTINCT FROM 'accommodated' OR a.occupant_count IS DISTINCT FROM e.group_size OR st.group_size IS DISTINCT FROM e.group_size THEN RETURN jsonb_build_object('blocker','Current whole-household assignment and stay must match verified roster'); END IF;
 IF EXISTS(SELECT 1 FROM public.scansafe_stay_history WHERE group_id=e.group_id) OR EXISTS(SELECT 1 FROM public.scansafe_operation_stays WHERE group_id=e.group_id AND stay_id<>st.stay_id) OR EXISTS(SELECT 1 FROM public.accommodation_assignments WHERE group_id=e.group_id AND operation_id IS DISTINCT FROM op) THEN RETURN jsonb_build_object('blocker','Prior admission or released stay requires advanced reconciliation'); END IF;
 IF EXISTS(SELECT 1 FROM public.need_requests WHERE group_id=e.group_id) THEN RETURN jsonb_build_object('blocker','Existing assistance request requires coordinated review before membership resize'); END IF;
 IF sp.space_id IS NULL OR sp.status='inactive' OR NOT ((sp.is_primary AND sp.space_type IN ('hallway','corridor','other')) OR (NOT sp.is_primary AND sp.space_type='overflow_room')) THEN RETURN jsonb_build_object('blocker','Current accommodation is not eligible'); END IF;
 SELECT coalesce(sum(reserved_slots),0) INTO reserved FROM scansafe_private.active_reservation_ledger WHERE space_id=sp.space_id;
 IF reserved IS DISTINCT FROM sp.current_occupancy::bigint OR reserved>sp.capacity OR reserved<0 OR (SELECT count(*) FROM scansafe_private.active_reservation_ledger WHERE group_id=e.group_id)<>1 OR NOT EXISTS(SELECT 1 FROM scansafe_private.active_reservation_ledger WHERE group_id=e.group_id AND reservation_mode='whole' AND reservation_id=a.assignment_id AND reserved_slots=e.group_size) THEN RETURN jsonb_build_object('blocker','Reservation ledger mismatch; reconcile occupancy first'); END IF;
 IF sp.capacity-reserved<1 THEN RETURN jsonb_build_object('blocker','No available slot in the current space. Transfer the household through the existing reviewed workflow before retrying.'); END IF;
 mobility:=coalesce((scansafe_private.group_suitability(e.group_id)->>'requires_accessibility')::boolean,false) OR coalesce((r.draft->'assistance_categories') ? 'mobility',false);
 IF mobility AND NOT coalesce(sp.accessible,false) THEN RETURN jsonb_build_object('blocker','Proposed household requires accessible accommodation. Review a suitable transfer first'); END IF;
 -- Existing arrival, departure and visit rows must be consistent with current admission.
 IF EXISTS(SELECT 1 FROM scansafe_private.member_arrivals m WHERE m.stay_id=st.stay_id AND (m.split_reservation_id IS NOT NULL OR NOT EXISTS(SELECT 1 FROM scansafe_private.verified_household_members v WHERE v.person_id=m.person_id AND v.group_id=e.group_id) OR NOT EXISTS(SELECT 1 FROM public.accommodation_assignments x WHERE x.assignment_id=m.assignment_id AND x.group_id=e.group_id AND x.operation_id=op))) OR EXISTS(SELECT 1 FROM scansafe_private.member_visits v WHERE v.stay_id=st.stay_id AND (v.admission_started_at IS DISTINCT FROM st.admitted_at OR v.split_reservation_id IS NOT NULL OR NOT EXISTS(SELECT 1 FROM scansafe_private.verified_household_members x WHERE x.person_id=v.person_id AND x.group_id=e.group_id))) THEN RETURN jsonb_build_object('blocker','Attendance requires advanced reconciliation'); END IF;
 IF EXISTS(SELECT 1 FROM scansafe_private.member_departures d WHERE d.stay_id=st.stay_id AND NOT EXISTS(SELECT 1 FROM scansafe_private.member_arrivals m WHERE m.stay_id=d.stay_id AND m.person_id=d.person_id)) OR EXISTS(SELECT 1 FROM scansafe_private.member_arrivals m WHERE m.stay_id=st.stay_id AND (NOT EXISTS(SELECT 1 FROM scansafe_private.member_visits v WHERE v.stay_id=m.stay_id AND v.person_id=m.person_id AND v.admission_started_at=st.admitted_at) OR (SELECT count(*) FROM scansafe_private.member_visits v WHERE v.stay_id=m.stay_id AND v.person_id=m.person_id AND v.departed_at IS NULL) IS DISTINCT FROM (CASE WHEN EXISTS(SELECT 1 FROM scansafe_private.member_departures d WHERE d.stay_id=m.stay_id AND d.person_id=m.person_id) THEN 0 ELSE 1 END)::bigint)) OR EXISTS(SELECT 1 FROM scansafe_private.member_visits v WHERE v.stay_id=st.stay_id AND NOT EXISTS(SELECT 1 FROM scansafe_private.member_arrivals m WHERE m.stay_id=v.stay_id AND m.person_id=v.person_id)) THEN RETURN jsonb_build_object('blocker','Individual attendance or visit ledger mismatch'); END IF;
 SELECT count(*) INTO present_count FROM scansafe_private.member_visits WHERE stay_id=st.stay_id AND admission_started_at=st.admitted_at AND departed_at IS NULL;
 IF present_count>e.group_size OR (st.checked_in_at IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scansafe_private.member_arrivals WHERE stay_id=st.stay_id)) THEN RETURN jsonb_build_object('blocker','Legacy group check-in or invalid attendance requires reconciliation'); END IF;
 RETURN jsonb_build_object('blocker',NULL,'mode','active_whole','assignment_id',a.assignment_id,'stay_id',st.stay_id,'operation_id',op,'space_id',sp.space_id,'space_name',coalesce(sp.space_name,sp.space_code),'current_size',e.group_size,'proposed_size',e.group_size+1,'capacity',sp.capacity,'reserved_slots',reserved,'present_count',present_count,'checked_in_at',st.checked_in_at);
END $$;
REVOKE ALL ON FUNCTION scansafe_private.member_add_capacity_context(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.member_add_capacity_context(bigint) TO authenticated;
CREATE FUNCTION public.get_scansafe_add_member_capacity(p_id bigint) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.member_add_capacity_context(p_id) $$;
REVOKE ALL ON FUNCTION public.get_scansafe_add_member_capacity(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.get_scansafe_add_member_capacity(bigint) TO authenticated;

CREATE FUNCTION scansafe_private.add_member_blocker(p_id bigint) RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE r scansafe_private.household_add_requests%rowtype; e public.evacuees%rowtype; b text;
BEGIN
 IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 SELECT * INTO r FROM scansafe_private.household_add_requests WHERE request_id=p_id;
 IF NOT FOUND OR r.status<>'submitted' THEN RETURN 'Submitted request required'; END IF;
 SELECT * INTO e FROM public.evacuees WHERE evacuee_id=r.evacuee_id AND group_id=r.group_id AND auth_user_id=r.owner_id;
 IF NOT FOUND OR e.approval_status IS DISTINCT FROM 'approved' OR e.group_size NOT BETWEEN 1 AND 49 THEN RETURN 'Approved household link or size changed'; END IF;
 IF r.roster_revision IS DISTINCT FROM (SELECT max(revision) FROM scansafe_private.household_roster_submissions WHERE evacuee_id=e.evacuee_id) THEN RETURN 'Roster revision changed; request must be reviewed again'; END IF;
 IF scansafe_private.read_verified_members(e.evacuee_id)->>'state' IS DISTINCT FROM 'verified' OR scansafe_private.group_suitability(e.group_id)->>'roster_state' IS DISTINCT FROM 'verified' THEN RETURN 'Verified roster requires reconciliation'; END IF;
 IF (SELECT count(*) FROM public.evacuees WHERE group_id=e.group_id)<>1 OR NOT EXISTS(SELECT 1 FROM public.evacuee_groups WHERE group_id=e.group_id AND group_size=e.group_size) THEN RETURN 'Household link or group size mismatch'; END IF;
 IF (SELECT count(*) FROM public.barcodes WHERE evacuee_id=e.evacuee_id AND status='active' AND nullif(btrim(barcode_value),'') IS NOT NULL)<>1 THEN RETURN 'Exactly one active representative barcode required'; END IF;
 b:=scansafe_private.member_add_capacity_context(p_id)->>'blocker';
 IF b IS NOT NULL THEN RETURN b; END IF;
 IF EXISTS(SELECT 1 FROM scansafe_private.household_correction_requests WHERE evacuee_id=e.evacuee_id AND status='pending') THEN RETURN 'Resolve pending household correction first'; END IF;
 RETURN NULL;
END $$;

CREATE FUNCTION scansafe_private.apply_add_member(p_id bigint,p_version integer,p_note text,p_checks jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); r scansafe_private.household_add_requests%rowtype; e public.evacuees%rowtype; s scansafe_private.household_roster_submissions%rowtype; b text; p jsonb; why text:=btrim(coalesce(p_note,'')); rev integer; sid bigint; vid bigint; mid bigint; pid uuid; n integer; oldmap jsonb; phone text; cats text[]; barcode_before bigint; barcode_after bigint; cap jsonb; cap_locked jsonb; new_assignment bigint;
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 IF length(why) NOT BETWEEN 1 AND 500 OR NOT coalesce(p_checks @> '{"identity":true,"address":true,"household":true,"assistance":true}'::jsonb,false) THEN RAISE EXCEPTION 'Complete verification checks and review note'; END IF;
 PERFORM pg_advisory_xact_lock(1363433499::bigint);
 SELECT * INTO r FROM scansafe_private.household_add_requests WHERE request_id=p_id FOR UPDATE;
 IF NOT FOUND OR r.status<>'submitted' OR r.version IS DISTINCT FROM p_version THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Request changed or already processed'; END IF;
 PERFORM 1 FROM public.evacuee_groups WHERE group_id=r.group_id FOR UPDATE;
 SELECT * INTO e FROM public.evacuees WHERE evacuee_id=r.evacuee_id AND group_id=r.group_id AND auth_user_id=r.owner_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registration link changed'; END IF;
 b:=scansafe_private.add_member_blocker(p_id);
 IF b IS NOT NULL THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE=b; END IF;
 cap:=scansafe_private.member_add_capacity_context(p_id);
 IF cap->>'blocker' IS NOT NULL THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE=cap->>'blocker'; END IF;
 IF cap->>'mode'='active_whole' THEN
  IF p_checks->'capacity_review' IS DISTINCT FROM cap THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Reviewed capacity or attendance changed; refresh and confirm again'; END IF;
  PERFORM 1 FROM public.barcodes WHERE evacuee_id=e.evacuee_id FOR UPDATE;
  PERFORM 1 FROM public.accommodation_assignments WHERE assignment_id=(cap->>'assignment_id')::bigint FOR UPDATE;
  PERFORM 1 FROM public.scansafe_operation_stays WHERE stay_id=(cap->>'stay_id')::bigint FOR UPDATE;
  PERFORM 1 FROM public.accommodation_spaces WHERE space_id=(cap->>'space_id')::bigint FOR UPDATE;
  cap_locked:=scansafe_private.member_add_capacity_context(p_id);
  IF cap_locked IS DISTINCT FROM cap OR cap_locked->>'blocker' IS NOT NULL THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Capacity or attendance changed; refresh review'; END IF;
  PERFORM scansafe_private.assert_space_reservations((cap->>'space_id')::bigint);
 END IF;
 p:=scansafe_private.registration_review_packet(e.evacuee_id);
 IF NOT coalesce((p->>'roster_ready')::boolean,false) OR NOT coalesce((p->>'id_ready')::boolean,false) OR (p->>'duplicate_count')::integer IS DISTINCT FROM 0 OR nullif(p->>'review_token','') IS NULL THEN RAISE EXCEPTION 'Complete roster, private ID and duplicate review required'; END IF;
 SELECT * INTO s FROM scansafe_private.household_roster_submissions WHERE evacuee_id=e.evacuee_id ORDER BY revision DESC LIMIT 1;
 IF NOT FOUND OR s.revision<>r.roster_revision OR s.group_id<>e.group_id OR s.declared_size<>e.group_size OR (SELECT count(*) FROM scansafe_private.household_roster_members WHERE submission_id=s.submission_id)<>e.group_size THEN RAISE EXCEPTION 'Roster mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM scansafe_private.verified_household_members x JOIN scansafe_private.household_roster_members m ON m.member_id=x.source_member_id WHERE x.group_id=e.group_id AND x.source_submission_id=s.submission_id AND lower(btrim(m.full_name))=lower(btrim(r.draft->>'full_name')) AND m.birth_date IS NOT DISTINCT FROM (r.draft->>'birth_date')::date) THEN RAISE EXCEPTION 'Potential duplicate household member'; END IF;
 -- Cross-household exact name/date match is a conservative review blocker, not automatic merging.
 IF EXISTS(SELECT 1 FROM scansafe_private.verified_household_members x JOIN scansafe_private.household_roster_members m ON m.member_id=x.source_member_id WHERE x.group_id<>e.group_id AND lower(btrim(m.full_name))=lower(btrim(r.draft->>'full_name')) AND m.birth_date IS NOT DISTINCT FROM (r.draft->>'birth_date')::date) THEN RAISE EXCEPTION 'Potential duplicate verified identity in another household; specialist review required'; END IF;
 IF r.draft IS NULL OR nullif(btrim(r.draft->>'full_name'),'') IS NULL OR coalesce(r.draft->>'relationship','') NOT IN ('Spouse','Child','Parent','Sibling','Grandparent','Grandchild','Guardian','Other') THEN RAISE EXCEPTION 'Invalid submitted member'; END IF;
 SELECT coalesce(array_agg(DISTINCT c ORDER BY c),'{}'::text[]) INTO cats FROM jsonb_array_elements_text(coalesce(r.draft->'assistance_categories','[]'::jsonb)) c;
 IF NOT cats <@ ARRAY['mobility','medical','maternal','infant','senior','sensory','medication','other']::text[] THEN RAISE EXCEPTION 'Invalid assistance categories'; END IF;
 phone:=scansafe_private.sms_number(e.auth_user_id);
 IF phone IS NULL OR phone !~ '^09[0-9]{9}$' THEN RAISE EXCEPTION 'Resolve primary contact before applying membership'; END IF;
 SELECT barcode_id INTO barcode_before FROM public.barcodes WHERE evacuee_id=e.evacuee_id AND status='active' FOR UPDATE;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.person_id),'[]'::jsonb) INTO oldmap FROM scansafe_private.verified_household_members x WHERE x.evacuee_id=e.evacuee_id;
 rev:=s.revision+1;
 INSERT INTO scansafe_private.registration_verifications(evacuee_id,reviewer_id,review_token,roster_revision,registration_revision,transaction_id,checks) VALUES(e.evacuee_id,u,p->>'review_token',rev,e.registration_revision+1,txid_current(),p_checks) RETURNING verification_id INTO vid;
 INSERT INTO scansafe_private.household_add_events(request_id,evacuee_id,group_id,actor_id,transaction_id,old_submission_id,new_revision,verification_id,old_mapping) VALUES(r.request_id,e.evacuee_id,e.group_id,u,txid_current(),s.submission_id,rev,vid,oldmap);
 INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact,alternate_contact,emergency_name,emergency_contact,emergency_relationship,submitted_by) VALUES(e.evacuee_id,e.group_id,rev,e.group_size+1,phone,s.alternate_contact,s.emergency_name,s.emergency_contact,s.emergency_relationship,u) RETURNING submission_id INTO sid;
 INSERT INTO scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship,assistance_categories,assistance_notes) SELECT sid,ordinal,full_name,birth_date,gender,relationship,assistance_categories,assistance_notes FROM scansafe_private.household_roster_members WHERE submission_id=s.submission_id;
 INSERT INTO scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship,assistance_categories,assistance_notes) VALUES(sid,e.group_size+1,r.draft->>'full_name',(r.draft->>'birth_date')::date,r.draft->>'gender',r.draft->>'relationship',cats,'') RETURNING member_id INTO mid;
 -- Existing individual identities stay stable; only their source revision changes.
 -- Carry only consent bound to an unchanged identity and previous verified mapping.
 UPDATE scansafe_private.member_sms_contacts c SET source_member_id=mnew.member_id,verification_id=vid FROM scansafe_private.verified_household_members x JOIN scansafe_private.household_roster_members mold ON mold.member_id=x.source_member_id JOIN scansafe_private.household_roster_members mnew ON mnew.submission_id=sid AND mnew.ordinal=mold.ordinal WHERE c.person_id=x.person_id AND c.owner_id=e.auth_user_id AND c.source_member_id=x.source_member_id AND c.verification_id=x.verification_id AND x.evacuee_id=e.evacuee_id AND x.source_submission_id=s.submission_id AND mold.submission_id=s.submission_id;
 UPDATE scansafe_private.verified_household_members x SET source_member_id=mnew.member_id,source_submission_id=sid,verification_id=vid,verified_at=now() FROM scansafe_private.household_roster_members mold JOIN scansafe_private.household_roster_members mnew ON mnew.submission_id=sid AND mnew.ordinal=mold.ordinal WHERE x.evacuee_id=e.evacuee_id AND x.source_submission_id=s.submission_id AND x.source_member_id=mold.member_id AND mold.submission_id=s.submission_id;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>e.group_size THEN RAISE EXCEPTION 'Existing person mapping count changed'; END IF;
 INSERT INTO scansafe_private.verified_household_members(evacuee_id,group_id,source_member_id,source_submission_id,verification_id) VALUES(e.evacuee_id,e.group_id,mid,sid,vid) RETURNING person_id INTO pid;
 UPDATE public.evacuee_groups SET group_size=e.group_size+1 WHERE group_id=e.group_id AND group_size=e.group_size;
 IF NOT FOUND THEN RAISE EXCEPTION 'Group size changed'; END IF;
 UPDATE public.evacuees SET group_size=e.group_size+1,registration_revision=e.registration_revision+1 WHERE evacuee_id=e.evacuee_id AND group_size=e.group_size AND registration_revision=e.registration_revision;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registration revision changed'; END IF;
 IF scansafe_private.read_verified_members(e.evacuee_id)->>'state' IS DISTINCT FROM 'verified' OR scansafe_private.group_suitability(e.group_id)->>'roster_state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'Final roster and ILP suitability verification failed'; END IF;
 SELECT barcode_id INTO barcode_after FROM public.barcodes WHERE evacuee_id=e.evacuee_id AND status='active';
 IF barcode_after IS DISTINCT FROM barcode_before OR (SELECT count(*) FROM public.barcodes WHERE evacuee_id=e.evacuee_id AND status='active')<>1 THEN RAISE EXCEPTION 'Representative barcode changed'; END IF;
 IF cap->>'mode'='active_whole' THEN
  -- Historical assignments are immutable. Replace the active reservation in the same space,
  -- with one additional slot. Prior visits retain their original assignment references.
  UPDATE public.accommodation_assignments SET assignment_status='completed',completed_at=now() WHERE assignment_id=(cap->>'assignment_id')::bigint AND assignment_status='active' AND occupant_count=e.group_size;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active reservation changed'; END IF;
  UPDATE public.accommodation_spaces SET current_occupancy=current_occupancy+1 WHERE space_id=(cap->>'space_id')::bigint AND status<>'inactive' AND current_occupancy=(cap->>'reserved_slots')::integer AND capacity-current_occupancy>=1;
  IF NOT FOUND THEN RAISE EXCEPTION 'Capacity changed during approval'; END IF;
  INSERT INTO public.accommodation_assignments(group_id,space_id,assigned_by,assignment_status,override_flag,operation_id) VALUES(e.group_id,(cap->>'space_id')::bigint,u,'active',false,(cap->>'operation_id')::bigint) RETURNING assignment_id INTO new_assignment;
  UPDATE public.scansafe_operation_stays SET group_size=e.group_size+1,members=public.scansafe_operations_members(e.group_id),checked_in_at=NULL WHERE stay_id=(cap->>'stay_id')::bigint AND status='assigned' AND released_at IS NULL AND group_size=e.group_size;
  IF NOT FOUND THEN RAISE EXCEPTION 'Stay changed during approval'; END IF;
  PERFORM scansafe_private.assert_space_reservations((cap->>'space_id')::bigint);
  IF NOT EXISTS(SELECT 1 FROM public.accommodation_assignments WHERE assignment_id=new_assignment AND group_id=e.group_id AND assignment_status='active' AND occupant_count=e.group_size+1) OR (SELECT count(*) FROM scansafe_private.active_reservation_ledger WHERE group_id=e.group_id)<>1 THEN RAISE EXCEPTION 'Replacement reservation mismatch'; END IF;
  IF EXISTS(SELECT 1 FROM scansafe_private.member_arrivals WHERE person_id=pid) OR EXISTS(SELECT 1 FROM scansafe_private.member_visits WHERE person_id=pid) OR (SELECT count(*) FROM scansafe_private.member_visits WHERE stay_id=(cap->>'stay_id')::bigint AND departed_at IS NULL) IS DISTINCT FROM (cap->>'present_count')::bigint THEN RAISE EXCEPTION 'Attendance changed during approval'; END IF;
  UPDATE scansafe_private.household_add_events SET capacity_before=cap,new_assignment_id=new_assignment WHERE request_id=r.request_id;
  -- Scanner's existing review token includes roster, group size, assignment and arrivals.
  -- Do not auto-arrive or mutate any existing attendance rows.
 ELSIF scansafe_private.roster_reconciliation_blocker(e.group_id) IS NOT NULL THEN RAISE EXCEPTION 'Operational history changed during approval';
 END IF;
 UPDATE scansafe_private.household_add_requests SET status='completed',completed_at=now(),completed_by=u,applied_revision=rev,new_person_id=pid,review_note=why,version=version+1,draft=NULL WHERE request_id=r.request_id;
 INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,r.owner_id,'Household membership completed','Your proposed member is verified. The official household roster has been updated. Existing representative barcode is unchanged.','info','active','specific','system');
 RETURN scansafe_private.add_member_packet();
END $$;
CREATE FUNCTION public.get_scansafe_add_member_blocker(p_id bigint) RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.add_member_blocker(p_id) $$;
CREATE FUNCTION public.apply_scansafe_add_member(p_id bigint,p_version integer,p_note text,p_checks jsonb) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.apply_add_member(p_id,p_version,p_note,p_checks) $$;
REVOKE ALL ON FUNCTION scansafe_private.add_member_blocker(bigint),scansafe_private.apply_add_member(bigint,integer,text,jsonb),public.get_scansafe_add_member_blocker(bigint),public.apply_scansafe_add_member(bigint,integer,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.add_member_blocker(bigint),scansafe_private.apply_add_member(bigint,integer,text,jsonb),public.get_scansafe_add_member_blocker(bigint),public.apply_scansafe_add_member(bigint,integer,text,jsonb) TO authenticated;
COMMIT;
