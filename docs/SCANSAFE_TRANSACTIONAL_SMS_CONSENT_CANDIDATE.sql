-- Candidate phase 1-4. Separate consent only; no dispatch changes or historical opt-in migration.
BEGIN;
CREATE TABLE scansafe_private.transactional_sms_preferences(
 owner_id uuid PRIMARY KEY REFERENCES public.profiles(id),
 number text NOT NULL CHECK(number ~ '^09[0-9]{9}$'),
 enabled boolean NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE scansafe_private.transactional_sms_consent_requests(
 request_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 evacuee_id bigint NOT NULL REFERENCES public.evacuees(evacuee_id),
 owner_id uuid NOT NULL REFERENCES public.profiles(id),
 requester_id uuid NOT NULL REFERENCES public.profiles(id),
 number text NOT NULL CHECK(number ~ '^09[0-9]{9}$'),
 notification_id bigint UNIQUE REFERENCES public.notifications(notification_id),
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','accepted','declined','expired','cancelled')),
 created_at timestamptz NOT NULL DEFAULT now(),
 expires_at timestamptz NOT NULL DEFAULT (now()+interval '7 days'),
 responded_at timestamptz,
 CHECK(status NOT IN ('accepted','declined') OR responded_at IS NOT NULL)
);
CREATE UNIQUE INDEX transactional_sms_one_pending ON scansafe_private.transactional_sms_consent_requests(owner_id) WHERE status='pending';
CREATE TABLE scansafe_private.transactional_sms_consent_audit(
 event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 owner_id uuid NOT NULL REFERENCES public.profiles(id),
 actor_id uuid NOT NULL REFERENCES public.profiles(id),
 request_id bigint REFERENCES scansafe_private.transactional_sms_consent_requests(request_id),
 action text NOT NULL CHECK(action IN ('requested','accepted','declined','revoked','self_enabled')),
 created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE scansafe_private.transactional_sms_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.transactional_sms_consent_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.transactional_sms_consent_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.transactional_sms_preferences,scansafe_private.transactional_sms_consent_requests,scansafe_private.transactional_sms_consent_audit FROM PUBLIC,anon,authenticated;

CREATE FUNCTION scansafe_private.transactional_sms_state(p_evacuee_id bigint DEFAULT NULL,p_notice_id bigint DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); k text:=public.current_user_role(); e public.evacuees%rowtype; n text; r scansafe_private.transactional_sms_consent_requests%rowtype; enabled boolean; effective text;
BEGIN
 IF u IS NULL OR k IS NULL OR k NOT IN ('admin','evacuee') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Authorized account required'; END IF;
 IF k='admin' THEN
  IF p_evacuee_id IS NULL OR p_notice_id IS NOT NULL THEN RAISE EXCEPTION 'Select a registration'; END IF;
  SELECT * INTO e FROM public.evacuees WHERE evacuee_id=p_evacuee_id;
 ELSE
  IF p_evacuee_id IS NOT NULL THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Owner only'; END IF;
  SELECT * INTO e FROM public.evacuees WHERE auth_user_id=u;
 END IF;
 IF NOT FOUND OR e.auth_user_id IS NULL THEN RAISE EXCEPTION 'Registration unavailable'; END IF;
 n:=scansafe_private.sms_number(e.auth_user_id);
 SELECT coalesce(p.enabled AND p.number=n,false) INTO enabled FROM scansafe_private.transactional_sms_preferences p WHERE p.owner_id=e.auth_user_id;
 IF p_notice_id IS NOT NULL THEN
  SELECT * INTO r FROM scansafe_private.transactional_sms_consent_requests WHERE owner_id=u AND evacuee_id=e.evacuee_id AND notification_id=p_notice_id;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Consent request unavailable'; END IF;
 ELSE
  SELECT * INTO r FROM scansafe_private.transactional_sms_consent_requests WHERE owner_id=e.auth_user_id AND evacuee_id=e.evacuee_id ORDER BY request_id DESC LIMIT 1;
 END IF;
 effective:=CASE WHEN r.status='pending' AND (r.expires_at<=now() OR r.number IS DISTINCT FROM n) THEN 'expired' ELSE r.status END;
 RETURN jsonb_build_object('viewer_id',u,'evacuee_id',e.evacuee_id,'eligible',n IS NOT NULL,'enabled',coalesce(enabled,false),'masked_number',CASE WHEN k='evacuee' AND n IS NOT NULL THEN '*******'||right(n,4) END,'request_id',r.request_id,'notification_id',r.notification_id,'request_status',effective,'expires_at',r.expires_at,'can_request',k='admin' AND n IS NOT NULL AND NOT coalesce(enabled,false) AND effective IS DISTINCT FROM 'pending' AND NOT coalesce(r.status='declined' AND r.responded_at>now()-interval '24 hours',false));
END $$;

CREATE FUNCTION scansafe_private.request_transactional_sms(p_evacuee_id bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); e public.evacuees%rowtype; n text; rid bigint; nid bigint; s jsonb;
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 SELECT * INTO e FROM public.evacuees WHERE evacuee_id=p_evacuee_id FOR UPDATE;
 IF NOT FOUND OR e.auth_user_id IS NULL THEN RAISE EXCEPTION 'Registration unavailable'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('transactional-sms:'||e.auth_user_id::text,0));
 s:=scansafe_private.transactional_sms_state(p_evacuee_id,NULL);
 IF s->>'can_request' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Consent is enabled, pending, temporarily declined or number is unavailable'; END IF;
 n:=scansafe_private.sms_number(e.auth_user_id);
 UPDATE scansafe_private.transactional_sms_consent_requests SET status='expired' WHERE owner_id=e.auth_user_id AND status='pending' AND (expires_at<=now() OR number IS DISTINCT FROM n);
 INSERT INTO scansafe_private.transactional_sms_consent_requests(evacuee_id,owner_id,requester_id,number) VALUES(e.evacuee_id,e.auth_user_id,u,n) RETURNING request_id INTO rid;
 INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,e.auth_user_id,'Transactional SMS Consent Request','An administrator is requesting your permission for personal registration, household, accommodation and account updates by SMS. Open this notification to accept or decline. Broadcast preferences are separate.','info','active','specific','system') RETURNING notification_id INTO nid;
 UPDATE scansafe_private.transactional_sms_consent_requests SET notification_id=nid WHERE request_id=rid;
 INSERT INTO scansafe_private.transactional_sms_consent_audit(owner_id,actor_id,request_id,action) VALUES(e.auth_user_id,u,rid,'requested');
 PERFORM scansafe_private.emit_sync_signal('admin',NULL,'preferences');
 PERFORM scansafe_private.emit_sync_signal('owner',e.auth_user_id,'preferences');
 RETURN scansafe_private.transactional_sms_state(p_evacuee_id,NULL);
END $$;

CREATE FUNCTION scansafe_private.respond_transactional_sms(p_notice_id bigint,p_accept boolean,p_confirmed boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); r scansafe_private.transactional_sms_consent_requests%rowtype; e public.evacuees%rowtype; n text; answer text;
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee required'; END IF;
 IF p_accept IS NULL OR (p_accept AND p_confirmed IS DISTINCT FROM true) THEN RAISE EXCEPTION 'Confirm permission to use your registered number'; END IF;
 SELECT * INTO e FROM public.evacuees WHERE auth_user_id=u FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registration unavailable'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('transactional-sms:'||u::text,0));
 SELECT * INTO r FROM scansafe_private.transactional_sms_consent_requests WHERE notification_id=p_notice_id AND owner_id=u AND evacuee_id=e.evacuee_id FOR UPDATE;
 n:=scansafe_private.sms_number(u);
 IF NOT FOUND OR r.status IS DISTINCT FROM 'pending' OR r.expires_at<=now() OR n IS NULL OR r.number IS DISTINCT FROM n THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Request expired or already answered; refresh'; END IF;
 answer:=CASE WHEN p_accept THEN 'accepted' ELSE 'declined' END;
 IF p_accept THEN
  INSERT INTO scansafe_private.transactional_sms_preferences(owner_id,number,enabled) VALUES(u,n,true) ON CONFLICT(owner_id) DO UPDATE SET number=excluded.number,enabled=true,updated_at=now();
 END IF;
 UPDATE scansafe_private.transactional_sms_consent_requests SET status=answer,responded_at=now() WHERE request_id=r.request_id;
 INSERT INTO scansafe_private.transactional_sms_consent_audit(owner_id,actor_id,request_id,action) VALUES(u,u,r.request_id,answer);
 INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) VALUES(u,r.requester_id,CASE WHEN p_accept THEN 'Transactional SMS Consent Accepted' ELSE 'Transactional SMS Consent Declined' END,'The evacuee responded to your personal SMS consent request. Review the registration for current preference status.','info','active','specific','system');
 PERFORM scansafe_private.emit_sync_signal('admin',NULL,'preferences');
 PERFORM scansafe_private.emit_sync_signal('owner',u,'preferences');
 RETURN scansafe_private.transactional_sms_state(NULL,p_notice_id);
END $$;

CREATE FUNCTION scansafe_private.set_transactional_sms(p_enabled boolean,p_confirmed boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); e public.evacuees%rowtype; n text; changed integer;
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee required'; END IF;
 SELECT * INTO e FROM public.evacuees WHERE auth_user_id=u FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registration unavailable'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('transactional-sms:'||u::text,0));
 n:=scansafe_private.sms_number(u);
 IF p_enabled IS NULL OR (p_enabled AND (n IS NULL OR p_confirmed IS DISTINCT FROM true)) THEN RAISE EXCEPTION 'Confirm current registered number'; END IF;
 IF p_enabled AND EXISTS(SELECT 1 FROM scansafe_private.transactional_sms_consent_requests WHERE owner_id=u AND status='pending' AND expires_at>now() AND number=n) THEN RAISE EXCEPTION 'Respond to the pending consent notification first'; END IF;
 IF p_enabled THEN
 INSERT INTO scansafe_private.transactional_sms_preferences(owner_id,number,enabled) VALUES(u,n,true) ON CONFLICT(owner_id) DO UPDATE SET number=excluded.number,enabled=true,updated_at=now() WHERE NOT transactional_sms_preferences.enabled OR transactional_sms_preferences.number IS DISTINCT FROM excluded.number;
 ELSE
 UPDATE scansafe_private.transactional_sms_preferences SET enabled=false,updated_at=now() WHERE owner_id=u AND enabled;
 END IF;
 GET DIAGNOSTICS changed=ROW_COUNT;
 IF changed>0 THEN INSERT INTO scansafe_private.transactional_sms_consent_audit(owner_id,actor_id,action) VALUES(u,u,CASE WHEN p_enabled THEN 'self_enabled' ELSE 'revoked' END); END IF;
 UPDATE scansafe_private.transactional_sms_consent_requests SET status='cancelled' WHERE owner_id=u AND status='pending' AND (NOT p_enabled OR expires_at<=now() OR number IS DISTINCT FROM n);
 PERFORM scansafe_private.emit_sync_signal('admin',NULL,'preferences');
 PERFORM scansafe_private.emit_sync_signal('owner',u,'preferences');
 RETURN scansafe_private.transactional_sms_state(NULL,NULL);
END $$;

CREATE FUNCTION public.get_scansafe_transactional_sms(p_evacuee_id bigint,p_notice_id bigint) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.transactional_sms_state(p_evacuee_id,p_notice_id) $$;
CREATE FUNCTION public.request_scansafe_transactional_sms(p_evacuee_id bigint) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.request_transactional_sms(p_evacuee_id) $$;
CREATE FUNCTION public.respond_scansafe_transactional_sms(p_notice_id bigint,p_accept boolean,p_confirmed boolean) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.respond_transactional_sms(p_notice_id,p_accept,p_confirmed) $$;
CREATE FUNCTION public.set_scansafe_transactional_sms(p_enabled boolean,p_confirmed boolean) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.set_transactional_sms(p_enabled,p_confirmed) $$;
REVOKE ALL ON FUNCTION scansafe_private.transactional_sms_state(bigint,bigint),scansafe_private.request_transactional_sms(bigint),scansafe_private.respond_transactional_sms(bigint,boolean,boolean),scansafe_private.set_transactional_sms(boolean,boolean),public.get_scansafe_transactional_sms(bigint,bigint),public.request_scansafe_transactional_sms(bigint),public.respond_scansafe_transactional_sms(bigint,boolean,boolean),public.set_scansafe_transactional_sms(boolean,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.transactional_sms_state(bigint,bigint),scansafe_private.request_transactional_sms(bigint),scansafe_private.respond_transactional_sms(bigint,boolean,boolean),scansafe_private.set_transactional_sms(boolean,boolean),public.get_scansafe_transactional_sms(bigint,bigint),public.request_scansafe_transactional_sms(bigint),public.respond_scansafe_transactional_sms(bigint,boolean,boolean),public.set_scansafe_transactional_sms(boolean,boolean) TO authenticated;
COMMIT;
