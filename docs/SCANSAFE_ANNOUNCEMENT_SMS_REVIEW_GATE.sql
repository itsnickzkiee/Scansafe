-- Applied production migration. Do not rerun.
BEGIN;
SET LOCAL lock_timeout='3s';
ALTER TABLE scansafe_private.announcement_sms_reviews ADD COLUMN dispatch_enabled boolean NOT NULL DEFAULT false, ADD COLUMN dispatch_epoch timestamptz;
CREATE OR REPLACE FUNCTION scansafe_private.review_announcement_sms(p_scope text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); snap jsonb; tok uuid; n integer; active boolean; epoch timestamptz;
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 IF p_scope IS NULL OR p_scope NOT IN ('registered','approved') THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid scope'; END IF;
 snap:=scansafe_private.announcement_sms_snapshot(p_scope); n:=jsonb_array_length(snap);
 DELETE FROM scansafe_private.announcement_sms_reviews WHERE owner_id=uid AND notification_id IS NULL AND expires_at<now();
 IF (SELECT count(*) FROM scansafe_private.announcement_sms_reviews WHERE owner_id=uid AND notification_id IS NULL)>=20 THEN RAISE EXCEPTION USING ERRCODE='54000',MESSAGE='Too many pending reviews'; END IF;
 SELECT enabled,enabled_at INTO active,epoch FROM scansafe_private.announcement_sms_control WHERE singleton;
 INSERT INTO scansafe_private.announcement_sms_reviews(owner_id,scope,fingerprint,expected,dispatch_enabled,dispatch_epoch) VALUES(uid,p_scope,md5(snap::text),n,active,epoch) RETURNING token INTO tok;
 RETURN jsonb_build_object('owner_id',uid,'scope',p_scope,'eligible_numbers',n,'limit',200,'review_token',tok,'dispatch_enabled',active);
END;
$function$
;
CREATE OR REPLACE FUNCTION scansafe_private.publish_announcement_sms(p_token uuid, p_title text, p_body text, p_level text, p_category text, p_sms text, p_expected integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); r scansafe_private.announcement_sms_reviews%rowtype; snap jsonb; nid bigint; active boolean; epoch timestamptz; payload jsonb; n integer; initial_status text;
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 IF p_sms IS NULL OR btrim(p_sms) !~ '^[A-Za-z0-9 .,!?;:()/''-]{1,150}$' OR p_expected IS NULL OR p_expected NOT BETWEEN 0 AND 200 THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid SMS or reviewed count'; END IF;
 payload:=jsonb_build_object('title',btrim(p_title),'body',btrim(p_body),'level',p_level,'category',p_category,'sms',btrim(p_sms),'count',p_expected);
 SELECT * INTO r FROM scansafe_private.announcement_sms_reviews WHERE token=p_token AND owner_id=uid FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Review unavailable'; END IF;
 IF r.notification_id IS NOT NULL THEN
  IF r.payload IS DISTINCT FROM payload THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Review already used'; END IF;
  RETURN jsonb_build_object('owner_id',uid,'request_token',p_token,'notification_id',r.notification_id,'queued_count',r.expected,'dispatch_enabled',r.dispatch_enabled,'replayed',true);
 END IF;
 IF r.expires_at<now() OR r.expected<>p_expected OR (p_level='urgent' AND r.scope<>'registered') THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Review changed or expired'; END IF;
 snap:=scansafe_private.announcement_sms_snapshot(r.scope); n:=jsonb_array_length(snap);
 IF n<>r.expected OR md5(snap::text)<>r.fingerprint THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Recipient set changed'; END IF;
 SELECT enabled,enabled_at INTO active,epoch FROM scansafe_private.announcement_sms_control WHERE singleton FOR UPDATE;
 IF active IS DISTINCT FROM r.dispatch_enabled OR epoch IS DISTINCT FROM r.dispatch_epoch THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Dispatch gate changed; review again'; END IF;
 initial_status:=CASE WHEN active THEN 'queued' ELSE 'paused' END;
 nid:=public.send_scansafe_announcement(p_title,p_body,'evacuees',p_level,p_category);
 INSERT INTO scansafe_private.announcement_sms_jobs(notification_id,number,scope,message,consent_snapshot,status,expires_at)
 SELECT nid,x->>'number',r.scope,'ScanSafe: '||btrim(p_sms),x->'consents',initial_status,now()+CASE WHEN p_level='urgent' THEN interval '2 hours' ELSE interval '24 hours' END FROM jsonb_array_elements(snap) x;
 UPDATE scansafe_private.announcement_sms_reviews SET notification_id=nid,payload=publish_announcement_sms.payload WHERE token=p_token;
 RETURN jsonb_build_object('owner_id',uid,'request_token',p_token,'notification_id',nid,'queued_count',n,'dispatch_enabled',active,'replayed',false);
END;
$function$
;
COMMIT;