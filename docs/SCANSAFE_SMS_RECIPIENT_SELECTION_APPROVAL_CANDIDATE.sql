-- CANDIDATE ONLY: test against isolated synthetic database before production migration.
-- No backfill, no replay of existing jobs, no provider calls, no change to sending budget.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='25s';
ALTER TABLE scansafe_private.announcement_sms_reviews ADD COLUMN selected_evacuee_ids bigint[];
ALTER TABLE scansafe_private.announcement_sms_jobs ADD COLUMN approval_owner_id uuid, ADD COLUMN approval_barcode_id bigint,
 ADD CONSTRAINT announcement_sms_approval_pair CHECK ((approval_owner_id IS NULL)=(approval_barcode_id IS NULL));
CREATE UNIQUE INDEX announcement_sms_approval_once ON scansafe_private.announcement_sms_jobs(approval_barcode_id) WHERE approval_barcode_id IS NOT NULL;

CREATE FUNCTION scansafe_private.selected_announcement_sms_snapshot(p_scope text,p_ids bigint[])
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'number'),'[]'::jsonb)
 FROM jsonb_array_elements(scansafe_private.announcement_sms_snapshot(p_scope)) x
 WHERE p_ids IS NULL OR EXISTS(
 SELECT 1 FROM jsonb_array_elements(x->'consents') c JOIN public.evacuees e
 ON e.auth_user_id=(c->>'owner')::uuid AND e.approval_status='approved'
 WHERE e.evacuee_id=ANY(p_ids))
$f$;

CREATE FUNCTION scansafe_private.sms_recipient_options()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 RETURN jsonb_build_object('owner_id',auth.uid(),'rows',(SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.full_name,q.evacuee_id),'[]'::jsonb) FROM (
 SELECT e.evacuee_id,e.full_name,count(DISTINCT c.number)::int AS eligible_numbers
 FROM public.evacuees e JOIN scansafe_private.household_sms_candidates('approved') c ON c.owner_id=e.auth_user_id
 WHERE e.approval_status='approved' GROUP BY e.evacuee_id,e.full_name ORDER BY e.full_name,e.evacuee_id LIMIT 1000
 ) q));
END
$f$;

CREATE FUNCTION scansafe_private.review_selected_announcement_sms(p_ids bigint[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); snap jsonb; tok uuid; n int; active boolean; epoch timestamptz;
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 IF p_ids IS NULL OR cardinality(p_ids) NOT BETWEEN 1 AND 200 OR EXISTS(SELECT 1 FROM unnest(p_ids) id WHERE id IS NULL OR id<=0) OR cardinality(p_ids)<>(SELECT count(DISTINCT id) FROM unnest(p_ids) id) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid recipient selection'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_ids) id WHERE NOT EXISTS(SELECT 1 FROM public.evacuees e JOIN scansafe_private.household_sms_candidates('approved') c ON c.owner_id=e.auth_user_id WHERE e.evacuee_id=id AND e.approval_status='approved')) THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Recipient eligibility changed'; END IF;
 snap:=scansafe_private.selected_announcement_sms_snapshot('approved',p_ids); n:=jsonb_array_length(snap);
 IF n NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Select between 1 and 200 eligible numbers'; END IF;
 DELETE FROM scansafe_private.announcement_sms_reviews WHERE owner_id=uid AND notification_id IS NULL AND expires_at<now();
 IF (SELECT count(*) FROM scansafe_private.announcement_sms_reviews WHERE owner_id=uid AND notification_id IS NULL)>=20 THEN RAISE EXCEPTION USING ERRCODE='54000',MESSAGE='Too many pending reviews'; END IF;
 SELECT enabled,enabled_at INTO active,epoch FROM scansafe_private.announcement_sms_control WHERE singleton;
 INSERT INTO scansafe_private.announcement_sms_reviews(owner_id,scope,fingerprint,expected,dispatch_enabled,dispatch_epoch,selected_evacuee_ids) VALUES(uid,'approved',md5(snap::text),n,active,epoch,p_ids) RETURNING token INTO tok;
 RETURN jsonb_build_object('owner_id',uid,'scope','selected','eligible_numbers',n,'limit',200,'review_token',tok,'dispatch_enabled',active);
END
$f$;
CREATE FUNCTION public.list_scansafe_sms_recipients() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.sms_recipient_options(); $f$;
CREATE FUNCTION public.review_scansafe_selected_sms(p_ids bigint[]) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.review_selected_announcement_sms(p_ids); $f$;
REVOKE ALL ON FUNCTION scansafe_private.selected_announcement_sms_snapshot(text,bigint[]),scansafe_private.sms_recipient_options(),scansafe_private.review_selected_announcement_sms(bigint[]),public.list_scansafe_sms_recipients(),public.review_scansafe_selected_sms(bigint[]) FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.sms_recipient_options(),scansafe_private.review_selected_announcement_sms(bigint[]),public.list_scansafe_sms_recipients(),public.review_scansafe_selected_sms(bigint[]) TO authenticated;

CREATE OR REPLACE FUNCTION scansafe_private.publish_announcement_sms(p_token uuid, p_title text, p_body text, p_level text, p_category text, p_sms text, p_expected integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); r scansafe_private.announcement_sms_reviews%rowtype; snap jsonb; nid bigint; active boolean; epoch timestamptz; v_payload jsonb; n integer; initial_status text;
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 IF p_sms IS NULL OR btrim(p_sms) !~ '^[A-Za-z0-9 .,!?;:()/''-]{1,150}$' OR p_expected IS NULL OR p_expected NOT BETWEEN 0 AND 200 THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid SMS or reviewed count'; END IF;
 v_payload:=jsonb_build_object('title',btrim(p_title),'body',btrim(p_body),'level',p_level,'category',p_category,'sms',btrim(p_sms),'count',p_expected);
 SELECT * INTO r FROM scansafe_private.announcement_sms_reviews WHERE token=p_token AND owner_id=uid FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Review unavailable'; END IF;
 IF r.notification_id IS NOT NULL THEN
  IF r.payload IS DISTINCT FROM v_payload THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Review already used'; END IF;
  RETURN jsonb_build_object('owner_id',uid,'request_token',p_token,'notification_id',r.notification_id,'queued_count',r.expected,'dispatch_enabled',r.dispatch_enabled,'replayed',true);
 END IF;
 IF r.expires_at<now() OR r.expected<>p_expected OR (p_level='urgent' AND r.scope<>'registered') THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Review changed or expired'; END IF;
 snap:=scansafe_private.selected_announcement_sms_snapshot(r.scope,r.selected_evacuee_ids); n:=jsonb_array_length(snap);
 IF n<>r.expected OR md5(snap::text)<>r.fingerprint THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Recipient set changed'; END IF;
 SELECT enabled,enabled_at INTO active,epoch FROM scansafe_private.announcement_sms_control WHERE singleton FOR UPDATE;
 IF active IS DISTINCT FROM r.dispatch_enabled OR epoch IS DISTINCT FROM r.dispatch_epoch THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Dispatch gate changed; review again'; END IF;
 initial_status:=CASE WHEN active THEN 'queued' ELSE 'paused' END;
 nid:=public.send_scansafe_announcement(p_title,p_body,'evacuees',p_level,p_category);
 INSERT INTO scansafe_private.announcement_sms_jobs(notification_id,number,scope,message,consent_snapshot,status,expires_at)
 SELECT nid,x->>'number',r.scope,'ScanSafe: '||btrim(p_sms),x->'consents',initial_status,now()+CASE WHEN p_level='urgent' THEN interval '2 hours' ELSE interval '24 hours' END FROM jsonb_array_elements(snap) x;
 UPDATE scansafe_private.announcement_sms_reviews SET notification_id=nid,payload=v_payload WHERE token=p_token;
 RETURN jsonb_build_object('owner_id',uid,'request_token',p_token,'notification_id',nid,'queued_count',n,'dispatch_enabled',active,'replayed',false);
END;
$function$;
CREATE OR REPLACE FUNCTION scansafe_private.claim_announcement_sms()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE ctl scansafe_private.announcement_sms_control%rowtype; j scansafe_private.announcement_sms_jobs%rowtype; current_consents jsonb; tok uuid;
BEGIN
 IF coalesce(auth.jwt()->>'role','')<>'service_role' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Worker only'; END IF;
 SELECT * INTO ctl FROM scansafe_private.announcement_sms_control WHERE singleton FOR UPDATE;
 IF NOT FOUND OR NOT ctl.enabled OR ctl.enabled_at IS NULL THEN RETURN jsonb_build_object('status','paused'); END IF;
 IF EXISTS(SELECT 1 FROM scansafe_private.announcement_sms_jobs WHERE status IN ('processing','uncertain')) THEN RETURN jsonb_build_object('status','review_required'); END IF;
 IF EXISTS(SELECT 1 FROM scansafe_private.announcement_sms_jobs WHERE claimed_at>now()-interval '1 minute') THEN RETURN jsonb_build_object('status','rate_limited'); END IF;
 IF (SELECT count(*) FROM scansafe_private.announcement_sms_jobs WHERE claimed_at >= date_trunc('day',now() AT TIME ZONE 'Asia/Manila') AT TIME ZONE 'Asia/Manila')>=ctl.daily_limit THEN RETURN jsonb_build_object('status','budget_exhausted'); END IF;
 UPDATE scansafe_private.announcement_sms_jobs SET status='expired',updated_at=now() WHERE status='queued' AND expires_at<=now();
 UPDATE scansafe_private.announcement_sms_jobs SET status='cancelled',updated_at=now() WHERE status='queued' AND created_at<ctl.enabled_at;
 SELECT x.* INTO j FROM scansafe_private.announcement_sms_jobs x WHERE x.status='queued' AND x.created_at>=ctl.enabled_at AND x.expires_at>now() ORDER BY x.job_id LIMIT 1 FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','empty'); END IF;
 SELECT jsonb_agg(jsonb_build_object('owner',c.owner_id,'person',c.person_id,'consent_at',c.consent_at) ORDER BY c.owner_id,c.person_id NULLS FIRST,c.consent_at) INTO current_consents FROM scansafe_private.household_sms_candidates(j.scope) c WHERE c.number=j.number AND (j.approval_barcode_id IS NULL OR (c.owner_id=j.approval_owner_id AND c.person_id IS NULL));
 IF current_consents IS DISTINCT FROM j.consent_snapshot OR NOT EXISTS(SELECT 1 FROM public.notifications n WHERE n.notification_id=j.notification_id AND n.status='active' AND ((j.approval_barcode_id IS NULL AND n.audience='evacuees' AND EXISTS(SELECT 1 FROM scansafe_private.announcement_publications p WHERE p.notification_id=n.notification_id)) OR (j.approval_barcode_id IS NOT NULL AND n.audience='specific' AND n.recipient_id=j.approval_owner_id AND n.title='Registration Approved' AND n.category='system' AND EXISTS(SELECT 1 FROM public.barcodes b JOIN public.evacuees e USING(evacuee_id) WHERE b.barcode_id=j.approval_barcode_id AND b.status='active' AND e.approval_status='approved' AND e.auth_user_id=j.approval_owner_id)))) THEN
 UPDATE scansafe_private.announcement_sms_jobs SET status='cancelled',updated_at=now() WHERE job_id=j.job_id;
 RETURN jsonb_build_object('status','cancelled','job_id',j.job_id);
 END IF;
 tok:=gen_random_uuid();
 UPDATE scansafe_private.announcement_sms_jobs SET status='processing',claimed_at=now(),claim_token=tok,updated_at=now() WHERE job_id=j.job_id;
 RETURN jsonb_build_object('status','processing','job_id',j.job_id,'claim_token',tok,'number',j.number,'message',j.message);
END;
$function$;
CREATE OR REPLACE FUNCTION scansafe_private.sms_specific_notice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k text; rid bigint;
begin
 if new.recipient_id is null or new.audience<>'specific' or new.status<>'active' then return new;end if;
 if new.title='Registration Approved' and new.category='system' then return new; -- approval SMS is handled by the deferred TextBee enqueue trigger
 elsif new.title='Accommodation Assignment' and new.category='accommodation' then k:='accommodation';
 elsif new.title ~ '^Needs Request #[0-9]{1,18} Updated$' and new.message like 'Your needs request is now ready for pickup%' then
  rid:=substring(new.title from '#([0-9]+)')::bigint;
  if exists(select 1 from public.need_requests r where r.request_id=rid and r.owner_id=new.recipient_id and r.status='ready_for_pickup') then k:='pickup';end if;
 end if;
 if k is not null then perform scansafe_private.enqueue_sms(new.notification_id,new.recipient_id,k);end if;
 return new;
exception when others then
 raise warning 'ScanSafe SMS enqueue failed for notification %',new.notification_id;
 return new;
end$function$;

CREATE FUNCTION scansafe_private.queue_approved_barcode_sms()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE barcode bigint; candidate record; active boolean;
BEGIN
 IF NEW.recipient_id IS NULL OR NEW.audience<>'specific' OR NEW.status<>'active' OR NEW.title<>'Registration Approved' OR NEW.category<>'system' THEN RETURN NEW; END IF;
 SELECT b.barcode_id INTO barcode FROM public.evacuees e JOIN public.barcodes b USING(evacuee_id)
 WHERE e.auth_user_id=NEW.recipient_id AND e.approval_status='approved' AND b.status='active' ORDER BY b.barcode_id LIMIT 1;
 IF barcode IS NULL THEN RETURN NEW; END IF;
 SELECT c.* INTO candidate FROM scansafe_private.household_sms_candidates('approved') c WHERE c.owner_id=NEW.recipient_id AND c.person_id IS NULL LIMIT 1;
 IF NOT FOUND THEN RETURN NEW; END IF;
 SELECT enabled INTO active FROM scansafe_private.announcement_sms_control WHERE singleton;
 INSERT INTO scansafe_private.announcement_sms_jobs(notification_id,number,scope,message,consent_snapshot,status,expires_at,approval_owner_id,approval_barcode_id)
 VALUES(NEW.notification_id,candidate.number,'approved','ScanSafe: Your registration is approved. Open your account to view your household barcode.',jsonb_build_array(jsonb_build_object('owner',candidate.owner_id,'person',NULL,'consent_at',candidate.consent_at)),CASE WHEN active THEN 'queued' ELSE 'paused' END,now()+interval '24 hours',NEW.recipient_id,barcode)
 ON CONFLICT DO NOTHING;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 RAISE WARNING 'ScanSafe approval SMS enqueue failed for notice %',NEW.notification_id; RETURN NEW;
END
$f$;
REVOKE ALL ON FUNCTION scansafe_private.queue_approved_barcode_sms() FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
CREATE CONSTRAINT TRIGGER scansafe_queue_approved_barcode_sms AFTER INSERT ON public.notifications DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scansafe_private.queue_approved_barcode_sms();
COMMIT;
