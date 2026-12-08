-- Phase 10D: preserve original GBEAA and require reviewed manual overrides.
create function scansafe_private.assert_space_reservations(p_space bigint) returns void language plpgsql security definer set search_path='' as $$
declare s public.accommodation_spaces%rowtype; reserved bigint;
begin
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found then
  if exists(select 1 from public.accommodation_assignments where space_id=p_space and assignment_status='active') then raise exception using errcode='23514',message='Active reservation has no space';end if;
  return;
 end if;
 select coalesce(sum(occupant_count),0) into reserved from public.accommodation_assignments where space_id=p_space and assignment_status='active';
 if s.current_occupancy<>reserved or reserved>s.capacity or (s.status='inactive' and reserved<>0) then raise exception using errcode='23514',message='Reservation and space occupancy disagree; reconcile before continuing';end if;
end$$;
create function scansafe_private.check_assignment_reservations() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='DELETE' then perform scansafe_private.assert_space_reservations(old.space_id);
 elsif tg_op='INSERT' then perform scansafe_private.assert_space_reservations(new.space_id);
 elsif (old.space_id,old.assignment_status,old.occupant_count) is distinct from (new.space_id,new.assignment_status,new.occupant_count) then
  perform scansafe_private.assert_space_reservations(new.space_id);
  if old.space_id<>new.space_id then perform scansafe_private.assert_space_reservations(old.space_id);end if;
 end if;
 return null;
end$$;
create function scansafe_private.check_space_reservations() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='INSERT' then perform scansafe_private.assert_space_reservations(new.space_id);
 elsif (old.current_occupancy,old.capacity,old.status) is distinct from (new.current_occupancy,new.capacity,new.status) then perform scansafe_private.assert_space_reservations(new.space_id);end if;
 return null;
end$$;
create constraint trigger scansafe_assignment_balance after insert or update or delete on public.accommodation_assignments deferrable initially deferred for each row execute function scansafe_private.check_assignment_reservations();
create constraint trigger scansafe_space_balance after insert or update on public.accommodation_spaces deferrable initially deferred for each row execute function scansafe_private.check_space_reservations();
create table scansafe_private.manual_allocation_reviews(
 assignment_id bigint primary key references public.accommodation_assignments(assignment_id),
 group_id bigint not null, operation_id bigint not null, space_id bigint not null,
 actor_id uuid not null, reason text not null check(length(reason) between 1 and 500),
 reviewed_recommendation jsonb not null, reviewed_space jsonb not null,
 created_at timestamptz not null default now()
);
alter table scansafe_private.manual_allocation_reviews enable row level security;
revoke all on scansafe_private.manual_allocation_reviews from public,anon,authenticated;
create function scansafe_private.reviewed_manual_assignment(p_group bigint,p_space bigint,p_expected_recommendation bigint,p_expected_capacity integer,p_expected_reserved integer,p_reason text,p_confirmed boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.accommodation_spaces%rowtype; r jsonb; d jsonb; why text:=btrim(coalesce(p_reason,'')); op bigint; aid bigint; n integer; suitability jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_confirmed is distinct from true or length(why) not between 1 and 500 or p_space is null or p_expected_recommendation is null then raise exception using errcode='22023',message='Explicit reviewed destination and reason required';end if;
 -- Serialize reviewed overrides with normal operation writers and capacity changes.
 perform pg_advisory_xact_lock(1363433499::bigint);
 op:=public.scansafe_operations_group(p_group);
 select group_size into n from public.evacuee_groups where group_id=p_group for update;
 if n is null or n<1 then raise exception 'Invalid group';end if;
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found or s.capacity is distinct from p_expected_capacity or s.current_occupancy is distinct from p_expected_reserved then raise exception using errcode='40001',message='Destination changed; review again';end if;
 if s.status='inactive' or not s.is_primary or s.space_type not in ('hallway','corridor','other') or s.capacity-s.current_occupancy<n or not exists(select 1 from public.shelters where shelter_id=s.shelter_id and status='active') or (select count(*) from public.accommodation_spaces where upper(space_code)=upper(s.space_code) and is_primary and status<>'inactive')<>1 then raise exception using errcode='22023',message='Destination not uniquely eligible';end if;
 perform scansafe_private.assert_space_reservations(s.space_id);
 r:=public.gbeaa_recommend_space(p_group);
 if r->>'recommended' is distinct from 'true' or (r->>'space_id')::bigint is distinct from p_expected_recommendation or (r->>'group_size')::integer is distinct from n then raise exception using errcode='40001',message='GBEAA recommendation changed; review again';end if;
 suitability:=scansafe_private.group_suitability(p_group);
 if suitability->>'roster_state'='reconciliation_required' or (suitability->>'requires_accessibility')::boolean and not s.accessible then raise exception using errcode='22023',message='Destination does not meet household suitability';end if;
 d:=public.scansafe_ops_manual_base(p_group,s.space_code);
 aid:=(d->>'assignment_id')::bigint;
 if aid is null or (d->>'space_id')::bigint is distinct from s.space_id then raise exception 'Assignment result mismatch';end if;
 update public.accommodation_assignments set override_flag=true where assignment_id=aid and group_id=p_group and operation_id=op and assignment_status='active';
 if not found then raise exception 'Assignment audit not confirmed';end if;
 update public.evacuees set current_status='accommodated' where group_id=p_group and coalesce(lower(replace(current_status,'-','_')),'') not in ('released','checked_in','checkedin');
 insert into scansafe_private.manual_allocation_reviews(assignment_id,group_id,operation_id,space_id,actor_id,reason,reviewed_recommendation,reviewed_space) values(aid,p_group,op,s.space_id,auth.uid(),why,r,to_jsonb(s));
 perform public.log_scansafe_audit('manual_assignment_reviewed','group',p_group::text,jsonb_build_object('assignment_id',aid,'space_id',s.space_id,'recommended_space_id',p_expected_recommendation,'reason',why,'override_flag',true));
 perform scansafe_private.assert_space_reservations(s.space_id);
 return d||jsonb_build_object('viewer_id',auth.uid(),'assigned',true,'override_flag',true,'operation_id',op,'recommended_space_id',p_expected_recommendation);
end$$;
create function public.assign_scansafe_reviewed_manual(p_group bigint,p_space bigint,p_expected_recommendation bigint,p_expected_capacity integer,p_expected_reserved integer,p_reason text,p_confirmed boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.reviewed_manual_assignment(p_group,p_space,p_expected_recommendation,p_expected_capacity,p_expected_reserved,p_reason,p_confirmed)$$;
-- Old direct endpoint must not bypass the reviewed override.
revoke all on function public.assign_group_to_space(bigint,text) from public,anon,authenticated;
revoke all on function scansafe_private.assert_space_reservations(bigint),scansafe_private.check_assignment_reservations(),scansafe_private.check_space_reservations() from public,anon,authenticated;
revoke all on function scansafe_private.reviewed_manual_assignment(bigint,bigint,bigint,integer,integer,text,boolean),public.assign_scansafe_reviewed_manual(bigint,bigint,bigint,integer,integer,text,boolean) from public,anon,authenticated;
grant execute on function scansafe_private.reviewed_manual_assignment(bigint,bigint,bigint,integer,integer,text,boolean),public.assign_scansafe_reviewed_manual(bigint,bigint,bigint,integer,integer,text,boolean) to authenticated;
notify pgrst,'reload schema';
