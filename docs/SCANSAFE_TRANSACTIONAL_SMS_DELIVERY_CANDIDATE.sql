-- Candidate: apply only after transactional consent candidate.
-- Reuse the existing TextBee transport, quota, worker lock and completion RPC.
-- Logical queues are separated by event classification, not by another sender.
BEGIN;
ALTER TABLE scansafe_private.announcement_sms_jobs ADD COLUMN transactional_kind text, ADD COLUMN transactional_owner_id uuid REFERENCES public.profiles(id);
ALTER TABLE scansafe_private.announcement_sms_jobs ADD CONSTRAINT transactional_sms_job_class CHECK (
 (transactional_kind IS NULL AND transactional_owner_id IS NULL) OR
 (transactional_owner_id IS NOT NULL AND transactional_kind IS NOT NULL AND transactional_kind IN ('approval','correction','add_authorized','add_rejected','add_completed','remove_authorized','remove_rejected','remove_completed','accommodation') AND ((transactional_kind='approval' AND approval_owner_id IS NOT NULL AND approval_owner_id=transactional_owner_id AND approval_barcode_id IS NOT NULL) OR (transactional_kind<>'approval' AND approval_owner_id IS NULL AND approval_barcode_id IS NULL)))
);
CREATE INDEX transactional_sms_job_owner_idx ON scansafe_private.announcement_sms_jobs(transactional_owner_id,status) WHERE transactional_owner_id IS NOT NULL;

CREATE FUNCTION scansafe_private.transactional_sms_kind(p_title text,p_category text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT CASE WHEN p_category='system' THEN CASE p_title
 WHEN 'Registration Approved' THEN 'approval'
 WHEN 'Registration Needs Correction' THEN 'correction'
 WHEN 'Household membership authorized' THEN 'add_authorized'
 WHEN 'Household membership rejected' THEN 'add_rejected'
 WHEN 'Household membership completed' THEN 'add_completed'
 WHEN 'Household removal authorized' THEN 'remove_authorized'
 WHEN 'Household removal rejected' THEN 'remove_rejected'
 WHEN 'Household removal completed' THEN 'remove_completed'
 END WHEN p_category='accommodation' AND p_title='Accommodation Assignment' THEN 'accommodation' END
$$;
CREATE FUNCTION scansafe_private.transactional_sms_template(p_kind text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT CASE p_kind
 WHEN 'approval' THEN 'ScanSafe: Your registration is approved. Open your account to view your household barcode.'
 WHEN 'correction' THEN 'ScanSafe: Your registration needs correction. Open your account to review and resubmit.'
 WHEN 'add_authorized' THEN 'ScanSafe: Your request to add a household member is authorized. Open your account to submit details.'
 WHEN 'add_rejected' THEN 'ScanSafe: Your household addition request was rejected. Open your account for the review note.'
 WHEN 'add_completed' THEN 'ScanSafe: Your household addition is verified. Open your account to view the updated roster.'
 WHEN 'remove_authorized' THEN 'ScanSafe: Your household removal request is authorized. Open your account to confirm it.'
 WHEN 'remove_rejected' THEN 'ScanSafe: Your household removal request was rejected. Open your account for the review note.'
 WHEN 'remove_completed' THEN 'ScanSafe: Your household removal is verified. Open your account to view the updated roster.'
 WHEN 'accommodation' THEN 'ScanSafe: Your accommodation assignment was updated. Open your account for details.'
 END
$$;

CREATE FUNCTION scansafe_private.transactional_sms_snapshot(p_owner uuid,p_number text) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT jsonb_build_array(jsonb_build_object('owner',p.owner_id,'person',NULL,'consent_at',p.updated_at))
 FROM scansafe_private.transactional_sms_preferences p
 WHERE p.owner_id=p_owner AND p.enabled AND p.number=p_number AND p.number=scansafe_private.sms_number(p_owner)
$$;
-- Keep the established deferred approval trigger, extend it to recognized personal notices.
CREATE OR REPLACE FUNCTION scansafe_private.queue_approved_barcode_sms() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k text; e public.evacuees%rowtype; pref scansafe_private.transactional_sms_preferences%rowtype; bc bigint; active boolean; snapshot jsonb;
BEGIN
 IF NEW.recipient_id IS NULL OR NEW.audience<>'specific' OR NEW.status<>'active' THEN RETURN NEW; END IF;
 k:=scansafe_private.transactional_sms_kind(NEW.title,NEW.category);
 IF k IS NULL THEN RETURN NEW; END IF;
 SELECT * INTO e FROM public.evacuees WHERE auth_user_id=NEW.recipient_id;
 IF NOT FOUND THEN RETURN NEW; END IF;
 IF k='approval' THEN
  IF e.approval_status<>'approved' THEN RETURN NEW; END IF;
  SELECT barcode_id INTO bc FROM public.barcodes WHERE evacuee_id=e.evacuee_id AND status='active' ORDER BY barcode_id LIMIT 1;
  IF bc IS NULL THEN RETURN NEW; END IF;
 ELSIF k='correction' THEN
  IF e.approval_status<>'rejected' THEN RETURN NEW; END IF;
 ELSIF e.approval_status<>'approved' THEN RETURN NEW;
 END IF;
 SELECT * INTO pref FROM scansafe_private.transactional_sms_preferences WHERE owner_id=NEW.recipient_id;
 IF NOT FOUND THEN RETURN NEW; END IF;
 snapshot:=scansafe_private.transactional_sms_snapshot(pref.owner_id,pref.number);
 IF snapshot IS NULL THEN RETURN NEW; END IF;
 SELECT enabled INTO active FROM scansafe_private.announcement_sms_control WHERE singleton;
 INSERT INTO scansafe_private.announcement_sms_jobs(notification_id,number,scope,message,consent_snapshot,status,expires_at,approval_owner_id,approval_barcode_id,transactional_kind,transactional_owner_id)
 VALUES(NEW.notification_id,pref.number,CASE WHEN k='correction' THEN 'registered' ELSE 'approved' END,scansafe_private.transactional_sms_template(k),snapshot,CASE WHEN active THEN 'queued' ELSE 'paused' END,now()+interval '24 hours',CASE WHEN k='approval' THEN pref.owner_id END,bc,k,pref.owner_id)
 ON CONFLICT DO NOTHING;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 RAISE WARNING 'ScanSafe transactional SMS enqueue failed for notice %',NEW.notification_id; RETURN NEW;
END $$;
-- Legacy pending approval jobs cannot silently inherit the new independent consent.
UPDATE scansafe_private.announcement_sms_jobs SET status='cancelled',updated_at=now() WHERE approval_barcode_id IS NOT NULL AND transactional_kind IS NULL AND status IN ('queued','paused');
-- Existing manual accommodation jobs must not compete with the new transactional route.
UPDATE scansafe_private.sms_outbox SET status='cancelled',updated_at=now() WHERE kind='accommodation' AND status='queued';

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
 elsif new.title='Accommodation Assignment' and new.category='accommodation' then return new; -- separate transactional consent path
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
 IF j.transactional_kind IS NOT NULL THEN
  current_consents:=scansafe_private.transactional_sms_snapshot(j.transactional_owner_id,j.number);
  IF current_consents IS NULL OR current_consents IS DISTINCT FROM j.consent_snapshot OR j.message IS DISTINCT FROM scansafe_private.transactional_sms_template(j.transactional_kind) OR NOT EXISTS(
   SELECT 1 FROM public.notifications n JOIN public.evacuees e ON e.auth_user_id=n.recipient_id
   WHERE n.notification_id=j.notification_id AND n.status='active' AND n.audience='specific' AND n.recipient_id=j.transactional_owner_id
   AND scansafe_private.transactional_sms_kind(n.title,n.category)=j.transactional_kind
   AND ((j.transactional_kind='correction' AND e.approval_status='rejected') OR (j.transactional_kind<>'correction' AND e.approval_status='approved'))
   AND (j.transactional_kind<>'approval' OR EXISTS(SELECT 1 FROM public.barcodes b WHERE b.barcode_id=j.approval_barcode_id AND b.evacuee_id=e.evacuee_id AND b.status='active'))
  ) THEN
   UPDATE scansafe_private.announcement_sms_jobs SET status='cancelled',updated_at=now() WHERE job_id=j.job_id;
   RETURN jsonb_build_object('status','cancelled','job_id',j.job_id);
  END IF;
 ELSE
 SELECT jsonb_agg(jsonb_build_object('owner',c.owner_id,'person',c.person_id,'consent_at',c.consent_at) ORDER BY c.owner_id,c.person_id NULLS FIRST,c.consent_at) INTO current_consents FROM scansafe_private.household_sms_candidates(j.scope) c WHERE c.number=j.number AND (j.approval_barcode_id IS NULL OR (c.owner_id=j.approval_owner_id AND c.person_id IS NULL));
 IF current_consents IS DISTINCT FROM j.consent_snapshot OR NOT EXISTS(SELECT 1 FROM public.notifications n WHERE n.notification_id=j.notification_id AND n.status='active' AND ((j.approval_barcode_id IS NULL AND n.audience='evacuees' AND EXISTS(SELECT 1 FROM scansafe_private.announcement_publications p WHERE p.notification_id=n.notification_id)) OR (j.approval_barcode_id IS NOT NULL AND n.audience='specific' AND n.recipient_id=j.approval_owner_id AND n.title='Registration Approved' AND n.category='system' AND EXISTS(SELECT 1 FROM public.barcodes b JOIN public.evacuees e USING(evacuee_id) WHERE b.barcode_id=j.approval_barcode_id AND b.status='active' AND e.approval_status='approved' AND e.auth_user_id=j.approval_owner_id)))) THEN
 UPDATE scansafe_private.announcement_sms_jobs SET status='cancelled',updated_at=now() WHERE job_id=j.job_id;
 RETURN jsonb_build_object('status','cancelled','job_id',j.job_id);
 END IF;
 END IF;
 tok:=gen_random_uuid();
 UPDATE scansafe_private.announcement_sms_jobs SET status='processing',claimed_at=now(),claim_token=tok,updated_at=now() WHERE job_id=j.job_id;
 RETURN jsonb_build_object('status','processing','job_id',j.job_id,'claim_token',tok,'number',j.number,'message',j.message);
END;
$function$;
CREATE OR REPLACE FUNCTION scansafe_private.announcement_sms_monitor()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid();
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 RETURN jsonb_build_object('owner_id',uid,'dispatch_enabled',(SELECT enabled FROM scansafe_private.announcement_sms_control WHERE singleton),'counts',(SELECT coalesce(jsonb_object_agg(s,n),'{}'::jsonb) FROM (SELECT status s,count(*) n FROM scansafe_private.announcement_sms_jobs WHERE transactional_kind IS NULL AND approval_barcode_id IS NULL GROUP BY status) c),'jobs',(SELECT coalesce(jsonb_agg(to_jsonb(j) ORDER BY j.job_id DESC),'[]'::jsonb) FROM (SELECT job_id,notification_id,status,created_at,expires_at,updated_at,provider_id FROM scansafe_private.announcement_sms_jobs WHERE transactional_kind IS NULL AND approval_barcode_id IS NULL ORDER BY job_id DESC LIMIT 100) j));
END;
$function$;
CREATE FUNCTION scansafe_private.transactional_sms_monitor() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid();
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 RETURN jsonb_build_object('owner_id',u,'dispatch_enabled',(SELECT enabled FROM scansafe_private.announcement_sms_control WHERE singleton),
 'counts',(SELECT coalesce(jsonb_object_agg(status,n),'{}'::jsonb) FROM (SELECT status,count(*) n FROM scansafe_private.announcement_sms_jobs WHERE transactional_kind IS NOT NULL OR approval_barcode_id IS NOT NULL GROUP BY status)c),
 'jobs',(SELECT coalesce(jsonb_agg(to_jsonb(j) ORDER BY j.job_id DESC),'[]'::jsonb) FROM (SELECT job_id,notification_id,coalesce(transactional_kind,'legacy_approval') kind,status,created_at,expires_at,updated_at,provider_id FROM scansafe_private.announcement_sms_jobs WHERE transactional_kind IS NOT NULL OR approval_barcode_id IS NOT NULL ORDER BY job_id DESC LIMIT 100)j));
END $$;
CREATE FUNCTION public.get_scansafe_transactional_sms_monitor() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.transactional_sms_monitor() $$;
REVOKE ALL ON FUNCTION scansafe_private.transactional_sms_kind(text,text),scansafe_private.transactional_sms_template(text),scansafe_private.transactional_sms_snapshot(uuid,text),scansafe_private.transactional_sms_monitor(),public.get_scansafe_transactional_sms_monitor() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.transactional_sms_monitor(),public.get_scansafe_transactional_sms_monitor() TO authenticated;
COMMIT;
