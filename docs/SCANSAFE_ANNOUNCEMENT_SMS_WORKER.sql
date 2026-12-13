-- Applied production migration. Do not rerun.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
CREATE FUNCTION scansafe_private.claim_announcement_sms()
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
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
 SELECT jsonb_agg(jsonb_build_object('owner',c.owner_id,'person',c.person_id,'consent_at',c.consent_at) ORDER BY c.owner_id,c.person_id NULLS FIRST,c.consent_at) INTO current_consents FROM scansafe_private.household_sms_candidates(j.scope) c WHERE c.number=j.number;
 IF current_consents IS DISTINCT FROM j.consent_snapshot OR NOT EXISTS(SELECT 1 FROM public.notifications n JOIN scansafe_private.announcement_publications p USING(notification_id) WHERE n.notification_id=j.notification_id AND n.status='active' AND n.audience='evacuees') THEN
 UPDATE scansafe_private.announcement_sms_jobs SET status='cancelled',updated_at=now() WHERE job_id=j.job_id;
 RETURN jsonb_build_object('status','cancelled','job_id',j.job_id);
 END IF;
 tok:=gen_random_uuid();
 UPDATE scansafe_private.announcement_sms_jobs SET status='processing',claimed_at=now(),claim_token=tok,updated_at=now() WHERE job_id=j.job_id;
 RETURN jsonb_build_object('status','processing','job_id',j.job_id,'claim_token',tok,'number',j.number,'message',j.message);
END;
$f$;
CREATE FUNCTION scansafe_private.finish_announcement_sms(p_id bigint,p_token uuid,p_status text,p_provider_id text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF coalesce(auth.jwt()->>'role','')<>'service_role' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Worker only'; END IF;
 IF p_status IS NULL OR p_status NOT IN ('provider_queued','uncertain') OR (p_status='provider_queued' AND (p_provider_id IS NULL OR p_provider_id !~ '^[a-fA-F0-9]{24}$')) OR (p_status='uncertain' AND p_provider_id IS NOT NULL) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid receipt'; END IF;
 UPDATE scansafe_private.announcement_sms_jobs SET status=p_status,provider_id=p_provider_id,updated_at=now() WHERE job_id=p_id AND claim_token=p_token AND status='processing';
 IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Claim not confirmed'; END IF;
 RETURN jsonb_build_object('job_id',p_id,'status',p_status);
END;
$f$;
CREATE FUNCTION public.claim_scansafe_announcement_sms() RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.claim_announcement_sms(); $f$;
CREATE FUNCTION public.finish_scansafe_announcement_sms(p_id bigint,p_token uuid,p_status text,p_provider_id text) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.finish_announcement_sms(p_id,p_token,p_status,p_provider_id); $f$;
REVOKE ALL ON FUNCTION scansafe_private.claim_announcement_sms(),scansafe_private.finish_announcement_sms(bigint,uuid,text,text),public.claim_scansafe_announcement_sms(),public.finish_scansafe_announcement_sms(bigint,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.claim_announcement_sms(),scansafe_private.finish_announcement_sms(bigint,uuid,text,text),public.claim_scansafe_announcement_sms(),public.finish_scansafe_announcement_sms(bigint,uuid,text,text) TO service_role;
DO $v$ BEGIN
 IF has_function_privilege('authenticated','public.claim_scansafe_announcement_sms()','EXECUTE') OR has_function_privilege('anon','public.claim_scansafe_announcement_sms()','EXECUTE') THEN RAISE EXCEPTION 'Unexpected claim access'; END IF;
 BEGIN PERFORM scansafe_private.claim_announcement_sms(); RAISE EXCEPTION 'Unauthenticated claim not blocked'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $v$;
COMMIT;