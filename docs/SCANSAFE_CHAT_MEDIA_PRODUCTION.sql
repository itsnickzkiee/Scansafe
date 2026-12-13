-- Production applied; do not rerun.
BEGIN;
SET LOCAL lock_timeout='3s';
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types) VALUES('scansafe-chat-media','scansafe-chat-media',false,5242880,ARRAY['image/jpeg','image/png','image/webp']);
CREATE TABLE scansafe_private.chat_attachments(
 message_id bigint PRIMARY KEY REFERENCES public.messages(message_id) ON DELETE RESTRICT,
 object_path text UNIQUE NOT NULL,mime text NOT NULL CHECK(mime IN ('image/jpeg','image/png','image/webp')),
 byte_size bigint NOT NULL CHECK(byte_size BETWEEN 1 AND 5242880)
);
ALTER TABLE scansafe_private.chat_attachments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.chat_attachments FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
CREATE FUNCTION scansafe_private.chat_participant(p_id bigint) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT auth.uid() IS NOT NULL AND coalesce(public.current_user_role(),'') IN ('evacuee','admin','staff') AND EXISTS(SELECT 1 FROM public.messages m WHERE m.message_id=p_id AND auth.uid() IN (m.sender_id,m.receiver_id))
$f$;
CREATE FUNCTION scansafe_private.chat_object_readable(p_path text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM scansafe_private.chat_attachments a WHERE a.object_path=p_path AND scansafe_private.chat_participant(a.message_id))
$f$;
CREATE FUNCTION scansafe_private.chat_object_uploadable(p_path text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT auth.uid() IS NOT NULL AND (coalesce(public.is_staff(),false) OR (public.current_user_role()='evacuee' AND scansafe_private.chat_assignment_allowed(auth.uid()))) AND p_path ~ ('^'||auth.uid()::text||'/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$')
$f$;
CREATE POLICY scansafe_chat_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK(bucket_id='scansafe-chat-media' AND scansafe_private.chat_object_uploadable(name));
CREATE POLICY scansafe_chat_insert_guard ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK(bucket_id<>'scansafe-chat-media' OR scansafe_private.chat_object_uploadable(name));
CREATE POLICY scansafe_chat_select ON storage.objects FOR SELECT TO authenticated USING(bucket_id='scansafe-chat-media' AND scansafe_private.chat_object_readable(name));
CREATE POLICY scansafe_chat_select_guard ON storage.objects AS RESTRICTIVE FOR SELECT TO authenticated USING(bucket_id<>'scansafe-chat-media' OR scansafe_private.chat_object_readable(name));
CREATE POLICY scansafe_chat_no_update ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated USING(bucket_id<>'scansafe-chat-media') WITH CHECK(bucket_id<>'scansafe-chat-media');
CREATE POLICY scansafe_chat_no_delete ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated USING(bucket_id<>'scansafe-chat-media');
CREATE POLICY scansafe_chat_no_anon ON storage.objects AS RESTRICTIVE FOR ALL TO anon USING(bucket_id<>'scansafe-chat-media') WITH CHECK(bucket_id<>'scansafe-chat-media');
CREATE FUNCTION scansafe_private.read_chat_attachments(p_ids bigint[]) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF auth.uid() IS NULL OR coalesce(public.current_user_role(),'') NOT IN ('evacuee','admin','staff') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Account required'; END IF;
 IF p_ids IS NULL OR cardinality(p_ids)>100 THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid message list'; END IF;
 RETURN jsonb_build_object('owner_id',auth.uid(),'items',coalesce((SELECT jsonb_agg(to_jsonb(a)) FROM scansafe_private.chat_attachments a WHERE a.message_id=ANY(p_ids) AND scansafe_private.chat_participant(a.message_id)),'[]'::jsonb));
END;
$f$;
CREATE FUNCTION public.get_scansafe_chat_attachments(p_ids bigint[]) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.read_chat_attachments(p_ids); $f$;
CREATE FUNCTION scansafe_private.send_support_image(p_owner uuid,p_receiver uuid,p_caption text,p_token uuid,p_mime text,p_size bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE uid uuid:=auth.uid(); role_name text:=public.current_user_role(); object_key text; ext text; meta jsonb; receipt jsonb; existing bigint; a scansafe_private.chat_attachments%rowtype; m public.messages%rowtype; body text:=coalesce(nullif(btrim(p_caption),''),'[Image]');
BEGIN
 IF uid IS NULL OR uid IS DISTINCT FROM p_owner OR coalesce(role_name,'') NOT IN ('evacuee','admin','staff') OR (role_name<>'evacuee' AND NOT coalesce(public.is_staff(),false)) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Authorized account required'; END IF;
 ext:=CASE p_mime WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' WHEN 'image/webp' THEN 'webp' END;
 IF p_token IS NULL OR p_receiver IS NULL OR p_receiver=uid OR ext IS NULL OR p_size IS NULL OR p_size NOT BETWEEN 1 AND 5242880 OR length(body)>2000 THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid attachment'; END IF;
 object_key:=uid::text||'/'||p_token::text||'.'||ext;
 PERFORM pg_advisory_xact_lock(hashtextextended(uid::text||':'||p_token::text,0));
 SELECT message_id INTO existing FROM scansafe_private.support_message_receipts WHERE sender_id=uid AND client_token=p_token;
 IF FOUND THEN
  SELECT * INTO a FROM scansafe_private.chat_attachments WHERE message_id=existing;
  IF NOT FOUND OR a.object_path IS DISTINCT FROM object_key OR a.mime IS DISTINCT FROM p_mime OR a.byte_size IS DISTINCT FROM p_size THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Retry attachment changed'; END IF;
  SELECT * INTO m FROM public.messages WHERE message_id=existing;
  IF NOT FOUND OR m.sender_id IS DISTINCT FROM uid OR m.receiver_id IS DISTINCT FROM p_receiver OR m.message_text IS DISTINCT FROM body THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Retry message changed'; END IF;
  RETURN jsonb_build_object('owner_id',uid,'message_id',m.message_id,'receiver_id',m.receiver_id,'sent_at',m.sent_at,'object_path',object_key);
 END IF;
 SELECT metadata INTO meta FROM storage.objects WHERE bucket_id='scansafe-chat-media' AND name=object_key AND owner_id=uid::text;
 IF NOT FOUND OR meta->>'mimetype' IS DISTINCT FROM p_mime OR meta->>'size' IS DISTINCT FROM p_size::text THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Uploaded object not confirmed'; END IF;
 IF role_name='evacuee' THEN
  receipt:=scansafe_private.send_support_message(p_receiver,body,p_token);
 ELSE
  IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=p_receiver AND role='evacuee') OR NOT scansafe_private.chat_assignment_allowed(p_receiver) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Confirmed evacuee accommodation required'; END IF;
  receipt:=public.staff_send_scansafe_message_v2(p_receiver,body);
  INSERT INTO scansafe_private.support_message_receipts(sender_id,client_token,receiver_id,message_id) VALUES(uid,p_token,p_receiver,(receipt->>'message_id')::bigint);
 END IF;
 INSERT INTO scansafe_private.chat_attachments(message_id,object_path,mime,byte_size) VALUES((receipt->>'message_id')::bigint,object_key,p_mime,p_size);
 RETURN jsonb_build_object('owner_id',uid,'message_id',(receipt->>'message_id')::bigint,'receiver_id',p_receiver,'sent_at',receipt->>'sent_at','object_path',object_key);
END;
$f$;
CREATE FUNCTION public.send_scansafe_support_image(p_owner uuid,p_receiver uuid,p_caption text,p_token uuid,p_mime text,p_size bigint) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $f$ SELECT scansafe_private.send_support_image(p_owner,p_receiver,p_caption,p_token,p_mime,p_size); $f$;
REVOKE ALL ON FUNCTION scansafe_private.chat_participant(bigint),scansafe_private.chat_object_readable(text),scansafe_private.chat_object_uploadable(text),scansafe_private.read_chat_attachments(bigint[]),public.get_scansafe_chat_attachments(bigint[]),scansafe_private.send_support_image(uuid,uuid,text,uuid,text,bigint),public.send_scansafe_support_image(uuid,uuid,text,uuid,text,bigint) FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.chat_object_readable(text),scansafe_private.chat_object_uploadable(text),scansafe_private.read_chat_attachments(bigint[]),public.get_scansafe_chat_attachments(bigint[]),scansafe_private.send_support_image(uuid,uuid,text,uuid,text,bigint),public.send_scansafe_support_image(uuid,uuid,text,uuid,text,bigint) TO authenticated;
DO $v$ BEGIN
 IF has_table_privilege('authenticated','scansafe_private.chat_attachments','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('anon','public.get_scansafe_chat_attachments(bigint[])','EXECUTE') OR has_function_privilege('anon','public.send_scansafe_support_image(uuid,uuid,text,uuid,text,bigint)','EXECUTE') OR (SELECT public FROM storage.buckets WHERE id='scansafe-chat-media') THEN RAISE EXCEPTION 'Unexpected chat access'; END IF;
 IF scansafe_private.chat_object_readable('invalid') OR coalesce(scansafe_private.chat_object_uploadable('invalid'),false) THEN RAISE EXCEPTION 'Unauthenticated storage access'; END IF;
 BEGIN PERFORM public.get_scansafe_chat_attachments(ARRAY[]::bigint[]); RAISE EXCEPTION 'Unauthenticated attachment metadata access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $v$;
NOTIFY pgrst,'reload schema';
COMMIT;