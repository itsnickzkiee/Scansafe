-- Production applied; do not rerun.
BEGIN;
SET LOCAL lock_timeout='3s';
CREATE FUNCTION scansafe_private.claim_announcement_push()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE c scansafe_private.announcement_push_control%rowtype; j scansafe_private.announcement_push_jobs%rowtype; d scansafe_private.announcement_push_devices%rowtype; tok uuid;
BEGIN
 IF coalesce(auth.jwt()->>'role','')<>'service_role' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Worker only'; END IF;
 SELECT * INTO c FROM scansafe_private.announcement_push_control WHERE singleton FOR UPDATE;
 IF NOT FOUND OR NOT c.enabled OR c.enabled_at IS NULL THEN RETURN jsonb_build_object('status','paused'); END IF;
 IF EXISTS(SELECT 1 FROM scansafe_private.announcement_push_jobs WHERE status IN ('processing','uncertain')) THEN RETURN jsonb_build_object('status','review_required'); END IF;
 IF (SELECT count(*) FROM scansafe_private.announcement_push_jobs WHERE claimed_at >= date_trunc('day',now() AT TIME ZONE 'Asia/Manila') AT TIME ZONE 'Asia/Manila')>=c.daily_limit THEN RETURN jsonb_build_object('status','budget_exhausted'); END IF;
 UPDATE scansafe_private.announcement_push_jobs SET status='expired',updated_at=now() WHERE status='queued' AND expires_at<=now();
 UPDATE scansafe_private.announcement_push_jobs SET status='cancelled',updated_at=now() WHERE status='queued' AND created_at<c.enabled_at;
 SELECT * INTO j FROM scansafe_private.announcement_push_jobs WHERE status='queued' AND created_at>=c.enabled_at AND expires_at>now() ORDER BY job_id LIMIT 1 FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','empty'); END IF;
 SELECT * INTO d FROM scansafe_private.announcement_push_devices WHERE owner_id=j.owner_id;
 IF NOT FOUND OR NOT d.enabled OR d.revision<>j.consent_revision OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=j.owner_id AND p.role='evacuee') OR NOT EXISTS(SELECT 1 FROM scansafe_private.announcement_recipients a JOIN public.notifications n USING(notification_id) WHERE a.user_id=j.owner_id AND a.notification_id=j.notification_id AND n.status='active' AND n.audience IN ('all','evacuees')) THEN
 UPDATE scansafe_private.announcement_push_jobs SET status='cancelled',updated_at=now() WHERE job_id=j.job_id; RETURN jsonb_build_object('status','cancelled','job_id',j.job_id);
 END IF;
 tok:=gen_random_uuid();
 UPDATE scansafe_private.announcement_push_jobs SET status='processing',claimed_at=now(),claim_token=tok,updated_at=now() WHERE job_id=j.job_id;
 RETURN jsonb_build_object('status','processing','job_id',j.job_id,'claim_token',tok,'device_token',d.device_token);
END;
$f$;
CREATE FUNCTION scansafe_private.finish_announcement_push(p_id bigint,p_token uuid,p_status text,p_provider_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF coalesce(auth.jwt()->>'role','')<>'service_role' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Worker only'; END IF;
 IF p_status IS NULL OR p_status NOT IN ('provider_accepted','uncertain') OR (p_status='provider_accepted' AND (p_provider_id IS NULL OR length(p_provider_id)>512 OR p_provider_id !~ '^projects/scansafe-8e558/messages/[^[:space:][:cntrl:]]+$')) OR (p_status='uncertain' AND p_provider_id IS NOT NULL) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid receipt'; END IF;
 UPDATE scansafe_private.announcement_push_jobs SET status=p_status,provider_id=p_provider_id,updated_at=now() WHERE job_id=p_id AND claim_token=p_token AND status='processing';
 IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='40001',MESSAGE='Claim not confirmed'; END IF;
 RETURN jsonb_build_object('job_id',p_id,'status',p_status);
END;
$f$;
CREATE FUNCTION public.claim_scansafe_announcement_push() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $f$ SELECT scansafe_private.claim_announcement_push(); $f$;
CREATE FUNCTION public.finish_scansafe_announcement_push(p_id bigint,p_token uuid,p_status text,p_provider_id text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $f$ SELECT scansafe_private.finish_announcement_push(p_id,p_token,p_status,p_provider_id); $f$;
REVOKE ALL ON FUNCTION scansafe_private.claim_announcement_push(),scansafe_private.finish_announcement_push(bigint,uuid,text,text),public.claim_scansafe_announcement_push(),public.finish_scansafe_announcement_push(bigint,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION public.claim_scansafe_announcement_push(),public.finish_scansafe_announcement_push(bigint,uuid,text,text) TO service_role;
DO $v$ BEGIN
 IF has_function_privilege('authenticated','public.claim_scansafe_announcement_push()','EXECUTE') OR has_function_privilege('anon','public.claim_scansafe_announcement_push()','EXECUTE') THEN RAISE EXCEPTION 'Unexpected push worker grants'; END IF;
 BEGIN PERFORM public.claim_scansafe_announcement_push(); RAISE EXCEPTION 'Unauthenticated push claim allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $v$;
COMMIT;