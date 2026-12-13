-- Candidate: independent ID images. New registrations require separate capture; legacy records preserved.
BEGIN;
ALTER TABLE public.evacuees ADD COLUMN id_capture_required boolean NOT NULL DEFAULT false;
ALTER TABLE public.evacuees ALTER COLUMN id_capture_required SET DEFAULT true;
CREATE TABLE scansafe_private.registration_id_captures(
 evacuee_id bigint PRIMARY KEY REFERENCES public.evacuees(evacuee_id),
 owner_id uuid NOT NULL REFERENCES public.profiles(id),
 id_type text NOT NULL,
 front_path text NOT NULL UNIQUE,
 back_path text UNIQUE,
 captured_at timestamptz NOT NULL DEFAULT now(),
 CHECK(back_path IS NULL OR back_path<>front_path)
);
ALTER TABLE scansafe_private.registration_id_captures ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scansafe_private.registration_id_captures FROM PUBLIC,anon,authenticated;
CREATE FUNCTION scansafe_private.id_requires_back(p_type text) RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $$
BEGIN
 IF p_type IS NULL OR p_type NOT IN ('National ID','Barangay ID','Voter''s ID','Driver''s License','School ID','Senior Citizen ID','PWD ID','Passport','Other Government ID') THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Select a supported ID type'; END IF;
 RETURN p_type<>'Passport';
END $$;
CREATE FUNCTION scansafe_private.id_capture_status(p_eid bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE e public.evacuees%rowtype; c scansafe_private.registration_id_captures%rowtype; m public.scansafe_account_media%rowtype; front_exists boolean; back_exists boolean; dual boolean; ready boolean; mode text;
BEGIN
 SELECT * INTO e FROM public.evacuees WHERE evacuee_id=p_eid;
 IF NOT FOUND THEN RETURN jsonb_build_object('id_capture_mode','missing','id_capture_ready',false,'id_capture_requires_back',false,'valid_id_back',NULL); END IF;
 SELECT * INTO c FROM scansafe_private.registration_id_captures WHERE evacuee_id=p_eid AND owner_id=e.auth_user_id;
 SELECT * INTO m FROM public.scansafe_account_media WHERE evacuee_id=p_eid AND owner_id=e.auth_user_id AND kind='valid-id';
 front_exists:=m.object_path IS NOT NULL AND EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='scansafe-account-media' AND o.name=m.object_path);
 dual:=e.valid_id_type IS DISTINCT FROM 'Passport';
 IF c.evacuee_id IS NOT NULL THEN
  mode:='separate';
  back_exists:=c.back_path IS NOT NULL AND EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='scansafe-account-media' AND o.name=c.back_path);
  ready:=front_exists AND c.front_path=m.object_path AND c.id_type=e.valid_id_type AND (CASE WHEN dual THEN back_exists ELSE c.back_path IS NULL END);
 ELSE
  mode:=CASE WHEN front_exists THEN 'legacy' ELSE 'missing' END;
  ready:=front_exists AND NOT e.id_capture_required;
  dual:=dual AND e.id_capture_required;
 END IF;
 RETURN jsonb_build_object('id_capture_mode',mode,'id_capture_ready',coalesce(ready,false),'id_capture_requires_back',dual,'id_capture_saved_at',c.captured_at,'valid_id_back',CASE WHEN back_exists THEN jsonb_build_object('path',c.back_path,'uploaded_at',c.captured_at) ELSE NULL END);
END $$;

CREATE OR REPLACE FUNCTION public.get_my_scansafe_media()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_uid uuid:=auth.uid(); v_eid bigint;
begin
  if v_uid is null then raise exception using errcode='42501',message='Sign in to view your account images'; end if;
  select e.evacuee_id into v_eid from public.evacuees e
    where e.auth_user_id=v_uid order by e.evacuee_id desc limit 1;
  return jsonb_build_object('owner_id',v_uid,'evacuee_id',v_eid,
    'profile_photo',(select jsonb_build_object('path',m.object_path,'content_type',m.content_type,
      'byte_size',m.byte_size,'uploaded_at',m.uploaded_at) from public.scansafe_account_media m
      where m.owner_id=v_uid and m.evacuee_id=v_eid and m.kind='profile'),
    'valid_id',(select jsonb_build_object('path',m.object_path,'content_type',m.content_type,
      'byte_size',m.byte_size,'uploaded_at',m.uploaded_at) from public.scansafe_account_media m
      where m.owner_id=v_uid and m.evacuee_id=v_eid and m.kind='valid-id'))||scansafe_private.id_capture_status(v_eid);
end;
$function$;
CREATE OR REPLACE FUNCTION public.get_scansafe_registration_details(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_e public.evacuees%rowtype;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required to review registration images';
  end if;
  select e.* into v_e from public.evacuees e where e.evacuee_id=p_evacuee_id;
  if not found then raise exception 'Registration not found'; end if;
  return jsonb_build_object('evacuee',to_jsonb(v_e),
    'group',(select to_jsonb(g) from public.evacuee_groups g where g.group_id=v_e.group_id),
    'needs',coalesce((select jsonb_agg(to_jsonb(n)) from public.evacuee_needs n where n.evacuee_id=p_evacuee_id),'[]'::jsonb),
    'profile_photo',(select jsonb_build_object('path',m.object_path,'uploaded_at',m.uploaded_at)
      from public.scansafe_account_media m where m.evacuee_id=p_evacuee_id and m.owner_id=v_e.auth_user_id and m.kind='profile'),
    'valid_id',(select jsonb_build_object('path',m.object_path,'uploaded_at',m.uploaded_at)
      from public.scansafe_account_media m where m.evacuee_id=p_evacuee_id and m.owner_id=v_e.auth_user_id and m.kind='valid-id'))||scansafe_private.id_capture_status(p_evacuee_id);
end;
$function$;
CREATE OR REPLACE FUNCTION scansafe_private.registration_review_packet(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; d jsonb; h jsonb; duplicates integer; media_ok boolean; roster_ok boolean; token text; last_review jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 select * into e from public.evacuees where evacuee_id=p_evacuee_id;
 if not found then raise exception using errcode='P0002',message='Registration not found'; end if;
 d:=public.get_scansafe_registration_details(p_evacuee_id);
 if e.group_id is not null and exists(select 1 from public.evacuee_groups g where g.group_id=e.group_id and g.group_size=e.group_size) then
  h:=scansafe_private.read_household(p_evacuee_id);
 end if;
 roster_ok:=coalesce(h->>'status'='reported' and (h->>'declared_size')::integer=e.group_size and jsonb_array_length(h->'members')=e.group_size,false);
 media_ok:=coalesce((d->>'id_capture_ready')::boolean,false);
 select count(*) into duplicates from public.evacuees x where x.evacuee_id<>e.evacuee_id and lower(btrim(x.valid_id_type))=lower(btrim(e.valid_id_type)) and nullif(regexp_replace(coalesce(e.valid_id_number,''),'[^A-Za-z0-9]','','g'),'') is not null and upper(regexp_replace(coalesce(x.valid_id_number,''),'[^A-Za-z0-9]','','g'))=upper(regexp_replace(coalesce(e.valid_id_number,''),'[^A-Za-z0-9]','','g'));
 token:=md5(jsonb_build_object('registration',d->'evacuee','group',d->'group','roster',h-'viewer_id','media',d->'valid_id','back',d->'valid_id_back','capture_mode',d->'id_capture_mode','capture_saved_at',d->'id_capture_saved_at','media_exists',media_ok,'duplicates',duplicates)::text);
 select jsonb_build_object('reviewed_at',v.reviewed_at,'registration_revision',v.registration_revision,'roster_revision',v.roster_revision) into last_review from scansafe_private.registration_verifications v where v.evacuee_id=p_evacuee_id order by v.verification_id desc limit 1;
 return jsonb_build_object('viewer_id',auth.uid(),'evacuee_id',e.evacuee_id,'review',d,'household',h,'review_token',token,'required',e.registration_require_roster,'roster_ready',roster_ok,'id_ready',media_ok,'duplicate_count',duplicates,'last_verification',last_review);
end $function$;
CREATE OR REPLACE FUNCTION public.save_scansafe_account_media(p_kind text, p_path text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid:=auth.uid(); v_eid bigint; v_meta jsonb; v_type text; v_size bigint; v_previous text;
begin
  if v_uid is null or not exists(select 1 from public.profiles p where p.id=v_uid and p.role='evacuee') then
    raise exception using errcode='42501',message='An authenticated evacuee account is required to upload images';
  end if;
  if p_kind is null or p_kind not in ('profile','valid-id') or p_path is null
    or p_path !~ ('^'||v_uid::text||'/'||p_kind||'/[0-9a-fA-F-]{36}\.(jpg|png|webp)$') then
    raise exception using errcode='42501',message='The image path does not belong to your account';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('scansafe-media:'||v_uid::text||':'||p_kind,0));
  select e.evacuee_id into v_eid from public.evacuees e where e.auth_user_id=v_uid
    order by e.evacuee_id desc limit 1 for update;
  if not found then raise exception 'Complete your registration before uploading account images'; end if;
  if p_kind='valid-id' and (exists(select 1 from public.evacuees where evacuee_id=v_eid and id_capture_required) or exists(select 1 from scansafe_private.registration_id_captures where evacuee_id=v_eid)) then raise exception 'Capture and save the required ID sides together'; end if;
  select o.metadata into v_meta from storage.objects o
    where o.bucket_id='scansafe-account-media' and o.name=p_path for share;
  if not found then raise exception 'The image has not finished uploading. Try again'; end if;
  v_type:=lower(coalesce(v_meta->>'mimetype',''));
  if coalesce(v_meta->>'size','') !~ '^[0-9]+$' then raise exception 'The uploaded image size is invalid'; end if;
  v_size:=(v_meta->>'size')::bigint;
  if v_type not in ('image/jpeg','image/png','image/webp') or v_size not between 1 and 2097152
     or (v_type='image/jpeg' and p_path !~ '\.jpg$')
     or (v_type='image/png' and p_path !~ '\.png$')
     or (v_type='image/webp' and p_path !~ '\.webp$') then
    raise exception 'Upload a JPG, PNG or WebP image up to 2 MB';
  end if;
  select m.object_path into v_previous from public.scansafe_account_media m where m.owner_id=v_uid and m.kind=p_kind;
  insert into public.scansafe_account_media(owner_id,kind,evacuee_id,object_path,content_type,byte_size)
    values(v_uid,p_kind,v_eid,p_path,v_type,v_size)
  on conflict(owner_id,kind) do update set evacuee_id=excluded.evacuee_id,object_path=excluded.object_path,
    content_type=excluded.content_type,byte_size=excluded.byte_size,uploaded_at=now();
  perform public.log_scansafe_audit('account_image_uploaded','evacuee',v_eid::text,jsonb_build_object('kind',p_kind));
  return public.get_my_scansafe_media()||jsonb_build_object('previous_path',v_previous);
end;
$function$;
CREATE OR REPLACE FUNCTION public.scansafe_can_access_account_media(p_path text, p_action text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_uid uuid:=auth.uid(); v_own boolean;
begin
  if v_uid is null then return false; end if;
  v_own:=p_path ~ ('^'||v_uid::text||'/(profile|valid-id)/[0-9a-fA-F-]{36}\.(jpg|png|webp)$')
    and exists(select 1 from public.profiles p where p.id=v_uid and p.role='evacuee')
    and exists(select 1 from public.evacuees e where e.auth_user_id=v_uid);
  if p_action='insert' then return v_own; end if;
  if p_action='delete' then
    return v_own and not exists(select 1 from public.scansafe_account_media m where m.object_path=p_path) and not exists(select 1 from scansafe_private.registration_id_captures c where p_path in (c.front_path,c.back_path));
  end if;
  if p_action='select' then
    return v_own or (coalesce(public.is_staff(),false)
      and (exists(select 1 from public.scansafe_account_media m where m.object_path=p_path) or exists(select 1 from scansafe_private.registration_id_captures c where p_path in (c.front_path,c.back_path))));
  end if;
  return false;
end;
$function$;

CREATE FUNCTION scansafe_private.save_id_capture(p_id_type text,p_front_path text,p_back_path text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); e public.evacuees%rowtype; dual boolean; front_meta jsonb; back_meta jsonb; path text; meta jsonb; mime text; size bigint;
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee account required'; END IF;
 dual:=scansafe_private.id_requires_back(p_id_type);
 IF p_front_path IS NULL OR (dual AND p_back_path IS NULL) OR (NOT dual AND p_back_path IS NOT NULL) OR p_back_path=p_front_path THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Capture the required distinct ID sides'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scansafe-media:'||u::text||':valid-id',0));
 SELECT * INTO e FROM public.evacuees WHERE auth_user_id=u ORDER BY evacuee_id DESC LIMIT 1 FOR UPDATE;
 IF NOT FOUND OR e.approval_status NOT IN ('pending','rejected') THEN RAISE EXCEPTION 'ID capture is available for pending or rejected registrations only'; END IF;
 IF e.approval_status='pending' AND p_id_type IS DISTINCT FROM e.valid_id_type THEN RAISE EXCEPTION 'ID type must match the submitted registration'; END IF;
 FOREACH path IN ARRAY ARRAY[p_front_path,p_back_path] LOOP
  IF path IS NULL THEN CONTINUE; END IF;
  IF path !~ ('^'||u::text||'/valid-id/[0-9a-fA-F-]{36}\.(jpg|png|webp)$') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='ID image must belong to your account'; END IF;
  SELECT o.metadata INTO meta FROM storage.objects o WHERE o.bucket_id='scansafe-account-media' AND o.name=path FOR SHARE;
  IF NOT FOUND OR coalesce(meta->>'size','') !~ '^[0-9]+$' THEN RAISE EXCEPTION 'Required ID image has not finished uploading'; END IF;
  mime:=lower(coalesce(meta->>'mimetype',''));size:=(meta->>'size')::bigint;
  IF mime NOT IN ('image/jpeg','image/png','image/webp') OR size NOT BETWEEN 1 AND 2097152 OR (mime='image/jpeg' AND path !~ '\.jpg$') OR (mime='image/png' AND path !~ '\.png$') OR (mime='image/webp' AND path !~ '\.webp$') THEN RAISE EXCEPTION 'Each side must be a JPG, PNG or WebP image up to 2 MB'; END IF;
  IF path=p_front_path THEN front_meta:=meta; ELSE back_meta:=meta; END IF;
 END LOOP;
 IF dual AND nullif(front_meta->>'eTag','') IS NOT NULL AND front_meta->>'eTag'=back_meta->>'eTag' THEN RAISE EXCEPTION 'Identical image content cannot be used for both sides'; END IF;
 INSERT INTO public.scansafe_account_media(owner_id,kind,evacuee_id,object_path,content_type,byte_size)
 VALUES(u,'valid-id',e.evacuee_id,p_front_path,lower(front_meta->>'mimetype'),(front_meta->>'size')::bigint)
 ON CONFLICT(owner_id,kind) DO UPDATE SET evacuee_id=excluded.evacuee_id,object_path=excluded.object_path,content_type=excluded.content_type,byte_size=excluded.byte_size,uploaded_at=now();
 INSERT INTO scansafe_private.registration_id_captures(evacuee_id,owner_id,id_type,front_path,back_path)
 VALUES(e.evacuee_id,u,p_id_type,p_front_path,p_back_path)
 ON CONFLICT(evacuee_id) DO UPDATE SET owner_id=excluded.owner_id,id_type=excluded.id_type,front_path=excluded.front_path,back_path=excluded.back_path,captured_at=now();
 PERFORM public.log_scansafe_audit('account_image_uploaded','evacuee',e.evacuee_id::text,jsonb_build_object('kind','valid-id-separate','side_count',CASE WHEN dual THEN 2 ELSE 1 END));
 RETURN public.get_my_scansafe_media()||jsonb_build_object('valid_id_back',CASE WHEN dual THEN jsonb_build_object('path',p_back_path,'uploaded_at',now()) ELSE NULL END);
END $$;
CREATE FUNCTION public.save_scansafe_id_capture(p_id_type text,p_front_path text,p_back_path text) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.save_id_capture(p_id_type,p_front_path,p_back_path) $$;
CREATE FUNCTION scansafe_private.guard_required_id_capture() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE c scansafe_private.registration_id_captures%rowtype; required boolean; dual boolean;
BEGIN
 IF NEW.approval_status IS NOT DISTINCT FROM OLD.approval_status OR NEW.approval_status NOT IN ('approved','pending') THEN RETURN NEW; END IF;
 SELECT * INTO c FROM scansafe_private.registration_id_captures WHERE evacuee_id=NEW.evacuee_id AND owner_id=NEW.auth_user_id;
 required:=NEW.id_capture_required OR c.evacuee_id IS NOT NULL;
 IF NOT required THEN RETURN NEW; END IF;
 dual:=scansafe_private.id_requires_back(NEW.valid_id_type);
 IF c.evacuee_id IS NULL OR c.id_type IS DISTINCT FROM NEW.valid_id_type OR (dual AND c.back_path IS NULL) OR (NOT dual AND c.back_path IS NOT NULL) OR NOT EXISTS(SELECT 1 FROM public.scansafe_account_media m JOIN storage.objects o ON o.bucket_id='scansafe-account-media' AND o.name=m.object_path WHERE m.evacuee_id=NEW.evacuee_id AND m.owner_id=NEW.auth_user_id AND m.kind='valid-id' AND m.object_path=c.front_path) OR (dual AND NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='scansafe-account-media' AND o.name=c.back_path)) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='All required ID images must be recorded before approval or resubmission'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER ac_scansafe_require_separate_id BEFORE UPDATE OF approval_status ON public.evacuees FOR EACH ROW EXECUTE FUNCTION scansafe_private.guard_required_id_capture();
REVOKE ALL ON FUNCTION scansafe_private.id_requires_back(text),scansafe_private.id_capture_status(bigint),scansafe_private.save_id_capture(text,text,text),public.save_scansafe_id_capture(text,text,text),scansafe_private.guard_required_id_capture() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.save_id_capture(text,text,text),public.save_scansafe_id_capture(text,text,text) TO authenticated;
COMMIT;
