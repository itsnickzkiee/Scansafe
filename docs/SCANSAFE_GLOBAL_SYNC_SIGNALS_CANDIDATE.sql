-- ScanSafe: payload-free, role-scoped invalidation. Never publish private records.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE TABLE public.scansafe_sync_signals (
 signal_key text PRIMARY KEY,
 audience text NOT NULL CHECK(audience IN ('staff','admin','owner','evacuees')),
 owner_id uuid,
 topic text NOT NULL CHECK(topic IN ('household','operations','needs','notices','messages','personnel','preferences','media')),
 changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 transaction_id bigint NOT NULL,
 CHECK((audience='owner')=(owner_id IS NOT NULL))
);
ALTER TABLE public.scansafe_sync_signals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.scansafe_sync_signals FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.scansafe_sync_signals TO authenticated;
CREATE FUNCTION scansafe_private.can_read_sync(p_audience text,p_owner uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT auth.uid() IS NOT NULL AND (
 (p_audience='owner' AND p_owner=auth.uid() AND public.current_user_role() IN ('admin','staff','evacuee')) OR
 (p_audience='staff' AND public.current_user_role() IN ('admin','staff')) OR
 (p_audience='admin' AND public.current_user_role()='admin') OR
 (p_audience='evacuees' AND public.current_user_role()='evacuee'))
$$;
REVOKE ALL ON FUNCTION scansafe_private.can_read_sync(text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.can_read_sync(text,uuid) TO authenticated;
CREATE POLICY scansafe_sync_read ON public.scansafe_sync_signals FOR SELECT TO authenticated USING (scansafe_private.can_read_sync(audience,owner_id));
CREATE FUNCTION scansafe_private.emit_sync_signal(p_audience text,p_owner uuid,p_topic text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k text;
BEGIN
 IF p_audience='owner' AND p_owner IS NULL THEN RETURN; END IF;
 k:=p_audience||':'||coalesce(p_owner::text,'-')||':'||p_topic;
 -- Best-effort coalescing: no waiting for another operational transaction.
 IF NOT pg_try_advisory_xact_lock(hashtextextended('scansafe-sync:'||k,0)) THEN RETURN; END IF;
 INSERT INTO public.scansafe_sync_signals(signal_key,audience,owner_id,topic,transaction_id)
 VALUES(k,p_audience,p_owner,p_topic,txid_current())
 ON CONFLICT(signal_key) DO UPDATE SET changed_at=clock_timestamp(),transaction_id=excluded.transaction_id
 WHERE public.scansafe_sync_signals.transaction_id<>excluded.transaction_id;
END $$;
CREATE FUNCTION scansafe_private.sync_changed_record() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE row_data jsonb; old_data jsonb; item jsonb; topic text:=TG_ARGV[0]; owner_field text:=TG_ARGV[1]; owner uuid; grp bigint; eid bigint; aid text;
BEGIN
 IF TG_OP='UPDATE' AND NEW IS NOT DISTINCT FROM OLD THEN RETURN NEW; END IF;
 IF TG_OP<>'DELETE' THEN row_data:=to_jsonb(NEW); END IF;
 IF TG_OP<>'INSERT' THEN old_data:=to_jsonb(OLD); END IF;
 IF topic='personnel' THEN PERFORM scansafe_private.emit_sync_signal('admin',NULL,topic);
 ELSIF topic NOT IN ('messages','preferences') THEN
  PERFORM scansafe_private.emit_sync_signal('staff',NULL,topic);
 END IF;
 FOR item IN SELECT DISTINCT x FROM jsonb_array_elements(jsonb_build_array(row_data,old_data)) x WHERE x<>'null'::jsonb LOOP
  owner:=NULL;
  IF owner_field='notification' THEN
   aid:=item->>'audience';
   IF aid IN ('all','evacuees') AND item->>'status'='active' THEN PERFORM scansafe_private.emit_sync_signal('evacuees',NULL,topic); END IF;
   IF aid='specific' THEN owner:=(item->>'recipient_id')::uuid; END IF;
  ELSIF owner_field='message' THEN
   PERFORM scansafe_private.emit_sync_signal('owner',(item->>'sender_id')::uuid,topic);
   owner:=(item->>'receiver_id')::uuid;
  ELSIF owner_field='group_id' THEN
   grp:=(item->>'group_id')::bigint;
   FOR owner IN SELECT auth_user_id FROM public.evacuees WHERE group_id=grp AND auth_user_id IS NOT NULL LOOP
    PERFORM scansafe_private.emit_sync_signal('owner',owner,topic);
   END LOOP;
   owner:=NULL;
  ELSIF owner_field='evacuee_id' THEN
   eid:=(item->>'evacuee_id')::bigint;
   SELECT auth_user_id INTO owner FROM public.evacuees WHERE evacuee_id=eid;
  ELSIF owner_field='stay_id' THEN
   FOR owner IN SELECT e.auth_user_id FROM public.scansafe_operation_stays s JOIN public.evacuees e USING(group_id) WHERE s.stay_id=(item->>'stay_id')::bigint AND e.auth_user_id IS NOT NULL LOOP
    PERFORM scansafe_private.emit_sync_signal('owner',owner,topic);
   END LOOP;
   owner:=NULL;
  ELSIF owner_field='global' THEN
   PERFORM scansafe_private.emit_sync_signal('evacuees',NULL,topic);
  ELSIF owner_field<>'' THEN owner:=(item->>owner_field)::uuid;
  END IF;
  IF owner IS NOT NULL THEN PERFORM scansafe_private.emit_sync_signal('owner',owner,topic); END IF;
 END LOOP;
 RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
EXCEPTION WHEN OTHERS THEN
 -- Notification delivery is never an authorization or transaction prerequisite.
 RAISE WARNING 'ScanSafe sync signal skipped for %',TG_TABLE_NAME;
 RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
END $$;
REVOKE ALL ON FUNCTION scansafe_private.emit_sync_signal(text,uuid,text),scansafe_private.sync_changed_record() FROM PUBLIC,anon,authenticated;
DO $install$
DECLARE x record;
BEGIN
 FOR x IN SELECT * FROM (VALUES
 ('public','evacuees','household','auth_user_id'),
 ('public','evacuee_groups','household','group_id'),
 ('public','barcodes','household','evacuee_id'),
 ('public','profiles','personnel','id'),
 ('public','messages','messages','message'),
 ('public','notifications','notices','notification'),
 ('public','need_requests','needs','owner_id'),
 ('public','accommodation_assignments','operations','group_id'),
 ('public','accommodation_spaces','operations',''),
 ('public','scansafe_operations','operations','global'),
 ('public','scansafe_operation_stays','operations','group_id'),
 ('public','scansafe_account_media','media','owner_id'),
 ('scansafe_private','household_roster_submissions','household','evacuee_id'),
 ('scansafe_private','verified_household_members','household','evacuee_id'),
 ('scansafe_private','household_contact_updates','household','owner_id'),
 ('scansafe_private','household_add_requests','household','owner_id'),
 ('scansafe_private','household_remove_requests','household','owner_id'),
 ('scansafe_private','household_correction_requests','household','owner_id'),
 ('scansafe_private','member_arrivals','operations','stay_id'),
 ('scansafe_private','member_departures','operations','stay_id'),
 ('scansafe_private','member_sms_contacts','preferences','owner_id'),
 ('scansafe_private','sms_preferences','preferences','owner_id'),
 ('split_stage','reservations','operations','group_id'),
 ('split_stage','placements','operations','group_id')
 ) AS t(sch,tab,topic,owner_field) LOOP
 IF to_regclass(format('%I.%I',x.sch,x.tab)) IS NULL THEN IF x.sch='scansafe_private' AND x.tab='member_sms_contacts' THEN RAISE NOTICE 'Optional SMS contact module is not installed'; CONTINUE; END IF; RAISE EXCEPTION 'Missing sync source %.%',x.sch,x.tab; END IF;
 EXECUTE format('CREATE TRIGGER scansafe_sync_invalidate AFTER INSERT OR UPDATE OR DELETE ON %I.%I FOR EACH ROW EXECUTE FUNCTION scansafe_private.sync_changed_record(%L,%L)',x.sch,x.tab,x.topic,x.owner_field);
 END LOOP;
END $install$;
ALTER PUBLICATION supabase_realtime ADD TABLE public.scansafe_sync_signals;
COMMIT;
