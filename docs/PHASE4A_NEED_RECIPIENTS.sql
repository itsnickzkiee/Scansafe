-- Phase 4A: request-level recipient, preserving all legacy requests and lifecycle.
alter table public.need_requests
 add column recipient_scope text not null default 'legacy_group',
 add column recipient_person_id uuid references scansafe_private.verified_household_members(person_id),
 add column recipient_name text,
 add column recipient_relationship text,
 add constraint scansafe_need_recipient_shape check(
  (recipient_scope in ('legacy_group','household') and recipient_person_id is null and recipient_name is null and recipient_relationship is null)
  or (recipient_scope='member' and recipient_person_id is not null and recipient_name is not null and recipient_relationship is not null)
 );
create index scansafe_need_recipient_idx on public.need_requests(group_id,recipient_person_id,status);
-- Clone the existing canonical submit implementation, modifying only recipient and overlap rules.
do $$
declare d text; before_text text; after_text text;
begin
 select replace(pg_get_functiondef('public.scansafe_ops_submit_base(jsonb,text,text,uuid)'::regprocedure),chr(13),'') into d;
 before_text:='FUNCTION public.scansafe_ops_submit_base(p_items jsonb, p_notes text, p_priority text, p_client_token uuid)';
 after_text:='FUNCTION scansafe_private.submit_need_recipient(p_items jsonb, p_notes text, p_priority text, p_client_token uuid, p_recipient_scope text, p_recipient_person_id uuid)';
 if strpos(d,before_text)=0 then raise exception 'Existing submit signature differs';end if;
 d:=replace(d,before_text,after_text);
 before_text:='  v_payload jsonb;';
 after_text:=before_text||chr(10)||'  v_recipient jsonb; v_roster jsonb; v_recipient_name text; v_recipient_relationship text;';
 if strpos(d,before_text)=0 then raise exception 'Declaration marker missing';end if;
 d:=replace(d,before_text,after_text);
 before_text:='  if p_client_token is null then';
 after_text:='  if p_recipient_scope is null or p_recipient_scope not in (''household'',''member'') or (p_recipient_scope=''member'') is distinct from (p_recipient_person_id is not null) then raise exception using errcode=''22023'',message=''Select a valid request recipient'';end if;'||chr(10)||before_text;
 if strpos(d,before_text)=0 then raise exception 'Validation marker missing';end if;
 d:=replace(d,before_text,after_text);
 before_text:='v_payload:=jsonb_build_object(''items'',v_items,''notes'',v_notes,''priority'',v_priority);';
 after_text:='v_payload:=jsonb_build_object(''items'',v_items,''notes'',v_notes,''priority'',v_priority,''recipient_scope'',p_recipient_scope,''recipient_person_id'',p_recipient_person_id);';
 if strpos(d,before_text)=0 then raise exception 'Retry payload marker missing';end if;
 d:=replace(d,before_text,after_text);
 before_text:='  select a.* into v_assignment';
 after_text:='  if p_recipient_scope=''member'' then
    v_roster:=scansafe_private.read_verified_members(null);
    if v_roster->>''state'' is distinct from ''verified'' or (v_roster->>''evacuee_id'')::bigint is distinct from v_evacuee.evacuee_id or (v_roster->>''group_id'')::bigint is distinct from v_group_id then raise exception using errcode=''22023'',message=''Current verified household roster required for individual assistance'';end if;
    select m into v_recipient from jsonb_array_elements(v_roster->''members'') m where m->>''person_id''=p_recipient_person_id::text;
    if v_recipient is null then raise exception using errcode=''42501'',message=''Recipient is not a verified member of your household'';end if;
    v_recipient_name:=v_recipient->>''full_name''; v_recipient_relationship:=v_recipient->>''relationship'';
  end if;'||chr(10)||before_text;
 if strpos(d,before_text)=0 then raise exception 'Assignment lookup marker missing';end if;
 d:=replace(d,before_text,after_text);
 before_text:='and (i.category||'':''||i.normalized_item)=any(v_keys)) then';
 after_text:='and (p_recipient_scope=''household'' or r.recipient_scope in (''legacy_group'',''household'') or r.recipient_person_id=p_recipient_person_id) and (i.category||'':''||i.normalized_item)=any(v_keys)) then';
 if strpos(d,before_text)=0 then raise exception 'Duplicate check marker missing';end if;
 d:=replace(d,before_text,after_text);
 d:=replace(d,'Your group already has an active request for one or more of these items.','An overlapping household or individual request already exists for one or more of these items.');
 before_text:='full_name,group_size,space_code,space_name,shelter_name,notes,priority,client_token,submit_payload)';
 after_text:='full_name,group_size,space_code,space_name,shelter_name,notes,priority,client_token,submit_payload,recipient_scope,recipient_person_id,recipient_name,recipient_relationship)';
 if strpos(d,before_text)=0 then raise exception 'Insert columns marker missing';end if;
 d:=replace(d,before_text,after_text);
 before_text:='v_notes,v_priority,p_client_token,v_payload) returning request_id';
 after_text:='v_notes,v_priority,p_client_token,v_payload,p_recipient_scope,p_recipient_person_id,v_recipient_name,v_recipient_relationship) returning request_id';
 if strpos(d,before_text)=0 then raise exception 'Insert values marker missing';end if;
 d:=replace(d,before_text,after_text);
 before_text:='''item_count'',jsonb_array_length(v_items)))';
 after_text:='''item_count'',jsonb_array_length(v_items),''recipient_scope'',p_recipient_scope,''recipient_person_id'',p_recipient_person_id))';
 if strpos(d,before_text)=0 then raise exception 'Audit marker missing';end if;
 d:=replace(d,before_text,after_text);
 -- Existing SQL body uses fully-qualified tables/functions; explicit pg_catalog search path.
 d:=replace(d,'SET search_path TO ''pg_catalog'', ''public''','SET search_path TO ''''');
 execute d;
end$$;
revoke all on function scansafe_private.submit_need_recipient(jsonb,text,text,uuid,text,uuid) from public,anon,authenticated;
-- Operation lock must protect both entrypoints, including direct private invocation.
create function scansafe_private.submit_need_recipient_locked(p_items jsonb,p_notes text,p_priority text,p_client_token uuid,p_recipient_scope text,p_recipient_person_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and role='evacuee') then raise exception using errcode='42501',message='An authenticated evacuee account is required';end if;
 perform pg_advisory_xact_lock_shared(1363433499::bigint);
 return scansafe_private.submit_need_recipient(p_items,p_notes,p_priority,p_client_token,p_recipient_scope,p_recipient_person_id);
end$$;
revoke all on function scansafe_private.submit_need_recipient_locked(jsonb,text,text,uuid,text,uuid) from public,anon,authenticated;
grant execute on function scansafe_private.submit_need_recipient_locked(jsonb,text,text,uuid,text,uuid) to authenticated;
create function public.submit_scansafe_need_request_v2(p_items jsonb,p_notes text,p_priority text,p_client_token uuid,p_recipient_scope text,p_recipient_person_id uuid default null)
returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.submit_need_recipient_locked(p_items,p_notes,p_priority,p_client_token,p_recipient_scope,p_recipient_person_id)$$;
revoke all on function public.submit_scansafe_need_request_v2(jsonb,text,text,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.submit_scansafe_need_request_v2(jsonb,text,text,uuid,text,uuid) to authenticated;
notify pgrst,'reload schema';
