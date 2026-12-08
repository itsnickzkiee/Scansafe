-- Phase 2B: review the exact registration, roster and private ID version.
create table scansafe_private.registration_verifications(
 verification_id bigint generated always as identity primary key,
 evacuee_id bigint not null references public.evacuees(evacuee_id),
 reviewer_id uuid not null,
 reviewed_at timestamptz not null default now(),
 review_token text not null,
 roster_revision integer,
 registration_revision integer,
 transaction_id bigint not null,
 checks jsonb not null
);
alter table scansafe_private.registration_verifications enable row level security;
revoke all on scansafe_private.registration_verifications from public,anon,authenticated;

create function scansafe_private.registration_review_packet(p_evacuee_id bigint)
returns jsonb language plpgsql stable security definer set search_path='' as $$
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
 media_ok:=exists(select 1 from public.scansafe_account_media m join storage.objects o on o.bucket_id='scansafe-account-media' and o.name=m.object_path where m.evacuee_id=e.evacuee_id and m.owner_id=e.auth_user_id and m.kind='valid-id');
 select count(*) into duplicates from public.evacuees x where x.evacuee_id<>e.evacuee_id and lower(btrim(x.valid_id_type))=lower(btrim(e.valid_id_type)) and nullif(regexp_replace(coalesce(e.valid_id_number,''),'[^A-Za-z0-9]','','g'),'') is not null and upper(regexp_replace(coalesce(x.valid_id_number,''),'[^A-Za-z0-9]','','g'))=upper(regexp_replace(coalesce(e.valid_id_number,''),'[^A-Za-z0-9]','','g'));
 token:=md5(jsonb_build_object('registration',d->'evacuee','group',d->'group','roster',h-'viewer_id','media',d->'valid_id','media_exists',media_ok,'duplicates',duplicates)::text);
 select jsonb_build_object('reviewed_at',v.reviewed_at,'registration_revision',v.registration_revision,'roster_revision',v.roster_revision) into last_review from scansafe_private.registration_verifications v where v.evacuee_id=p_evacuee_id order by v.verification_id desc limit 1;
 return jsonb_build_object('viewer_id',auth.uid(),'evacuee_id',e.evacuee_id,'review',d,'household',h,'review_token',token,'required',e.registration_require_roster,'roster_ready',roster_ok,'id_ready',media_ok,'duplicate_count',duplicates,'last_verification',last_review);
end $$;
revoke all on function scansafe_private.registration_review_packet(bigint) from public,anon,authenticated;
grant execute on function scansafe_private.registration_review_packet(bigint) to authenticated;
create function public.get_scansafe_registration_verification(p_evacuee_id bigint) returns jsonb language sql stable security invoker set search_path='' as $$ select scansafe_private.registration_review_packet(p_evacuee_id); $$;
revoke all on function public.get_scansafe_registration_verification(bigint) from public,anon,authenticated;
grant execute on function public.get_scansafe_registration_verification(bigint) to authenticated;

create function scansafe_private.verify_registration_decision(p_evacuee_id bigint,p_review_token text,p_action text,p_checks jsonb,p_issues text[],p_note text)
returns jsonb language plpgsql security definer set search_path='' as $$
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
  insert into scansafe_private.registration_verifications(evacuee_id,reviewer_id,review_token,roster_revision,registration_revision,transaction_id,checks)
  values(e.evacuee_id,auth.uid(),p_review_token,(packet->'household'->>'revision')::integer,e.registration_revision,txid_current(),p_checks);
  code:=public.approve_evacuee_registration(p_evacuee_id);
  if nullif(btrim(code),'') is null then raise exception 'Barcode issuance not confirmed'; end if;
  return jsonb_build_object('approved',true,'evacuee_id',p_evacuee_id,'barcode_issued',true);
 else raise exception using errcode='22023',message='Invalid review action'; end if;
end $$;
revoke all on function scansafe_private.verify_registration_decision(bigint,text,text,jsonb,text[],text) from public,anon,authenticated;
grant execute on function scansafe_private.verify_registration_decision(bigint,text,text,jsonb,text[],text) to authenticated;
create function public.decide_scansafe_registration_v3(p_evacuee_id bigint,p_review_token text,p_action text,p_checks jsonb,p_issues text[],p_note text) returns jsonb language sql security invoker set search_path='' as $$ select scansafe_private.verify_registration_decision(p_evacuee_id,p_review_token,p_action,p_checks,p_issues,p_note); $$;
revoke all on function public.decide_scansafe_registration_v3(bigint,text,text,jsonb,text[],text) from public,anon,authenticated;
grant execute on function public.decide_scansafe_registration_v3(bigint,text,text,jsonb,text[],text) to authenticated;
create function scansafe_private.require_registration_verification() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.registration_require_roster and new.approval_status='approved' and old.approval_status is distinct from 'approved' then
  if not exists(select 1 from scansafe_private.registration_verifications v where v.evacuee_id=new.evacuee_id and v.reviewer_id=auth.uid() and v.transaction_id=txid_current()) then raise exception using errcode='42501',message='Complete the administrator verification checklist before approval'; end if;
 end if;
 return new;
end $$;
revoke all on function scansafe_private.require_registration_verification() from public,anon,authenticated;
create trigger ab_scansafe_require_registration_verification before update of approval_status on public.evacuees for each row execute function scansafe_private.require_registration_verification();
notify pgrst,'reload schema';
