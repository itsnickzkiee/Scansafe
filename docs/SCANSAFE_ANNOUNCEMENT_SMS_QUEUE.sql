-- Applied production migration. Do not rerun.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='25s';
CREATE TABLE scansafe_private.announcement_sms_control (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 enabled boolean NOT NULL DEFAULT false,
 enabled_at timestamptz,
 daily_limit integer NOT NULL DEFAULT 10 CHECK(daily_limit BETWEEN 1 AND 200),
 CHECK(NOT enabled OR enabled_at IS NOT NULL)
);
INSERT INTO scansafe_private.announcement_sms_control(singleton) VALUES(true);
CREATE TABLE scansafe_private.announcement_sms_reviews (
 token uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 owner_id uuid NOT NULL,
 scope text NOT NULL CHECK(scope IN ('registered','approved')),
 fingerprint text NOT NULL,
 expected integer NOT NULL CHECK(expected>=0),
 expires_at timestamptz NOT NULL DEFAULT now()+interval '10 minutes',
 notification_id bigint UNIQUE REFERENCES public.notifications(notification_id),
 payload jsonb
);
CREATE TABLE scansafe_private.announcement_sms_jobs (
 job_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 notification_id bigint NOT NULL REFERENCES public.notifications(notification_id),
 number text NOT NULL CHECK(number ~ '^09[0-9]{9}$'),
 scope text NOT NULL CHECK(scope IN ('registered','approved')),
 message text NOT NULL CHECK(length(message)<=160),
 consent_snapshot jsonb NOT NULL,
 status text NOT NULL CHECK(status IN ('paused','queued','processing','provider_queued','uncertain','cancelled','expired')),
 created_at timestamptz NOT NULL DEFAULT now(),
 expires_at timestamptz NOT NULL,
 claimed_at timestamptz,
 claim_token uuid UNIQUE,
 provider_id text,
 updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(notification_id,number)
);
CREATE INDEX announcement_sms_queue_idx ON scansafe_private.announcement_sms_jobs(status,job_id);
ALTER TABLE scansafe_private.announcement_sms_control ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.announcement_sms_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.announcement_sms_jobs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.announcement_sms_control,scansafe_private.announcement_sms_reviews,scansafe_private.announcement_sms_jobs FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
CREATE FUNCTION scansafe_private.announcement_sms_snapshot(p_scope text)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.number),'[]'::jsonb)
 FROM (SELECT c.number,jsonb_agg(jsonb_build_object('owner',c.owner_id,'person',c.person_id,'consent_at',c.consent_at) ORDER BY c.owner_id,c.person_id NULLS FIRST,c.consent_at) AS consents
 FROM scansafe_private.household_sms_candidates(p_scope) c GROUP BY c.number) x
$f$;
CREATE FUNCTION scansafe_private.review_announcement_sms(p_scope text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); snap jsonb; tok uuid; n integer; active boolean;
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 IF p_scope IS NULL OR p_scope NOT IN ('registered','approved') THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid scope'; END IF;
 snap:=scansafe_private.announcement_sms_snapshot(p_scope); n:=jsonb_array_length(snap);
 DELETE FROM scansafe_private.announcement_sms_reviews WHERE owner_id=uid AND notification_id IS NULL AND expires_at<now();
 IF (SELECT count(*) FROM scansafe_private.announcement_sms_reviews WHERE owner_id=uid AND notification_id IS NULL)>=20 THEN RAISE EXCEPTION USING ERRCODE='54000',MESSAGE='Too many pending reviews'; END IF;
 INSERT INTO scansafe_private.announcement_sms_reviews(owner_id,scope,fingerprint,expected) VALUES(uid,p_scope,md5(snap::text),n) RETURNING token INTO tok;
 SELECT enabled INTO active FROM scansafe_private.announcement_sms_control WHERE singleton;
 RETURN jsonb_build_object('owner_id',uid,'scope',p_scope,'eligible_numbers',n,'limit',200,'review_token',tok,'dispatch_enabled',active);
END;
$f$;
CREATE FUNCTION scansafe_private.publish_announcement_sms(p_token uuid,p_title text,p_body text,p_level text,p_category text,p_sms text,p_expected integer)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); r scansafe_private.announcement_sms_reviews%rowtype; snap jsonb; nid bigint; active boolean; payload jsonb; n integer; initial_status text;
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 IF p_sms IS NULL OR btrim(p_sms) !~ '^[A-Za-z0-9 .,!?;:()/''-]{1,150}$' OR p_expected IS NULL OR p_expected NOT BETWEEN 0 AND 200 THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid SMS or reviewed count'; END IF;
 payload:=jsonb_build_object('title',btrim(p_title),'body',btrim(p_body),'level',p_level,'category',p_category,'sms',btrim(p_sms),'count',p_expected);
 SELECT * INTO r FROM scansafe_private.announcement_sms_reviews WHERE token=p_token AND owner_id=uid FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Review unavailable'; END IF;
 IF r.notification_id IS NOT NULL THEN
  IF r.payload IS DISTINCT FROM payload THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Review already used'; END IF;
  RETURN jsonb_build_object('owner_id',uid,'request_token',p_token,'notification_id',r.notification_id,'queued_count',r.expected,'dispatch_enabled',false,'replayed',true);
 END IF;
 IF r.expires_at<now() OR r.expected<>p_expected OR (p_level='urgent' AND r.scope<>'registered') THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Review changed or expired'; END IF;
 snap:=scansafe_private.announcement_sms_snapshot(r.scope); n:=jsonb_array_length(snap);
 IF n<>r.expected OR md5(snap::text)<>r.fingerprint THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Recipient set changed'; END IF;
 SELECT enabled INTO active FROM scansafe_private.announcement_sms_control WHERE singleton FOR UPDATE;
 initial_status:=CASE WHEN active THEN 'queued' ELSE 'paused' END;
 nid:=public.send_scansafe_announcement(p_title,p_body,'evacuees',p_level,p_category);
 INSERT INTO scansafe_private.announcement_sms_jobs(notification_id,number,scope,message,consent_snapshot,status,expires_at)
 SELECT nid,x->>'number',r.scope,'ScanSafe: '||btrim(p_sms),x->'consents',initial_status,now()+CASE WHEN p_level='urgent' THEN interval '2 hours' ELSE interval '24 hours' END FROM jsonb_array_elements(snap) x;
 UPDATE scansafe_private.announcement_sms_reviews SET notification_id=nid,payload=publish_announcement_sms.payload WHERE token=p_token;
 RETURN jsonb_build_object('owner_id',uid,'request_token',p_token,'notification_id',nid,'queued_count',n,'dispatch_enabled',active,'replayed',false);
END;
$f$;
CREATE FUNCTION scansafe_private.announcement_sms_monitor()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid();
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 RETURN jsonb_build_object('owner_id',uid,'dispatch_enabled',(SELECT enabled FROM scansafe_private.announcement_sms_control WHERE singleton),'counts',(SELECT coalesce(jsonb_object_agg(s,n),'{}'::jsonb) FROM (SELECT status s,count(*) n FROM scansafe_private.announcement_sms_jobs GROUP BY status) c),'jobs',(SELECT coalesce(jsonb_agg(to_jsonb(j) ORDER BY j.job_id DESC),'[]'::jsonb) FROM (SELECT job_id,notification_id,status,created_at,expires_at,updated_at,provider_id FROM scansafe_private.announcement_sms_jobs ORDER BY job_id DESC LIMIT 100) j));
END;
$f$;
CREATE FUNCTION public.review_scansafe_announcement_sms(p_scope text) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.review_announcement_sms(p_scope); $f$;
CREATE FUNCTION public.publish_scansafe_announcement_sms(p_token uuid,p_title text,p_body text,p_level text,p_category text,p_sms text,p_expected integer) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.publish_announcement_sms(p_token,p_title,p_body,p_level,p_category,p_sms,p_expected); $f$;
CREATE FUNCTION public.get_scansafe_announcement_sms_monitor() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.announcement_sms_monitor(); $f$;
REVOKE ALL ON FUNCTION scansafe_private.announcement_sms_snapshot(text) FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
REVOKE ALL ON FUNCTION scansafe_private.review_announcement_sms(text),scansafe_private.publish_announcement_sms(uuid,text,text,text,text,text,integer),scansafe_private.announcement_sms_monitor(),public.review_scansafe_announcement_sms(text),public.publish_scansafe_announcement_sms(uuid,text,text,text,text,text,integer),public.get_scansafe_announcement_sms_monitor() FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.review_announcement_sms(text),scansafe_private.publish_announcement_sms(uuid,text,text,text,text,text,integer),scansafe_private.announcement_sms_monitor(),public.review_scansafe_announcement_sms(text),public.publish_scansafe_announcement_sms(uuid,text,text,text,text,text,integer),public.get_scansafe_announcement_sms_monitor() TO authenticated;
DO $v$ BEGIN
 IF has_table_privilege('authenticated','scansafe_private.announcement_sms_jobs','SELECT') OR has_function_privilege('anon','public.publish_scansafe_announcement_sms(uuid,text,text,text,text,text,integer)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected access'; END IF;
 BEGIN PERFORM scansafe_private.review_announcement_sms('registered'); RAISE EXCEPTION 'Unauthenticated access not blocked'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF (SELECT enabled FROM scansafe_private.announcement_sms_control WHERE singleton) THEN RAISE EXCEPTION 'Unexpected active worker'; END IF;
END $v$;
COMMIT;