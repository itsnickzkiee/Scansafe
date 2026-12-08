-- Phase 10D.7A: canonical, read-only reservation projection.
-- Split writes remain disabled; production currently contains whole reservations only.
create view scansafe_private.active_reservation_ledger with (security_invoker=true) as
select 'whole'::text as reservation_mode,a.assignment_id as reservation_id,a.group_id,a.operation_id,a.space_id,a.occupant_count::bigint as reserved_slots
from public.accommodation_assignments a where a.assignment_status='active';
revoke all on scansafe_private.active_reservation_ledger from public,anon,authenticated;

create function scansafe_private.reservation_snapshot() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 with ledger as materialized (select * from scansafe_private.active_reservation_ledger),
 ops as (select count(*) as n,min(operation_id) as operation_id from public.scansafe_operations where status='active'),
 invalid as (
   select count(*) as n from ledger l cross join ops
   left join public.accommodation_spaces s on s.space_id=l.space_id
   where l.reservation_mode is null or l.reservation_mode not in ('whole','split')
      or l.reservation_id is null or l.group_id is null or l.operation_id is null
      or ops.n<>1 or l.operation_id is distinct from ops.operation_id
      or l.reserved_slots is null or l.reserved_slots<=0 or s.space_id is null
 ),
 conflicts as (
   select count(*) as n from (
     select group_id from ledger group by group_id having count(distinct (reservation_mode,reservation_id))>1
   ) x
 ),
 per_space as (
   select space_id,coalesce(sum(reserved_slots) filter(where reservation_mode='whole'),0)::bigint as whole_slots,
          coalesce(sum(reserved_slots) filter(where reservation_mode='split'),0)::bigint as split_slots,
          coalesce(sum(reserved_slots),0)::bigint as reserved_slots
   from ledger group by space_id
 ),
 spaces as (
   select s.space_id,s.shelter_id,s.space_code,coalesce(s.space_name,s.space_code) as space_name,s.space_type,
     s.capacity,s.current_occupancy,s.is_primary,s.accessible,s.status,
     coalesce(p.whole_slots,0) as whole_slots,coalesce(p.split_slots,0) as split_slots,
     coalesce(p.reserved_slots,0) as reserved_slots,
     (s.current_occupancy::bigint is distinct from coalesce(p.reserved_slots,0)
       or s.current_occupancy<0 or s.capacity<0 or coalesce(p.reserved_slots,0)<0
       or coalesce(p.reserved_slots,0)>s.capacity or (s.status='inactive' and coalesce(p.reserved_slots,0)<>0)) as mismatch
   from public.accommodation_spaces s left join per_space p using(space_id)
 ),
 totals as (
   select coalesce(sum(capacity) filter(where status<>'inactive'),0)::bigint as capacity,
     coalesce(sum(current_occupancy),0)::bigint as stored_reserved,
     coalesce(sum(whole_slots),0)::bigint as whole_reserved,
     coalesce(sum(split_slots),0)::bigint as split_reserved,
     coalesce(sum(reserved_slots),0)::bigint as reserved,
     count(*) filter(where mismatch) as mismatched_spaces,
     coalesce(jsonb_agg(to_jsonb(spaces) order by space_id),'[]'::jsonb) as rows
   from spaces
 ),
 groups as (
   select count(distinct group_id) as households,
     count(distinct group_id) filter(where reservation_mode='whole') as whole_households,
     count(distinct group_id) filter(where reservation_mode='split') as split_households
   from ledger
 )
 select jsonb_build_object(
   'viewer_id',auth.uid(),'operation_id',case when ops.n=1 then ops.operation_id else null end,
   'active_operation_count',ops.n,'split_writes_enabled',false,
   'recorded_capacity',totals.capacity,'stored_reserved',totals.stored_reserved,
   'whole_reserved',totals.whole_reserved,'split_reserved',totals.split_reserved,'reserved_slots',totals.reserved,
   'households',groups.households,'whole_households',groups.whole_households,'split_households',groups.split_households,
   'mismatched_spaces',totals.mismatched_spaces,'invalid_rows',invalid.n,'conflicting_groups',conflicts.n,
   'consistent',totals.mismatched_spaces=0 and invalid.n=0 and conflicts.n=0 and ops.n<=1,
   'spaces',totals.rows) into result from totals cross join groups cross join ops cross join invalid cross join conflicts;
 return result;
end$$;

create function public.get_scansafe_reservation_snapshot() returns jsonb
language sql stable security invoker set search_path='' as $$select scansafe_private.reservation_snapshot()$$;
revoke all on function scansafe_private.reservation_snapshot(),public.get_scansafe_reservation_snapshot() from public,anon,authenticated;
grant execute on function scansafe_private.reservation_snapshot(),public.get_scansafe_reservation_snapshot() to authenticated;
notify pgrst,'reload schema';
