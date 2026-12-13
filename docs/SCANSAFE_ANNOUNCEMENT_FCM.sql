-- Production applied; do not rerun. Dispatch remains paused.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='25s';
CREATE TABLE scansafe_private.announcement_push_control(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 enabled boolean NOT NULL DEFAULT false, enabled_at timestamptz,
 daily_limit integer NOT NULL DEFAULT 100 CHECK(daily_limit BETWEEN 1 AND 500),
 CHECK(NOT enabled OR enabled_at IS NOT NULL)
);
INSERT INTO scansafe_private.announcement_push_control(singleton) VALUES(true);
CREATE TABLE scansafe_private.announcement_push_devices(
 owner_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
 device_token text UNIQUE,
 enabled boolean NOT NULL DEFAULT false,
 revision bigint NOT NULL DEFAULT 1 CHECK(revision>0),
 updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK((enabled AND device_token IS NOT NULL) OR (NOT enabled AND device_token IS NULL)),
 CHECK(device_token IS NULL OR (length(device_token) BETWEEN 20 AND 4096 AND device_token !~ '[[:space:][:cntrl:]]'))
);
CREATE TABLE scansafe_private.announcement_push_jobs(
 job_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 notification_id bigint NOT NULL REFERENCES public.notifications(notification_id) ON DELETE CASCADE,
 owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 consent_revision bigint NOT NULL,
 status text NOT NULL CHECK(status IN ('paused','queued','processing','provider_accepted','uncertain','cancelled','expired')),
 created_at timestamptz NOT NULL DEFAULT now(),
 expires_at timestamptz NOT NULL DEFAULT now()+interval '1 hour',
 claimed_at timestamptz,claim_token uuid UNIQUE,provider_id text,updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(notification_id,owner_id)
);
CREATE INDEX announcement_push_queue_idx ON scansafe_private.announcement_push_jobs(status,job_id);
ALTER TABLE scansafe_private.announcement_push_control ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.announcement_push_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.announcement_push_jobs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.announcement_push_control,scansafe_private.announcement_push_devices,scansafe_private.announcement_push_jobs FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
CREATE FUNCTION scansafe_private.set_announcement_push_preference(p_owner uuid,p_token text,p_enabled boolean,p_confirmed boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); d scansafe_private.announcement_push_devices%rowtype; rev bigint;
BEGIN
 IF uid IS NULL OR uid IS DISTINCT FROM p_owner OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Current evacuee account required'; END IF;
 IF p_enabled IS NULL OR (p_enabled AND (p_confirmed IS DISTINCT FROM true OR p_token IS NULL OR length(p_token) NOT BETWEEN 20 AND 4096 OR p_token ~ '[[:space:][:cntrl:]]')) OR (NOT p_enabled AND p_token IS NOT NULL) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Explicit device permission required'; END IF;
 PERFORM 1 FROM public.profiles WHERE id=uid FOR UPDATE;
 SELECT * INTO d FROM scansafe_private.announcement_push_devices WHERE owner_id=uid FOR UPDATE;
 IF FOUND AND d.enabled=p_enabled AND d.device_token IS NOT DISTINCT FROM p_token THEN RETURN jsonb_build_object('viewer_id',uid,'enabled',d.enabled,'revision',d.revision); END IF;
 INSERT INTO scansafe_private.announcement_push_devices(owner_id,device_token,enabled) VALUES(uid,p_token,p_enabled)
 ON CONFLICT(owner_id) DO UPDATE SET device_token=excluded.device_token,enabled=excluded.enabled,revision=announcement_push_devices.revision+1,updated_at=now() RETURNING revision INTO rev;
 UPDATE scansafe_private.announcement_push_jobs SET status='cancelled',updated_at=now() WHERE owner_id=uid AND status='queued';
 RETURN jsonb_build_object('viewer_id',uid,'enabled',p_enabled,'revision',rev);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Device enrollment unavailable; remove previous account enrollment first';
END;
$f$;
CREATE FUNCTION scansafe_private.read_announcement_push_preference()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); d scansafe_private.announcement_push_devices%rowtype;
BEGIN
 IF uid IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee account required'; END IF;
 SELECT * INTO d FROM scansafe_private.announcement_push_devices WHERE owner_id=uid;
 RETURN jsonb_build_object('viewer_id',uid,'enabled',coalesce(d.enabled,false),'revision',coalesce(d.revision,0));
END;
$f$;
CREATE FUNCTION scansafe_private.enqueue_announcement_push()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 INSERT INTO scansafe_private.announcement_push_jobs(notification_id,owner_id,consent_revision,status)
 SELECT NEW.notification_id,d.owner_id,d.revision,CASE WHEN c.enabled THEN 'queued' ELSE 'paused' END
 FROM scansafe_private.announcement_push_devices d JOIN public.profiles p ON p.id=d.owner_id AND p.role='evacuee'
 CROSS JOIN scansafe_private.announcement_push_control c
 JOIN public.notifications n ON n.notification_id=NEW.notification_id AND n.status='active' AND n.audience IN ('all','evacuees')
 WHERE d.owner_id=NEW.user_id AND d.enabled AND d.device_token IS NOT NULL AND c.singleton AND n.created_at>=d.updated_at
 ON CONFLICT(notification_id,owner_id) DO NOTHING;
 RETURN NEW;
END;
$f$;
CREATE TRIGGER scansafe_announcement_push_enqueue AFTER INSERT ON scansafe_private.announcement_recipients FOR EACH ROW EXECUTE FUNCTION scansafe_private.enqueue_announcement_push();
CREATE FUNCTION scansafe_private.announcement_push_monitor()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 RETURN jsonb_build_object('owner_id',auth.uid(),'dispatch_enabled',(SELECT enabled FROM scansafe_private.announcement_push_control WHERE singleton),'enrolled_devices',(SELECT count(*) FROM scansafe_private.announcement_push_devices WHERE enabled),'counts',(SELECT coalesce(jsonb_object_agg(s,n),'{}'::jsonb) FROM (SELECT status s,count(*) n FROM scansafe_private.announcement_push_jobs GROUP BY status) a),'jobs',(SELECT coalesce(jsonb_agg(to_jsonb(j) ORDER BY j.job_id DESC),'[]'::jsonb) FROM (SELECT job_id,notification_id,status,created_at,updated_at FROM scansafe_private.announcement_push_jobs ORDER BY job_id DESC LIMIT 100) j));
END;
$f$;
CREATE FUNCTION public.set_scansafe_announcement_push_preference(p_owner uuid,p_token text,p_enabled boolean,p_confirmed boolean) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.set_announcement_push_preference(p_owner,p_token,p_enabled,p_confirmed); $f$;
CREATE FUNCTION public.get_scansafe_announcement_push_preference() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.read_announcement_push_preference(); $f$;
CREATE FUNCTION public.get_scansafe_announcement_push_monitor() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.announcement_push_monitor(); $f$;
REVOKE ALL ON FUNCTION scansafe_private.enqueue_announcement_push(),scansafe_private.set_announcement_push_preference(uuid,text,boolean,boolean),scansafe_private.read_announcement_push_preference(),scansafe_private.announcement_push_monitor(),public.set_scansafe_announcement_push_preference(uuid,text,boolean,boolean),public.get_scansafe_announcement_push_preference(),public.get_scansafe_announcement_push_monitor() FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.set_announcement_push_preference(uuid,text,boolean,boolean),scansafe_private.read_announcement_push_preference(),scansafe_private.announcement_push_monitor(),public.set_scansafe_announcement_push_preference(uuid,text,boolean,boolean),public.get_scansafe_announcement_push_preference(),public.get_scansafe_announcement_push_monitor() TO authenticated;
DO $v$ BEGIN
 IF has_table_privilege('authenticated','scansafe_private.announcement_push_devices','SELECT') OR has_function_privilege('anon','public.get_scansafe_announcement_push_monitor()','EXECUTE') OR (SELECT enabled FROM scansafe_private.announcement_push_control WHERE singleton) THEN RAISE EXCEPTION 'Unexpected push permissions or activation'; END IF;
 BEGIN PERFORM scansafe_private.read_announcement_push_preference(); RAISE EXCEPTION 'Unauthenticated preference read permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $v$;
COMMIT;