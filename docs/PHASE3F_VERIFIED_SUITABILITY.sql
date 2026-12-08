-- Phase 3F: verified household suitability; preserve existing GBEAA ranking.
create function scansafe_private.group_suitability(p_group_id bigint) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare required boolean; roster_state text; needs_access boolean; categories jsonb; size_count integer;
 pattern text:='(wheelchair|mobility|accessible|accessibility|pwd|disab|kapansanan|may kapansanan|hirap (maglakad|lumakad|sa paglakad)|saklay|upuan na may gulong|hindi makalakad)';
begin
 select group_size into size_count from public.evacuee_groups where group_id=p_group_id;
 if size_count is null or size_count<1 then raise exception 'Valid group required';end if;
 select exists(select 1 from public.evacuees where group_id=p_group_id and registration_require_roster) or exists(select 1 from scansafe_private.verified_household_members where group_id=p_group_id) into required;
 if required then
  if (select count(*) from public.evacuees where group_id=p_group_id and approval_status='approved')=1 and
   (select count(*) from scansafe_private.verified_household_members x join public.evacuees e on e.evacuee_id=x.evacuee_id
     join scansafe_private.household_roster_submissions s on s.submission_id=x.source_submission_id
     where x.group_id=p_group_id and e.group_id=p_group_id and e.approval_status='approved' and e.group_size=size_count and s.group_id=p_group_id and s.declared_size=size_count
       and s.revision=(select max(t.revision) from scansafe_private.household_roster_submissions t where t.evacuee_id=e.evacuee_id))=size_count
  then roster_state:='verified';else roster_state:='reconciliation_required';end if;
 else roster_state:='legacy';end if;
 select exists(select 1 from public.evacuees e where e.group_id=p_group_id and (coalesce(e.accessibility_required,false) or lower(coalesce(e.needs_summary,'')) ~ pattern or exists(select 1 from public.evacuee_needs n where n.evacuee_id=e.evacuee_id and lower(coalesce(n.need_type,'')||' '||coalesce(n.description,'')) ~ pattern)))
 or exists(select 1 from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id where x.group_id=p_group_id and ('mobility'=any(m.assistance_categories) or lower(m.assistance_notes) ~ pattern)) into needs_access;
 select coalesce(jsonb_object_agg(c.category,c.n),'{}'::jsonb) into categories from (
  select category,count(distinct x.person_id) n from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id cross join lateral unnest(m.assistance_categories) category
  where x.group_id=p_group_id group by category
 ) c;
 return jsonb_build_object('group_id',p_group_id,'roster_state',roster_state,'requires_accessibility',needs_access,'assistance_counts',categories);
end$$;
revoke all on function scansafe_private.group_suitability(bigint) from public,anon,authenticated;
create function scansafe_private.staff_group_suitability(p_group_id bigint) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return scansafe_private.group_suitability(p_group_id)||jsonb_build_object('viewer_id',auth.uid());
end$$;
revoke all on function scansafe_private.staff_group_suitability(bigint) from public,anon,authenticated;
grant execute on function scansafe_private.staff_group_suitability(bigint) to authenticated;
create function public.get_scansafe_group_suitability(p_group_id bigint) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.staff_group_suitability(p_group_id)$$;
revoke all on function public.get_scansafe_group_suitability(bigint) from public,anon,authenticated;
grant execute on function public.get_scansafe_group_suitability(bigint) to authenticated;

-- Extend only the eligibility predicate; leave ranking, capacity arithmetic and audit intact.
do $$
declare d text; a int; z int; old_text text; new_text text;
begin
 select replace(pg_get_functiondef('public.scansafe_ops_gbeaa_base(bigint)'::regprocedure),chr(13),'') into d;
 a:=strpos(d,'  select coalesce(bool_or(e.accessibility_required)');
 z:=strpos(d,'  select s.* into v_space');
 if a<1 or z<=a or strpos(substring(d from a for z-a),'into v_needs_access')=0 then raise exception 'GBEAA base changed; migration aborted';end if;
 d:=substring(d from 1 for a-1)||'  if scansafe_private.group_suitability(p_group_id)->>''roster_state''=''reconciliation_required'' then raise exception using errcode=''22023'',message=''Verified household roster requires reconciliation before assignment'';end if;'||chr(10)||'  v_needs_access:=(scansafe_private.group_suitability(p_group_id)->>''requires_accessibility'')::boolean;'||chr(10)||chr(10)||substring(d from z);
 execute d;
 select replace(pg_get_functiondef('public.gbeaa_recommend_space(bigint)'::regprocedure),chr(13),'') into d;
 a:=strpos(d,'  select'||chr(10)||'    coalesce(bool_or(e.accessibility_required)');
 z:=strpos(d,'  with candidates as (');
 if a<1 or z<=a or strpos(substring(d from a for z-a),'into v_needs_access')=0 then raise exception 'GBEAA recommendation changed; migration aborted';end if;
 d:=substring(d from 1 for a-1)||'  if scansafe_private.group_suitability(p_group_id)->>''roster_state''=''reconciliation_required'' then return jsonb_build_object(''algorithm'',''GBEAA'',''recommended'',false,''group_id'',p_group_id,''group_size'',v_group_size,''reason'',''Verified household roster requires reconciliation before assignment.'');end if;'||chr(10)||'  v_needs_access:=(scansafe_private.group_suitability(p_group_id)->>''requires_accessibility'')::boolean;'||chr(10)||chr(10)||substring(d from z);
 d:=replace(d,'ranked.space_code asc','ranked.space_code asc, ranked.space_id asc');
 execute d;
 select pg_get_functiondef('scansafe_private.transfer_options(bigint)'::regprocedure) into d;
 a:=strpos(d,' select exists(select 1 from public.evacuees e where e.group_id=p_group_id and (e.accessibility_required');
 z:=strpos(d,' select coalesce(jsonb_agg(to_jsonb(s)');
 if a<1 or z<=a or strpos(substring(d from a for z-a),'into need_access')=0 then raise exception 'Transfer criteria changed; migration aborted';end if;
 d:=substring(d from 1 for a-1)||' need_access:=(scansafe_private.group_suitability(p_group_id)->>''requires_accessibility'')::boolean;'||chr(10)||substring(d from z);
 execute d;
 select pg_get_functiondef('scansafe_private.confirm_member_arrivals(text,text,uuid[])'::regprocedure) into d;
 old_text:='exists(select 1 from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id where x.evacuee_id=eid and ''mobility''=any(m.assistance_categories))';
 new_text:='(scansafe_private.group_suitability(gid)->>''requires_accessibility'')::boolean';
 if strpos(d,old_text)=0 then raise exception 'Arrival criteria changed; migration aborted';end if;
 execute replace(d,old_text,new_text);
end$$;

-- Applies to automatic allocation, manual overrides, and transfers. Does not modify active reservations.
create function scansafe_private.guard_assignment_suitability() returns trigger language plpgsql security definer set search_path='' as $$
declare d jsonb; s public.accommodation_spaces%rowtype;
begin
 if new.assignment_status<>'active' then return new;end if;
 d:=scansafe_private.group_suitability(new.group_id);
 if d->>'roster_state'='reconciliation_required' then raise exception using errcode='22023',message='Verified roster requires reconciliation before allocation';end if;
 select * into s from public.accommodation_spaces where space_id=new.space_id for update;
 if not found or s.status='inactive' or not ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')) then raise exception 'Destination is not an eligible accommodation space';end if;
 if (d->>'requires_accessibility')::boolean and not coalesce(s.accessible,false) then raise exception using errcode='22023',message='This household requires accessible accommodation';end if;
 return new;
end$$;
revoke all on function scansafe_private.guard_assignment_suitability() from public,anon,authenticated;
create trigger aa_scansafe_guard_assignment_suitability before insert on public.accommodation_assignments for each row execute function scansafe_private.guard_assignment_suitability();

-- Reject ambiguous legacy space-code selection before the existing manual allocator.
create or replace function public.assign_group_to_space(p_group_id bigint,p_space_code text) returns jsonb language plpgsql security definer set search_path='pg_catalog','public' as $$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access is required';end if;
 if (select count(*) from public.accommodation_spaces where upper(space_code)=upper(btrim(p_space_code)) and is_primary and status<>'inactive')<>1 then raise exception 'Space code not uniquely eligible';end if;
 perform public.scansafe_operations_group(p_group_id);
 return public.scansafe_ops_manual_base(p_group_id,p_space_code);
end$$;
notify pgrst,'reload schema';
