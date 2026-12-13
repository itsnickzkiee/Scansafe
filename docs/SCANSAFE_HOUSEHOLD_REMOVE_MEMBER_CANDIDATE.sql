-- Candidate only. Apply after the member addition and finalization candidates.
-- Removal supports an unassigned household with no operational history.
BEGIN;
CREATE TABLE scansafe_private.household_remove_requests (
 request_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 evacuee_id bigint NOT NULL REFERENCES public.evacuees(evacuee_id),
 group_id bigint NOT NULL REFERENCES public.evacuee_groups(group_id),
 owner_id uuid NOT NULL REFERENCES public.profiles(id),
 roster_revision integer NOT NULL CHECK(roster_revision>0),
 person_id uuid NOT NULL,
 member_name text NOT NULL,
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 500),
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','authorized','submitted','rejected','cancelled','expired','completed')),
 version integer NOT NULL DEFAULT 1 CHECK(version>0),
 created_at timestamptz NOT NULL DEFAULT now(),
 reviewed_by uuid REFERENCES public.profiles(id),
 review_note text,
 expires_at timestamptz,
 submitted_at timestamptz,
 completed_at timestamptz,
 CHECK(status<>'authorized' OR (reviewed_by IS NOT NULL AND expires_at IS NOT NULL)),
 CHECK(status<>'submitted' OR submitted_at IS NOT NULL),
 CHECK(status<>'completed' OR completed_at IS NOT NULL)
);
ALTER TABLE scansafe_private.household_remove_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.household_remove_requests FROM PUBLIC,anon,authenticated;
CREATE UNIQUE INDEX household_remove_one_open ON scansafe_private.household_remove_requests(evacuee_id) WHERE status IN ('pending','authorized','submitted');

CREATE TABLE scansafe_private.household_remove_events (
 request_id bigint PRIMARY KEY REFERENCES scansafe_private.household_remove_requests(request_id),
 evacuee_id bigint NOT NULL REFERENCES public.evacuees(evacuee_id),
 group_id bigint NOT NULL REFERENCES public.evacuee_groups(group_id),
 actor_id uuid NOT NULL REFERENCES public.profiles(id),
 transaction_id bigint NOT NULL,
 old_submission_id bigint NOT NULL REFERENCES scansafe_private.household_roster_submissions(submission_id),
 new_revision integer NOT NULL,
 verification_id bigint NOT NULL REFERENCES scansafe_private.registration_verifications(verification_id),
 removed_person_id uuid NOT NULL UNIQUE,
 removed_source_member_id bigint NOT NULL REFERENCES scansafe_private.household_roster_members(member_id),
 old_mapping jsonb NOT NULL,
 consent_revoked boolean NOT NULL,
 reason text NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(evacuee_id,new_revision)
);
ALTER TABLE scansafe_private.household_remove_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.household_remove_events FROM PUBLIC,anon,authenticated;

-- Completed addition requests are historical records, not references to a live roster.
-- The removal event retains the removed person's stable UUID and original source.
ALTER TABLE scansafe_private.household_add_requests DROP CONSTRAINT household_add_requests_new_person_id_fkey;

CREATE FUNCTION scansafe_private.guard_open_membership_request() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM pg_advisory_xact_lock(1363433499::bigint);
 IF TG_TABLE_NAME='household_remove_requests' THEN
  UPDATE scansafe_private.household_add_requests SET status='expired',version=version+1 WHERE evacuee_id=NEW.evacuee_id AND status='authorized' AND expires_at<=now();
  IF EXISTS(SELECT 1 FROM scansafe_private.household_add_requests WHERE evacuee_id=NEW.evacuee_id AND status IN ('pending','authorized','submitted')) THEN RAISE EXCEPTION 'An addition request is already active'; END IF;
 ELSE
  UPDATE scansafe_private.household_remove_requests SET status='expired',version=version+1 WHERE evacuee_id=NEW.evacuee_id AND status='authorized' AND expires_at<=now();
  IF EXISTS(SELECT 1 FROM scansafe_private.household_remove_requests WHERE evacuee_id=NEW.evacuee_id AND status IN ('pending','authorized','submitted')) THEN RAISE EXCEPTION 'A removal request is already active'; END IF;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION scansafe_private.guard_open_membership_request() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER household_remove_exclusive BEFORE INSERT ON scansafe_private.household_remove_requests FOR EACH ROW EXECUTE FUNCTION scansafe_private.guard_open_membership_request();
CREATE TRIGGER household_add_exclusive BEFORE INSERT ON scansafe_private.household_add_requests FOR EACH ROW EXECUTE FUNCTION scansafe_private.guard_open_membership_request();

CREATE FUNCTION scansafe_private.remove_member_blocker(p_id bigint) RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE r scansafe_private.household_remove_requests%rowtype; e public.evacuees%rowtype;
BEGIN
 IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 SELECT * INTO r FROM scansafe_private.household_remove_requests WHERE request_id=p_id;
 IF NOT FOUND OR r.status NOT IN ('pending','authorized','submitted') THEN RETURN 'Current removal request required'; END IF;
 SELECT * INTO e FROM public.evacuees WHERE evacuee_id=r.evacuee_id AND group_id=r.group_id AND auth_user_id=r.owner_id;
 IF NOT FOUND OR e.approval_status IS DISTINCT FROM 'approved' OR e.group_size NOT BETWEEN 2 AND 50 OR e.current_status NOT IN ('registered','verified') THEN RETURN 'Approved unassigned household with at least two members required'; END IF;
 IF r.roster_revision IS DISTINCT FROM (SELECT max(revision) FROM scansafe_private.household_roster_submissions WHERE evacuee_id=e.evacuee_id) THEN RETURN 'Roster changed; submit a new request'; END IF;
 IF scansafe_private.read_verified_members(e.evacuee_id)->>'state' IS DISTINCT FROM 'verified' OR scansafe_private.group_suitability(e.group_id)->>'roster_state' IS DISTINCT FROM 'verified' OR (SELECT count(*) FROM public.evacuees WHERE group_id=e.group_id)<>1 THEN RETURN 'Verified household requires reconciliation'; END IF;
 IF NOT EXISTS(SELECT 1 FROM scansafe_private.verified_household_members v JOIN scansafe_private.household_roster_members m ON m.member_id=v.source_member_id JOIN scansafe_private.household_roster_submissions s ON s.submission_id=v.source_submission_id WHERE v.person_id=r.person_id AND v.evacuee_id=e.evacuee_id AND v.group_id=e.group_id AND s.revision=r.roster_revision AND m.ordinal>1 AND m.relationship<>'Representative') THEN RETURN 'Selected non-representative member is no longer eligible'; END IF;
 IF scansafe_private.roster_reconciliation_blocker(e.group_id) IS NOT NULL OR EXISTS(SELECT 1 FROM scansafe_private.manual_allocation_reviews WHERE group_id=e.group_id) OR EXISTS(SELECT 1 FROM split_stage.reservations WHERE group_id=e.group_id) THEN RETURN 'Existing reservation, stay, scan, assistance or attendance history requires advanced removal reconciliation'; END IF;
 IF EXISTS(SELECT 1 FROM scansafe_private.household_correction_requests WHERE evacuee_id=e.evacuee_id AND status='pending') THEN RETURN 'Resolve the pending household correction first'; END IF;
 IF (SELECT count(*) FROM public.barcodes WHERE evacuee_id=e.evacuee_id AND status='active' AND nullif(btrim(barcode_value),'') IS NOT NULL)<>1 THEN RETURN 'Exactly one active representative barcode required'; END IF;
 RETURN NULL;
END $$;

CREATE FUNCTION scansafe_private.remove_member_packet() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); k text:=public.current_user_role(); e public.evacuees%rowtype; opts jsonb:='[]'; items jsonb; eligible boolean:=false; add_active boolean:=false;
BEGIN
 IF u IS NULL OR k IS NULL OR k NOT IN ('admin','evacuee') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Authorized account required'; END IF;
 IF k='evacuee' THEN
  SELECT * INTO e FROM public.evacuees WHERE auth_user_id=u;
  IF FOUND AND e.approval_status='approved' AND e.group_size>1 AND scansafe_private.read_verified_members(NULL)->>'state'='verified' THEN
   eligible:=true;
   SELECT coalesce(jsonb_agg(jsonb_build_object('person_id',v.person_id,'full_name',m.full_name,'relationship',m.relationship) ORDER BY m.ordinal),'[]'::jsonb) INTO opts FROM scansafe_private.verified_household_members v JOIN scansafe_private.household_roster_members m ON m.member_id=v.source_member_id WHERE v.evacuee_id=e.evacuee_id AND v.group_id=e.group_id AND m.ordinal>1 AND m.relationship<>'Representative';
  END IF;
  SELECT EXISTS(SELECT 1 FROM scansafe_private.household_add_requests WHERE owner_id=u AND (status IN ('pending','submitted') OR status='authorized' AND expires_at>now())) INTO add_active;
 END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC,q.request_id DESC),'[]'::jsonb) INTO items FROM (
 SELECT r.request_id,r.evacuee_id,r.roster_revision,r.person_id,r.member_name,r.reason,CASE WHEN r.status='authorized' AND r.expires_at<=now() THEN 'expired' ELSE r.status END AS status,r.version,r.created_at,r.review_note,r.expires_at,CASE WHEN k='admin' THEN linked.registration_code END AS registration_code,CASE WHEN k='admin' AND r.status IN ('pending','authorized','submitted') THEN scansafe_private.remove_member_blocker(r.request_id) END AS blocker
 FROM scansafe_private.household_remove_requests r JOIN public.evacuees linked ON linked.evacuee_id=r.evacuee_id AND linked.group_id=r.group_id AND linked.auth_user_id=r.owner_id WHERE k='admin' OR r.owner_id=u ORDER BY (r.status IN ('pending','authorized','submitted')) DESC,r.created_at DESC LIMIT 100
 ) q;
 RETURN jsonb_build_object('viewer_id',u,'role',k,'eligible',eligible,'add_active',add_active,'options',opts,'items',items);
END $$;

CREATE FUNCTION scansafe_private.request_remove_member(p_person uuid,p_reason text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); e public.evacuees%rowtype; rev integer; nm text; why text:=btrim(coalesce(p_reason,''));
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee required'; END IF;
 IF p_person IS NULL OR length(why) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'Select a member and provide a reason'; END IF;
 PERFORM pg_advisory_xact_lock(1363433499::bigint);
 SELECT * INTO e FROM public.evacuees WHERE auth_user_id=u FOR UPDATE;
 IF NOT FOUND OR e.approval_status IS DISTINCT FROM 'approved' OR e.group_size NOT BETWEEN 2 AND 50 OR scansafe_private.read_verified_members(NULL)->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'Verified household required'; END IF;
 SELECT max(revision) INTO rev FROM scansafe_private.household_roster_submissions WHERE evacuee_id=e.evacuee_id;
 SELECT m.full_name INTO nm FROM scansafe_private.verified_household_members v JOIN scansafe_private.household_roster_members m ON m.member_id=v.source_member_id JOIN scansafe_private.household_roster_submissions s ON s.submission_id=v.source_submission_id WHERE v.person_id=p_person AND v.evacuee_id=e.evacuee_id AND v.group_id=e.group_id AND s.revision=rev AND m.ordinal>1 AND m.relationship<>'Representative';
 IF NOT FOUND THEN RAISE EXCEPTION 'Select a non-representative member of your own verified household'; END IF;
 UPDATE scansafe_private.household_remove_requests SET status='expired',version=version+1 WHERE evacuee_id=e.evacuee_id AND status='authorized' AND expires_at<=now();
 INSERT INTO scansafe_private.household_remove_requests(evacuee_id,group_id,owner_id,roster_revision,person_id,member_name,reason) VALUES(e.evacuee_id,e.group_id,u,rev,p_person,nm,why);
 INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,NULL,'Household removal request','A household requested permission to remove a verified member. Review Membership Requests.','info','active','staff','system');
 RETURN scansafe_private.remove_member_packet();
END $$;

CREATE FUNCTION scansafe_private.transition_remove_member(p_id bigint,p_version integer,p_action text,p_note text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); k text:=public.current_user_role(); r scansafe_private.household_remove_requests%rowtype; why text:=btrim(coalesce(p_note,'')); title text; msg text; b text;
BEGIN
 IF u IS NULL OR k IS NULL OR k NOT IN ('admin','evacuee') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Authorized account required'; END IF;
 PERFORM pg_advisory_xact_lock(1363433499::bigint);
 SELECT * INTO r FROM scansafe_private.household_remove_requests WHERE request_id=p_id AND (k='admin' OR owner_id=u) FOR UPDATE;
 IF NOT FOUND OR r.version IS DISTINCT FROM p_version THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Request changed or unavailable'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.evacuees WHERE evacuee_id=r.evacuee_id AND group_id=r.group_id AND auth_user_id=r.owner_id) THEN RAISE EXCEPTION 'Registration link changed'; END IF;
 IF p_action='authorize' AND k='admin' AND r.status='pending' THEN
  IF length(why) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'Enter review note'; END IF;
  b:=scansafe_private.remove_member_blocker(p_id); IF b IS NOT NULL THEN RAISE EXCEPTION '%',b; END IF;
  UPDATE scansafe_private.household_remove_requests SET status='authorized',reviewed_by=u,review_note=why,expires_at=now()+interval '7 days',version=version+1 WHERE request_id=p_id;
  title:='Household removal authorized';msg:='Confirm your requested removal in Family members within seven days. No member has been removed.';
 ELSIF p_action='submit' AND k='evacuee' AND r.status='authorized' AND r.expires_at>now() THEN
  IF r.roster_revision IS DISTINCT FROM (SELECT max(revision) FROM scansafe_private.household_roster_submissions WHERE evacuee_id=r.evacuee_id) OR scansafe_private.read_verified_members(NULL)->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'Roster changed; submit a new request'; END IF;
  UPDATE scansafe_private.household_remove_requests SET status='submitted',submitted_at=now(),version=version+1 WHERE request_id=p_id;
  INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,NULL,'Household removal submitted','A confirmed member removal is awaiting final administrator verification.','info','active','staff','system');
 ELSIF p_action='reject' AND k='admin' AND r.status IN ('pending','authorized','submitted') THEN
  IF length(why) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'Enter rejection reason'; END IF;
  UPDATE scansafe_private.household_remove_requests SET status='rejected',reviewed_by=u,review_note=why,version=version+1 WHERE request_id=p_id;
  title:='Household removal rejected';msg:='Your removal request was rejected. Review the administrator note in Family members.';
 ELSIF p_action='cancel' AND k='evacuee' AND r.status IN ('pending','authorized','submitted') THEN
  UPDATE scansafe_private.household_remove_requests SET status='cancelled',version=version+1 WHERE request_id=p_id;
 ELSE RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Action not allowed for this state or role'; END IF;
 IF title IS NOT NULL THEN INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,r.owner_id,title,msg,'info','active','specific','system'); END IF;
 RETURN scansafe_private.remove_member_packet();
END $$;

CREATE FUNCTION scansafe_private.apply_remove_member(p_id bigint,p_version integer,p_note text,p_checks jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); r scansafe_private.household_remove_requests%rowtype; e public.evacuees%rowtype; s scansafe_private.household_roster_submissions%rowtype; target scansafe_private.verified_household_members%rowtype; old_ordinal integer; rev integer; sid bigint; vid bigint; n integer; b text; review jsonb; oldmap jsonb; phone text; why text:=btrim(coalesce(p_note,'')); had_consent boolean; barcode_before bigint;
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 IF length(why) NOT BETWEEN 1 AND 500 OR NOT coalesce(p_checks @> '{"identity":true,"household":true,"no_operational_history":true,"assistance":true}'::jsonb,false) THEN RAISE EXCEPTION 'Complete all removal review checks and note'; END IF;
 PERFORM pg_advisory_xact_lock(1363433499::bigint);
 SELECT * INTO r FROM scansafe_private.household_remove_requests WHERE request_id=p_id FOR UPDATE;
 IF NOT FOUND OR r.status<>'submitted' OR r.version IS DISTINCT FROM p_version THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Request changed or already processed'; END IF;
 PERFORM 1 FROM public.evacuee_groups WHERE group_id=r.group_id FOR UPDATE;
 SELECT * INTO e FROM public.evacuees WHERE evacuee_id=r.evacuee_id AND group_id=r.group_id AND auth_user_id=r.owner_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registration link changed'; END IF;
 b:=scansafe_private.remove_member_blocker(p_id); IF b IS NOT NULL THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE=b; END IF;
 review:=scansafe_private.registration_review_packet(e.evacuee_id);
 IF NOT coalesce((review->>'roster_ready')::boolean,false) OR NOT coalesce((review->>'id_ready')::boolean,false) OR (review->>'duplicate_count')::integer IS DISTINCT FROM 0 OR nullif(review->>'review_token','') IS NULL THEN RAISE EXCEPTION 'Complete roster, private ID and duplicate review required'; END IF;
 SELECT * INTO s FROM scansafe_private.household_roster_submissions WHERE evacuee_id=e.evacuee_id ORDER BY revision DESC LIMIT 1;
 SELECT * INTO target FROM scansafe_private.verified_household_members WHERE person_id=r.person_id AND evacuee_id=e.evacuee_id AND group_id=e.group_id AND source_submission_id=s.submission_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Member mapping changed'; END IF;
 SELECT ordinal INTO old_ordinal FROM scansafe_private.household_roster_members WHERE member_id=target.source_member_id AND submission_id=s.submission_id AND relationship<>'Representative';
 IF old_ordinal IS NULL OR old_ordinal<=1 OR s.revision<>r.roster_revision OR s.declared_size<>e.group_size OR (SELECT count(*) FROM scansafe_private.household_roster_members WHERE submission_id=s.submission_id)<>e.group_size THEN RAISE EXCEPTION 'Roster or representative mismatch'; END IF;
 phone:=scansafe_private.sms_number(e.auth_user_id); IF phone IS NULL OR phone !~ '^09[0-9]{9}$' THEN RAISE EXCEPTION 'Resolve primary contact first'; END IF;
 SELECT barcode_id INTO barcode_before FROM public.barcodes WHERE evacuee_id=e.evacuee_id AND status='active' FOR UPDATE;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.person_id),'[]'::jsonb) INTO oldmap FROM scansafe_private.verified_household_members x WHERE x.evacuee_id=e.evacuee_id;
 SELECT EXISTS(SELECT 1 FROM scansafe_private.member_sms_contacts WHERE person_id=r.person_id) INTO had_consent;
 rev:=s.revision+1;
 INSERT INTO scansafe_private.registration_verifications(evacuee_id,reviewer_id,review_token,roster_revision,registration_revision,transaction_id,checks) VALUES(e.evacuee_id,u,review->>'review_token',rev,e.registration_revision+1,txid_current(),p_checks) RETURNING verification_id INTO vid;
 INSERT INTO scansafe_private.household_remove_events(request_id,evacuee_id,group_id,actor_id,transaction_id,old_submission_id,new_revision,verification_id,removed_person_id,removed_source_member_id,old_mapping,consent_revoked,reason) VALUES(r.request_id,e.evacuee_id,e.group_id,u,txid_current(),s.submission_id,rev,vid,r.person_id,target.source_member_id,oldmap,had_consent,why);
 INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact,alternate_contact,emergency_name,emergency_contact,emergency_relationship,submitted_by) VALUES(e.evacuee_id,e.group_id,rev,e.group_size-1,phone,s.alternate_contact,s.emergency_name,s.emergency_contact,s.emergency_relationship,u) RETURNING submission_id INTO sid;
 INSERT INTO scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship,assistance_categories,assistance_notes) SELECT sid,CASE WHEN ordinal>old_ordinal THEN ordinal-1 ELSE ordinal END,full_name,birth_date,gender,relationship,assistance_categories,assistance_notes FROM scansafe_private.household_roster_members WHERE submission_id=s.submission_id AND member_id<>target.source_member_id;
 -- Preserve surviving consent only for unchanged, previously verified identity mappings.
 UPDATE scansafe_private.member_sms_contacts c SET source_member_id=mnew.member_id,verification_id=vid FROM scansafe_private.verified_household_members x JOIN scansafe_private.household_roster_members mold ON mold.member_id=x.source_member_id JOIN scansafe_private.household_roster_members mnew ON mnew.submission_id=sid AND mnew.ordinal=CASE WHEN mold.ordinal>old_ordinal THEN mold.ordinal-1 ELSE mold.ordinal END WHERE c.person_id=x.person_id AND c.owner_id=e.auth_user_id AND c.source_member_id=x.source_member_id AND c.verification_id=x.verification_id AND x.evacuee_id=e.evacuee_id AND x.source_submission_id=s.submission_id AND x.person_id<>r.person_id AND mold.submission_id=s.submission_id;
 DELETE FROM scansafe_private.member_sms_contacts WHERE person_id=r.person_id;
 UPDATE scansafe_private.verified_household_members x SET source_member_id=mnew.member_id,source_submission_id=sid,verification_id=vid,verified_at=now() FROM scansafe_private.household_roster_members mold JOIN scansafe_private.household_roster_members mnew ON mnew.submission_id=sid AND mnew.ordinal=CASE WHEN mold.ordinal>old_ordinal THEN mold.ordinal-1 ELSE mold.ordinal END WHERE x.evacuee_id=e.evacuee_id AND x.source_submission_id=s.submission_id AND x.source_member_id=mold.member_id AND mold.submission_id=s.submission_id AND x.person_id<>r.person_id;
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>e.group_size-1 THEN RAISE EXCEPTION 'Surviving identity mapping count changed'; END IF;
 -- Only the active identity index is removed. Original roster and archived UUID remain.
 DELETE FROM scansafe_private.verified_household_members WHERE person_id=r.person_id AND evacuee_id=e.evacuee_id AND group_id=e.group_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal mapping changed'; END IF;
 UPDATE public.evacuee_groups SET group_size=e.group_size-1 WHERE group_id=e.group_id AND group_size=e.group_size; IF NOT FOUND THEN RAISE EXCEPTION 'Group size changed'; END IF;
 UPDATE public.evacuees SET group_size=e.group_size-1,registration_revision=e.registration_revision+1 WHERE evacuee_id=e.evacuee_id AND group_size=e.group_size AND registration_revision=e.registration_revision; IF NOT FOUND THEN RAISE EXCEPTION 'Registration revision changed'; END IF;
 IF scansafe_private.read_verified_members(e.evacuee_id)->>'state' IS DISTINCT FROM 'verified' OR scansafe_private.group_suitability(e.group_id)->>'roster_state' IS DISTINCT FROM 'verified' OR scansafe_private.roster_reconciliation_blocker(e.group_id) IS NOT NULL THEN RAISE EXCEPTION 'Final roster or operational state mismatch'; END IF;
 IF (SELECT count(*) FROM public.barcodes WHERE evacuee_id=e.evacuee_id AND status='active')<>1 OR NOT EXISTS(SELECT 1 FROM public.barcodes WHERE barcode_id=barcode_before AND evacuee_id=e.evacuee_id AND status='active') THEN RAISE EXCEPTION 'Representative barcode changed'; END IF;
 UPDATE scansafe_private.household_remove_requests SET status='completed',completed_at=now(),reviewed_by=u,review_note=why,version=version+1 WHERE request_id=p_id;
 INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,r.owner_id,'Household removal completed','Your verified household roster was updated. The representative barcode is unchanged.','info','active','specific','system');
 RETURN scansafe_private.remove_member_packet();
END $$;

CREATE FUNCTION public.get_scansafe_remove_member_requests() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.remove_member_packet() $$;
CREATE FUNCTION public.request_scansafe_remove_member(p_person uuid,p_reason text) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.request_remove_member(p_person,p_reason) $$;
CREATE FUNCTION public.transition_scansafe_remove_member(p_id bigint,p_version integer,p_action text,p_note text) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.transition_remove_member(p_id,p_version,p_action,p_note) $$;
CREATE FUNCTION public.apply_scansafe_remove_member(p_id bigint,p_version integer,p_note text,p_checks jsonb) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.apply_remove_member(p_id,p_version,p_note,p_checks) $$;
REVOKE ALL ON FUNCTION scansafe_private.remove_member_blocker(bigint),scansafe_private.remove_member_packet(),scansafe_private.request_remove_member(uuid,text),scansafe_private.transition_remove_member(bigint,integer,text,text),scansafe_private.apply_remove_member(bigint,integer,text,jsonb),public.get_scansafe_remove_member_requests(),public.request_scansafe_remove_member(uuid,text),public.transition_scansafe_remove_member(bigint,integer,text,text),public.apply_scansafe_remove_member(bigint,integer,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.remove_member_packet(),scansafe_private.request_remove_member(uuid,text),scansafe_private.transition_remove_member(bigint,integer,text,text),scansafe_private.apply_remove_member(bigint,integer,text,jsonb),public.get_scansafe_remove_member_requests(),public.request_scansafe_remove_member(uuid,text),public.transition_scansafe_remove_member(bigint,integer,text,text),public.apply_scansafe_remove_member(bigint,integer,text,jsonb) TO authenticated;
-- Extend only the established audited roster revision and contact-carry gates.

CREATE OR REPLACE FUNCTION scansafe_private.block_verified_roster_revision() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF EXISTS(SELECT 1 FROM scansafe_private.verified_household_members WHERE evacuee_id=NEW.evacuee_id)
 AND NOT (public.current_user_role()='admin' AND (
 EXISTS(SELECT 1 FROM scansafe_private.roster_reconciliation_events x WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.new_revision=NEW.revision AND x.action='same_person_correction' AND x.actor_id=auth.uid() AND x.transaction_id=txid_current())
 OR EXISTS(SELECT 1 FROM scansafe_private.household_add_events x JOIN scansafe_private.household_add_requests r ON r.request_id=x.request_id WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.new_revision=NEW.revision AND x.actor_id=auth.uid() AND x.transaction_id=txid_current() AND r.status='submitted' AND r.evacuee_id=x.evacuee_id AND r.group_id=x.group_id AND r.roster_revision+1=NEW.revision)
 OR EXISTS(SELECT 1 FROM scansafe_private.household_remove_events x JOIN scansafe_private.household_remove_requests r ON r.request_id=x.request_id WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.new_revision=NEW.revision AND x.actor_id=auth.uid() AND x.transaction_id=txid_current() AND r.status='submitted' AND r.evacuee_id=x.evacuee_id AND r.group_id=x.group_id AND r.roster_revision+1=NEW.revision)
 )) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Verified household identities require an authorized reviewed transaction'; END IF;
 RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION scansafe_private.carry_reconciled_contact() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u scansafe_private.household_contact_updates%rowtype; v uuid;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM scansafe_private.roster_reconciliation_events x WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.action='same_person_correction' AND x.new_revision=NEW.revision AND x.actor_id=auth.uid() AND x.transaction_id=txid_current())
 AND NOT EXISTS(SELECT 1 FROM scansafe_private.household_add_events x WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.new_revision=NEW.revision AND x.actor_id=auth.uid() AND x.transaction_id=txid_current()) AND NOT EXISTS(SELECT 1 FROM scansafe_private.household_remove_events x WHERE x.evacuee_id=NEW.evacuee_id AND x.group_id=NEW.group_id AND x.new_revision=NEW.revision AND x.actor_id=auth.uid() AND x.transaction_id=txid_current()) THEN RETURN NEW; END IF;
 SELECT auth_user_id INTO v FROM public.evacuees WHERE evacuee_id=NEW.evacuee_id;
 SELECT * INTO u FROM scansafe_private.household_contact_updates WHERE evacuee_id=NEW.evacuee_id ORDER BY revision DESC LIMIT 1;
 IF FOUND AND u.owner_id=v AND u.group_id=NEW.group_id AND u.roster_revision=NEW.revision-1 AND u.primary_contact=NEW.primary_contact THEN
 INSERT INTO scansafe_private.household_contact_updates(evacuee_id,group_id,owner_id,revision,roster_revision,primary_contact) VALUES(NEW.evacuee_id,NEW.group_id,v,u.revision+1,NEW.revision,u.primary_contact);
 END IF;
 RETURN NEW;
END $$;

COMMIT;
