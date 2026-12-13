-- Candidate: membership addition request, authorization and draft intake.
-- No roster, occupancy, barcode or attendance writes. Final application is a separate guarded transaction.
BEGIN;
CREATE TABLE scansafe_private.household_add_requests (
 request_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 evacuee_id bigint NOT NULL REFERENCES public.evacuees(evacuee_id),
 group_id bigint NOT NULL REFERENCES public.evacuee_groups(group_id),
 owner_id uuid NOT NULL REFERENCES public.profiles(id),
 roster_revision integer NOT NULL CHECK(roster_revision>0),
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 500),
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','authorized','submitted','rejected','cancelled','expired')),
 version integer NOT NULL DEFAULT 1 CHECK(version>0),
 created_at timestamptz NOT NULL DEFAULT now(),
 reviewed_by uuid REFERENCES public.profiles(id),
 review_note text,
 expires_at timestamptz,
 draft jsonb,
 submitted_at timestamptz,
 CHECK(draft IS NULL OR jsonb_typeof(draft)='object'),
 CHECK(status<>'authorized' OR (reviewed_by IS NOT NULL AND expires_at IS NOT NULL)),
 CHECK(status<>'submitted' OR (draft IS NOT NULL AND submitted_at IS NOT NULL))
);
ALTER TABLE scansafe_private.household_add_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.household_add_requests FROM PUBLIC,anon,authenticated;
CREATE UNIQUE INDEX household_add_one_open ON scansafe_private.household_add_requests(evacuee_id) WHERE status IN ('pending','authorized','submitted');

CREATE FUNCTION scansafe_private.add_member_packet() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); role_name text:=public.current_user_role(); items jsonb; eligible boolean:=false;
BEGIN
 IF u IS NULL OR role_name IS NULL OR role_name NOT IN ('evacuee','admin') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Authorized account required'; END IF;
 IF role_name='evacuee' THEN
 SELECT count(*)=1 INTO eligible FROM public.evacuees e WHERE e.auth_user_id=u AND e.approval_status='approved' AND e.group_size BETWEEN 1 AND 49 AND scansafe_private.read_verified_members(CASE WHEN public.current_user_role()='evacuee' THEN NULL::bigint ELSE e.evacuee_id END)->>'state'='verified';
 END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC,q.request_id DESC),'[]'::jsonb) INTO items FROM (
 SELECT r.request_id,r.evacuee_id,r.roster_revision,r.reason,CASE WHEN r.status='authorized' AND r.expires_at<=now() THEN 'expired' ELSE r.status END AS status,r.version,r.created_at,r.review_note,r.expires_at,r.draft,r.submitted_at,CASE WHEN role_name='admin' THEN e.registration_code ELSE NULL END AS registration_code
 FROM scansafe_private.household_add_requests r JOIN public.evacuees e ON e.evacuee_id=r.evacuee_id AND e.group_id=r.group_id AND e.auth_user_id=r.owner_id
 WHERE (role_name='admin' OR r.owner_id=u) ORDER BY (r.status IN ('pending','authorized','submitted')) DESC,r.created_at DESC,r.request_id DESC LIMIT 100
 ) q;
 RETURN jsonb_build_object('viewer_id',u,'role',role_name,'eligible',eligible,'items',items);
END $$;

CREATE FUNCTION scansafe_private.add_member_request(p_reason text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); e public.evacuees%rowtype; rev integer; rid bigint; why text:=btrim(coalesce(p_reason,''));
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee required';END IF;
 IF length(why) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'Provide a reason';END IF;
 PERFORM pg_advisory_xact_lock(1363433499::bigint);
 IF (SELECT count(*) FROM public.evacuees WHERE auth_user_id=u)<>1 THEN RAISE EXCEPTION 'Registration link requires review';END IF;
 SELECT * INTO e FROM public.evacuees WHERE auth_user_id=u FOR UPDATE;
 IF e.approval_status IS DISTINCT FROM 'approved' OR e.group_size NOT BETWEEN 1 AND 49 OR scansafe_private.read_verified_members(CASE WHEN public.current_user_role()='evacuee' THEN NULL::bigint ELSE e.evacuee_id END)->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'An eligible verified household is required';END IF;
 SELECT max(revision) INTO rev FROM scansafe_private.household_roster_submissions WHERE evacuee_id=e.evacuee_id;
 UPDATE scansafe_private.household_add_requests SET status='expired',version=version+1 WHERE evacuee_id=e.evacuee_id AND status='authorized' AND expires_at<=now();
 INSERT INTO scansafe_private.household_add_requests(evacuee_id,group_id,owner_id,roster_revision,reason) VALUES(e.evacuee_id,e.group_id,u,rev,why) RETURNING request_id INTO rid;
 INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,NULL,'Household membership request','A household requested permission to add a member. Review Membership Requests in Registration Requests.','info','active','staff','system');
 RETURN scansafe_private.add_member_packet();
END $$;

CREATE FUNCTION scansafe_private.add_member_transition(p_id bigint,p_version integer,p_action text,p_note text,p_draft jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); role_name text:=public.current_user_role(); r scansafe_private.household_add_requests%rowtype; e public.evacuees%rowtype; why text:=btrim(coalesce(p_note,'')); nm text; dob date; title text; msg text;
BEGIN
 IF u IS NULL OR role_name IS NULL OR role_name NOT IN ('admin','evacuee') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Authorized account required';END IF;
 PERFORM pg_advisory_xact_lock(1363433499::bigint);
 SELECT * INTO r FROM scansafe_private.household_add_requests WHERE request_id=p_id AND (role_name='admin' OR owner_id=u) FOR UPDATE;
 IF NOT FOUND OR r.version IS DISTINCT FROM p_version THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Request changed or unavailable';END IF;
 SELECT * INTO e FROM public.evacuees WHERE evacuee_id=r.evacuee_id AND group_id=r.group_id AND auth_user_id=r.owner_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registration link changed';END IF;
 IF p_action='authorize' AND role_name='admin' AND r.status='pending' THEN
 IF length(why) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'Enter review note';END IF;
 IF e.approval_status IS DISTINCT FROM 'approved' OR e.group_size NOT BETWEEN 1 AND 49 OR scansafe_private.read_verified_members(CASE WHEN public.current_user_role()='evacuee' THEN NULL::bigint ELSE e.evacuee_id END)->>'state' IS DISTINCT FROM 'verified' OR r.roster_revision IS DISTINCT FROM (SELECT max(revision) FROM scansafe_private.household_roster_submissions WHERE evacuee_id=e.evacuee_id) THEN RAISE EXCEPTION 'Household changed; submit a new request';END IF;
 UPDATE scansafe_private.household_add_requests SET status='authorized',reviewed_by=u,review_note=why,expires_at=now()+interval '7 days',version=version+1 WHERE request_id=p_id;
 title:='Household membership authorized';msg:='You may submit one proposed member within seven days. Your verified roster has not changed.';
 ELSIF p_action='reject' AND role_name='admin' AND r.status IN ('pending','authorized','submitted') THEN
 IF length(why) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'Enter rejection reason';END IF;
 UPDATE scansafe_private.household_add_requests SET status='rejected',reviewed_by=u,review_note=why,draft=NULL,version=version+1 WHERE request_id=p_id;
 title:='Household membership rejected';msg:='Your request was rejected. View Family members for the review note.';
 ELSIF p_action='submit' AND role_name='evacuee' AND r.status='authorized' AND r.expires_at>now() THEN
 IF e.approval_status IS DISTINCT FROM 'approved' OR e.group_size NOT BETWEEN 1 AND 49 OR scansafe_private.read_verified_members(CASE WHEN public.current_user_role()='evacuee' THEN NULL::bigint ELSE e.evacuee_id END)->>'state' IS DISTINCT FROM 'verified' OR r.roster_revision IS DISTINCT FROM (SELECT max(revision) FROM scansafe_private.household_roster_submissions WHERE evacuee_id=e.evacuee_id) THEN RAISE EXCEPTION 'Household changed; submit a new request';END IF;
 IF p_draft IS NULL OR jsonb_typeof(p_draft)<>'object' OR (p_draft-ARRAY['full_name','birth_date','gender','relationship','assistance_categories'])<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid draft';END IF;
 IF jsonb_typeof(coalesce(p_draft->'assistance_categories','[]'::jsonb))<>'array' OR NOT coalesce(p_draft->'assistance_categories','[]'::jsonb) <@ '["mobility","medical","maternal","infant","senior","sensory","medication","other"]'::jsonb THEN RAISE EXCEPTION 'Invalid assistance categories';END IF;
 nm:=btrim(coalesce(p_draft->>'full_name','')); dob:=(p_draft->>'birth_date')::date;
 IF length(nm) NOT BETWEEN 1 AND 150 OR nm !~ '^[[:alpha:]][[:alpha:] .''-]*$' OR dob IS NULL OR dob>(now() AT TIME ZONE 'Asia/Manila')::date OR dob<(now() AT TIME ZONE 'Asia/Manila')::date-interval '121 years' OR coalesce(p_draft->>'gender','') NOT IN ('Male','Female','Other','Prefer not to say','Not recorded') OR coalesce(p_draft->>'relationship','') NOT IN ('Spouse','Child','Parent','Sibling','Grandparent','Grandchild','Guardian','Other') THEN RAISE EXCEPTION 'Invalid member details';END IF;
 IF EXISTS(SELECT 1 FROM scansafe_private.household_roster_members m JOIN scansafe_private.household_roster_submissions s ON s.submission_id=m.submission_id WHERE s.evacuee_id=e.evacuee_id AND s.revision=r.roster_revision AND lower(btrim(m.full_name))=lower(nm) AND m.birth_date=dob) THEN RAISE EXCEPTION 'Potential duplicate household member';END IF;
 UPDATE scansafe_private.household_add_requests SET status='submitted',draft=jsonb_build_object('full_name',nm,'birth_date',dob,'gender',p_draft->>'gender','relationship',p_draft->>'relationship','assistance_categories',coalesce(p_draft->'assistance_categories','[]'::jsonb)),submitted_at=now(),version=version+1 WHERE request_id=p_id;
 INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,NULL,'Household membership submitted','A proposed household member is awaiting verification. No roster or reservation has changed.','info','active','staff','system');
 ELSIF p_action='cancel' AND role_name='evacuee' AND r.status IN ('pending','authorized','submitted') THEN
 UPDATE scansafe_private.household_add_requests SET status='cancelled',draft=NULL,version=version+1 WHERE request_id=p_id;
 ELSE RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Action not allowed for this state or role';END IF;
 IF title IS NOT NULL THEN INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,r.owner_id,title,msg,'info','active','specific','system');END IF;
 RETURN scansafe_private.add_member_packet();
END $$;

CREATE FUNCTION public.get_scansafe_add_member_requests() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.add_member_packet() $$;
CREATE FUNCTION public.request_scansafe_add_member(p_reason text) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.add_member_request(p_reason) $$;
CREATE FUNCTION public.transition_scansafe_add_member(p_id bigint,p_version integer,p_action text,p_note text,p_draft jsonb) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.add_member_transition(p_id,p_version,p_action,p_note,p_draft) $$;
REVOKE ALL ON FUNCTION scansafe_private.add_member_packet(),scansafe_private.add_member_request(text),scansafe_private.add_member_transition(bigint,integer,text,text,jsonb),public.get_scansafe_add_member_requests(),public.request_scansafe_add_member(text),public.transition_scansafe_add_member(bigint,integer,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.add_member_packet(),scansafe_private.add_member_request(text),scansafe_private.add_member_transition(bigint,integer,text,text,jsonb),public.get_scansafe_add_member_requests(),public.request_scansafe_add_member(text),public.transition_scansafe_add_member(bigint,integer,text,text,jsonb) TO authenticated;
COMMIT;
