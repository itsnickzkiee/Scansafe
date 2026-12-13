-- Phase 4/5 candidate; apply after DOB and separate-ID candidates.
BEGIN;
CREATE FUNCTION scansafe_private.identity_number_valid(p_type text,p_number text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT coalesce(CASE
 WHEN p_type='National ID' THEN btrim(p_number) ~ '^([0-9]{16}|[0-9]{4}([ -][0-9]{4}){3})$'
 WHEN p_type IN ('Barangay ID','Voter''s ID','Driver''s License','School ID','Senior Citizen ID','PWD ID','Passport','Other Government ID')
 THEN length(btrim(p_number)) BETWEEN 2 AND 40 AND btrim(p_number) ~ '^[A-Za-z0-9]+([ /-][A-Za-z0-9]+)*$' AND btrim(p_number) ~ '[0-9]'
 ELSE false END,false)
$$;
CREATE FUNCTION scansafe_private.guard_identity_number() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF TG_OP='INSERT' OR (NEW.valid_id_type,NEW.valid_id_number) IS DISTINCT FROM (OLD.valid_id_type,OLD.valid_id_number) THEN
  IF NOT scansafe_private.identity_number_valid(NEW.valid_id_type,NEW.valid_id_number) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Check the printed ID number format'; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER aa_scansafe_strict_identity_number BEFORE INSERT OR UPDATE OF valid_id_type,valid_id_number ON public.evacuees FOR EACH ROW EXECUTE FUNCTION scansafe_private.guard_identity_number();
-- The established registration_guard retains its per-ID transaction lock and exact duplicate rejection.
-- This secondary match is a count, not a unique identity decision. No public duplicate-search API.
CREATE FUNCTION scansafe_private.possible_representative_matches(p_eid bigint,p_name text,p_dob date) RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT count(*)::integer FROM public.evacuees x
 WHERE p_dob IS NOT NULL AND nullif(btrim(p_name),'') IS NOT NULL AND x.evacuee_id<>p_eid AND x.birth_date=p_dob
 AND lower(regexp_replace(btrim(x.full_name),'[[:space:]]+',' ','g'))=lower(regexp_replace(btrim(p_name),'[[:space:]]+',' ','g'))
$$;
CREATE OR REPLACE FUNCTION scansafe_private.registration_review_packet(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; d jsonb; h jsonb; duplicates integer; possible_identity_count integer; format_ok boolean; media_ok boolean; roster_ok boolean; token text; last_review jsonb;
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
 possible_identity_count:=scansafe_private.possible_representative_matches(e.evacuee_id,e.full_name,e.birth_date);
 format_ok:=scansafe_private.identity_number_valid(e.valid_id_type,e.valid_id_number);
 token:=md5(jsonb_build_object('registration',d->'evacuee','group',d->'group','roster',h-'viewer_id','media',d->'valid_id','back',d->'valid_id_back','capture_mode',d->'id_capture_mode','capture_saved_at',d->'id_capture_saved_at','media_exists',media_ok,'duplicates',duplicates,'possible_identity_count',possible_identity_count,'format_ok',format_ok)::text);
 select jsonb_build_object('reviewed_at',v.reviewed_at,'registration_revision',v.registration_revision,'roster_revision',v.roster_revision) into last_review from scansafe_private.registration_verifications v where v.evacuee_id=p_evacuee_id order by v.verification_id desc limit 1;
 return jsonb_build_object('viewer_id',auth.uid(),'evacuee_id',e.evacuee_id,'review',d,'household',h,'review_token',token,'required',e.registration_require_roster,'roster_ready',roster_ok,'id_ready',media_ok,'duplicate_count',duplicates,'possible_identity_count',possible_identity_count,'id_number_format_valid',format_ok,'last_verification',last_review);
end $function$;
CREATE OR REPLACE FUNCTION scansafe_private.verify_registration_decision(p_evacuee_id bigint, p_review_token text, p_action text, p_checks jsonb, p_issues text[], p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; packet jsonb; code text;
begin
 if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin') then raise exception using errcode='42501',message='Administrator review required'; end if;
 select * into e from public.evacuees where evacuee_id=p_evacuee_id for update;
 if not found or e.approval_status is distinct from 'pending' then raise exception using errcode='40001',message='Registration is no longer pending'; end if;
 packet:=scansafe_private.registration_review_packet(p_evacuee_id);
 if packet->>'review_token' is distinct from p_review_token then raise exception using errcode='40001',message='Registration, household or ID changed; reopen the review'; end if;
 if p_action='reject' then
  if coalesce(cardinality(p_issues),0)=0 or exists(select 1 from unnest(p_issues) i where i is null or i not in ('invalid_id','id_unreadable','id_mismatch','missing_information','address_verification','other')) or length(coalesce(p_note,''))>1000 or ('other'=any(p_issues) and nullif(btrim(p_note),'') is null) then raise exception using errcode='22023',message='Provide valid correction reasons'; end if;
  return public.reject_evacuee_registration_v2(p_evacuee_id,p_issues,p_note);
 elsif p_action='approve' then
  if p_checks is null or not (p_checks @> '{"identity":true,"address":true,"household":true,"assistance":true}'::jsonb) then raise exception using errcode='22023',message='Complete the review checklist'; end if;
  if not coalesce((packet->>'roster_ready')::boolean,false) or not coalesce((packet->>'id_ready')::boolean,false) then raise exception using errcode='22023',message='Household roster and private ID are required'; end if;
  if (packet->>'duplicate_count')::integer<>0 then raise exception using errcode='23505',message='Possible duplicate ID requires authorized review'; end if;
  IF e.id_capture_required AND NOT coalesce((packet->>'id_number_format_valid')::boolean,false) THEN RAISE EXCEPTION 'Correct the printed ID number before approval'; END IF;
  IF coalesce((packet->>'possible_identity_count')::integer,0)>0 AND (NOT coalesce(p_checks @> '{"possible_identity_reviewed":true}'::jsonb,false) OR length(btrim(coalesce(p_checks->>'possible_identity_reason',''))) NOT BETWEEN 1 AND 500) THEN RAISE EXCEPTION 'Possible matching identity requires a documented administrator review'; END IF;
  insert into scansafe_private.registration_verifications(evacuee_id,reviewer_id,review_token,roster_revision,registration_revision,transaction_id,checks)
  values(e.evacuee_id,auth.uid(),p_review_token,(packet->'household'->>'revision')::integer,e.registration_revision,txid_current(),p_checks);
  code:=public.approve_evacuee_registration(p_evacuee_id);
  if nullif(btrim(code),'') is null then raise exception 'Barcode issuance not confirmed'; end if;
  return jsonb_build_object('approved',true,'evacuee_id',p_evacuee_id,'barcode_issued',true);
 else raise exception using errcode='22023',message='Invalid review action'; end if;
end $function$;
REVOKE ALL ON FUNCTION scansafe_private.identity_number_valid(text,text),scansafe_private.guard_identity_number(),scansafe_private.possible_representative_matches(bigint,text,date) FROM PUBLIC,anon,authenticated;
COMMIT;
