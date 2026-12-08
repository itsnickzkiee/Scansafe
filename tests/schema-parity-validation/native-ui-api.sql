create or replace function split_stage.packet(p_id bigint,p_owner boolean default false) returns jsonb language plpgsql stable set search_path='' as $$
declare r split_stage.reservations%rowtype; rows jsonb;
begin
 select * into r from split_stage.reservations where reservation_id=p_id;
 if p_owner then
  if auth.uid() is null or not exists(select 1 from public.evacuees where group_id=r.group_id and auth_user_id=auth.uid() and approval_status='approved') then raise exception using errcode='42501',message='Household ownership required';end if;
 else perform split_stage.staff();end if;
 if r.reservation_id is null then raise exception 'Reservation missing';end if;
 select coalesce(jsonb_agg(jsonb_build_object('person_id',m.person_id,'full_name',rm.full_name,'arrived_before',exists(select 1 from scansafe_private.member_visits v where v.split_reservation_id=p_id and v.person_id=m.person_id),'space_id',m.space_id,'space_name',coalesce(s.space_name,s.space_code),'present',m.present) order by m.person_id),'[]'::jsonb) into rows from split_stage.member_current m join public.accommodation_spaces s using(space_id) join scansafe_private.verified_household_members vm on vm.person_id=m.person_id join scansafe_private.household_roster_members rm on rm.member_id=vm.source_member_id where m.reservation_id=p_id;
 return jsonb_build_object('viewer_id',auth.uid(),'reservation_id',p_id,'group_id',r.group_id,'operation_id',r.operation_id,'revision',r.revision,'status',r.status,'reserved_slots',case when r.status='released' then 0 else r.group_size end,'members',rows);
end$$;
-- Phase 10D staging UI RPC facade. NOT a production migration.
-- Load only after native split candidate, prior api-adapter and compatibility SQL.
create function split_stage.ui_reserve(p_group bigint,p_token text,p_placements jsonb,p_reason text,p_guardian boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare rid bigint;
begin
 perform split_stage.staff();
 rid:=split_stage.reserve_reviewed(p_group,p_token,p_placements,p_reason,p_guardian);
 return split_stage.packet(rid,false);
end$$;
create function split_stage.ui_reunify(p_id bigint,p_revision integer,p_space bigint,p_capacity integer,p_reserved integer,p_reason text,p_confirmed boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform split_stage.staff();
 perform split_stage.reunify(p_id,p_revision,p_space,p_capacity,p_reserved,p_reason,p_confirmed);
 return split_stage.packet(p_id,false);
end$$;
create function split_stage.ui_release(p_id bigint,p_revision integer,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare n integer;r split_stage.reservations%rowtype;
begin
 perform split_stage.staff();
 n:=split_stage.release(p_id,p_revision,p_reason);
 select * into strict r from split_stage.reservations where reservation_id=p_id;
 return jsonb_build_object('viewer_id',auth.uid(),'reservation_id',p_id,'group_id',r.group_id,'operation_id',r.operation_id,'revision',n,'status',r.status,'released',true,'reserved_slots',0);
end$$;
create function public.stage_reserve_reviewed(p_group bigint,p_token text,p_placements jsonb,p_reason text,p_guardian boolean) returns jsonb
language sql security invoker set search_path='' as $$select split_stage.ui_reserve(p_group,p_token,p_placements,p_reason,p_guardian)$$;
create function public.stage_reunify_reviewed(p_id bigint,p_revision integer,p_space bigint,p_capacity integer,p_reserved integer,p_reason text,p_confirmed boolean) returns jsonb
language sql security invoker set search_path='' as $$select split_stage.ui_reunify(p_id,p_revision,p_space,p_capacity,p_reserved,p_reason,p_confirmed)$$;
create function public.stage_release_reviewed(p_id bigint,p_revision integer,p_reason text) returns jsonb
language sql security invoker set search_path='' as $$select split_stage.ui_release(p_id,p_revision,p_reason)$$;
revoke all on function split_stage.ui_reserve(bigint,text,jsonb,text,boolean),split_stage.ui_reunify(bigint,integer,bigint,integer,integer,text,boolean),split_stage.ui_release(bigint,integer,text),public.stage_reserve_reviewed(bigint,text,jsonb,text,boolean),public.stage_reunify_reviewed(bigint,integer,bigint,integer,integer,text,boolean),public.stage_release_reviewed(bigint,integer,text) from public,anon,authenticated;
grant execute on function split_stage.ui_reserve(bigint,text,jsonb,text,boolean),split_stage.ui_reunify(bigint,integer,bigint,integer,integer,text,boolean),split_stage.ui_release(bigint,integer,text),public.stage_reserve_reviewed(bigint,text,jsonb,text,boolean),public.stage_reunify_reviewed(bigint,integer,bigint,integer,integer,text,boolean),public.stage_release_reviewed(bigint,integer,text) to authenticated;
