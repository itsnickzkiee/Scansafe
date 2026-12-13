-- Production applied; do not rerun. FCM gate paused.
BEGIN;
SET LOCAL lock_timeout='3s';
CREATE TABLE scansafe_private.announcement_push_scheduler_state(singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),last_run timestamptz,last_status text NOT NULL DEFAULT 'not_started',last_http_status integer);
ALTER TABLE scansafe_private.announcement_push_scheduler_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.announcement_push_scheduler_state FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
INSERT INTO scansafe_private.announcement_push_scheduler_state(singleton) VALUES(true);
CREATE OR REPLACE FUNCTION scansafe_private.announcement_push_scheduler_tick()
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE ctl scansafe_private.announcement_push_control%rowtype; worker text; jwt text; r scansafe_scheduler_http.http_response; outcome text; status_code int;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Scheduler only'; END IF;
 IF NOT pg_try_advisory_xact_lock(79155243190002::bigint) THEN RETURN 'already_running'; END IF;
 SELECT * INTO ctl FROM scansafe_private.announcement_push_control WHERE singleton;
 IF NOT FOUND OR NOT ctl.enabled OR ctl.enabled_at IS NULL THEN outcome:='paused';
 ELSIF EXISTS(SELECT 1 FROM scansafe_private.announcement_push_jobs WHERE status IN ('processing','uncertain')) THEN outcome:='review_required';
 ELSIF NOT EXISTS(SELECT 1 FROM scansafe_private.announcement_push_jobs WHERE status='queued' AND expires_at>now() AND created_at>=ctl.enabled_at) THEN outcome:='empty';
 ELSE
  SELECT decrypted_secret INTO worker FROM vault.decrypted_secrets WHERE name='SCANSAFE_ANNOUNCEMENT_WORKER_SECRET';
  SELECT decrypted_secret INTO jwt FROM vault.decrypted_secrets WHERE name='SCANSAFE_ANNOUNCEMENT_SCHEDULER_ANON_JWT';
  IF worker IS NULL OR worker !~ '^[a-fA-F0-9]{64}$' OR jwt IS NULL OR jwt !~ '^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$' THEN outcome:='missing_credentials';
  ELSE
   BEGIN
    PERFORM scansafe_scheduler_http.http_reset_curlopt();
    IF NOT scansafe_scheduler_http.http_set_curlopt('CURLOPT_TIMEOUT_MS','55000') OR NOT scansafe_scheduler_http.http_set_curlopt('CURLOPT_CONNECTTIMEOUT_MS','5000') THEN RAISE EXCEPTION 'HTTP timeout configuration rejected'; END IF;
    SELECT * INTO r FROM scansafe_scheduler_http.http(ROW('POST','https://qsqcicxryimijulkcgkq.supabase.co/functions/v1/scansafe-announcement-push-dispatch',ARRAY[scansafe_scheduler_http.http_header('Authorization','Bearer '||jwt),scansafe_scheduler_http.http_header('apikey',jwt),scansafe_scheduler_http.http_header('x-scansafe-worker-secret',worker)],'application/json','{}')::scansafe_scheduler_http.http_request);
    status_code:=r.status;
    outcome:=CASE WHEN r.status=200 THEN 'worker_responded' ELSE 'worker_rejected' END;
    PERFORM scansafe_scheduler_http.http_reset_curlopt();
   EXCEPTION WHEN OTHERS THEN
    PERFORM scansafe_scheduler_http.http_reset_curlopt();
    outcome:='request_not_confirmed';
   END;
  END IF;
 END IF;
 UPDATE scansafe_private.announcement_push_scheduler_state SET last_run=clock_timestamp(),last_status=outcome,last_http_status=status_code WHERE singleton;
 RETURN outcome;
END;
$function$
;
REVOKE ALL ON FUNCTION scansafe_private.announcement_push_scheduler_tick() FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
SELECT cron.schedule('scansafe-announcement-push-every-minute','* * * * *',$job$SELECT scansafe_private.announcement_push_scheduler_tick();$job$);
DO $v$ BEGIN
 IF has_function_privilege('authenticated','scansafe_private.announcement_push_scheduler_tick()','EXECUTE') OR has_function_privilege('anon','scansafe_private.announcement_push_scheduler_tick()','EXECUTE') THEN RAISE EXCEPTION 'Unexpected scheduler access'; END IF;
 IF scansafe_private.announcement_push_scheduler_tick()<>'paused' THEN RAISE EXCEPTION 'Expected paused FCM scheduler'; END IF;
END $v$;
COMMIT;