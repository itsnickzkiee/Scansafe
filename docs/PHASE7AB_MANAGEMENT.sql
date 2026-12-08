-- Phase 7A/B: shared advisory, safeguarded capacity configuration, planned duty roster.
create table scansafe_private.operational_settings(
 singleton boolean primary key default true check(singleton),
 advisory_percent integer not null default 80 check(advisory_percent between 50 and 99),
 version integer not null default 1,
 updated_at timestamptz not null default now(),
 updated_by uuid
);
insert into scansafe_private.operational_settings(singleton) values(true);
create table scansafe_private.personnel_duties(
 duty_id bigint generated always as identity primary key,
 staff_id uuid not null, staff_name text not null,
 shelter_id bigint not null references public.shelters(shelter_id),
 duty text not null check(duty in ('registration','accommodation','assistance','communications','monitoring')),
 starts_at timestamptz not null, ends_at timestamptz not null,
 created_by uuid not null, created_at timestamptz not null default now(),
 reason text not null check(length(btrim(reason)) between 1 and 300),
 cancelled_at timestamptz, cancelled_by uuid, cancellation_reason text,
 check(ends_at>starts_at and ends_at<=starts_at+interval '12 hours'),
 check((cancelled_at is null and cancelled_by is null and cancellation_reason is null) or (cancelled_at is not null and cancelled_by is not null and length(btrim(cancellation_reason)) between 1 and 300))
);
alter table scansafe_private.operational_settings enable row level security;
alter table scansafe_private.personnel_duties enable row level security;
revoke all on scansafe_private.operational_settings,scansafe_private.personnel_duties from public,anon,authenticated;
create index personnel_duty_staff_idx on scansafe_private.personnel_duties(staff_id,starts_at,ends_at) where cancelled_at is null;
create function scansafe_private.management_packet() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'can_manage',public.current_user_role()='admin','settings',(select jsonb_build_object('advisory_percent',advisory_percent,'version',version,'updated_at',updated_at) from scansafe_private.operational_settings where singleton),
 'spaces',(select coalesce(jsonb_agg(jsonb_build_object('space_id',s.space_id,'shelter_id',s.shelter_id,'space_name',coalesce(s.space_name,s.space_code),'space_code',s.space_code,'capacity',s.capacity,'reserved',s.current_occupancy,'status',s.status,'active_assignments',(select count(*) from public.accommodation_assignments a where a.space_id=s.space_id and a.assignment_status='active')) order by s.shelter_id,s.space_code),'[]'::jsonb) from public.accommodation_spaces s),
 'shelters',(select coalesce(jsonb_agg(jsonb_build_object('id',shelter_id,'name',shelter_name) order by shelter_id),'[]'::jsonb) from public.shelters),
 'personnel',case when public.current_user_role()='admin' then (select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',full_name,'role',role) order by full_name,id),'[]'::jsonb) from public.profiles where role in ('admin','staff')) else '[]'::jsonb end,
 'duties',(select coalesce(jsonb_agg(to_jsonb(d)-'created_by'-'cancelled_by' order by d.starts_at desc,d.duty_id desc),'[]'::jsonb) from (select * from scansafe_private.personnel_duties where public.current_user_role()='admin' or staff_id=auth.uid() order by starts_at desc,duty_id desc limit 200) d));
end$$;
create function scansafe_private.save_advisory(p_version integer,p_percent integer,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare s scansafe_private.operational_settings%rowtype; note text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_percent is null or p_percent not between 50 and 99 or length(note) not between 1 and 300 then raise exception using errcode='22023',message='Valid threshold and reason required';end if;
 select * into s from scansafe_private.operational_settings where singleton for update;
 if p_version is distinct from s.version then raise exception using errcode='40001',message='Settings changed; refresh';end if;
 if p_percent=s.advisory_percent then raise exception 'Threshold unchanged';end if;
 update scansafe_private.operational_settings set advisory_percent=p_percent,version=version+1,updated_at=now(),updated_by=auth.uid() where singleton;
 perform public.log_scansafe_audit('capacity_advisory_updated','settings','capacity_advisory',jsonb_build_object('previous',s.advisory_percent,'next',p_percent,'reason',note));
 return jsonb_build_object('viewer_id',auth.uid(),'advisory_percent',p_percent,'version',s.version+1);
end$$;
create function scansafe_private.edit_empty_space_capacity(p_space bigint,p_expected_capacity integer,p_capacity integer,p_reason text,p_confirmed boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.accommodation_spaces%rowtype; note text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_confirmed is distinct from true or p_capacity is null or p_capacity not between 1 and 10000 or length(note) not between 1 and 300 then raise exception using errcode='22023',message='Confirm approved physical capacity and provide a reason';end if;
 -- Serialize with operation closure and space writers. Never change an occupied or inactive space.
 perform pg_advisory_xact_lock_shared(1363433499::bigint);
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found or s.capacity is distinct from p_expected_capacity then raise exception using errcode='40001',message='Space changed; refresh';end if;
 if s.status='inactive' or s.current_occupancy<>0 or exists(select 1 from public.accommodation_assignments where space_id=p_space and assignment_status='active') then raise exception using errcode='22023',message='Only empty active spaces without reservations may be edited';end if;
 if p_capacity=s.capacity then raise exception 'Capacity unchanged';end if;
 update public.accommodation_spaces set capacity=p_capacity where space_id=p_space;
 perform public.log_scansafe_audit('space_capacity_updated','space',p_space::text,jsonb_build_object('previous',s.capacity,'next',p_capacity,'reason',note));
 return jsonb_build_object('viewer_id',auth.uid(),'space_id',p_space,'capacity',p_capacity,'reserved',0);
end$$;
create function scansafe_private.schedule_personnel_duty(p_staff uuid,p_shelter bigint,p_duty text,p_start timestamptz,p_end timestamptz,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare nm text; did bigint; note text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_staff is null or p_duty is null or p_duty not in ('registration','accommodation','assistance','communications','monitoring') or p_start is null or p_end is null or p_end<=p_start or p_end>p_start+interval '12 hours' or p_start<now()-interval '5 minutes' or length(note) not between 1 and 300 then raise exception using errcode='22023',message='Valid future duty, duration and reason required';end if;
 perform pg_advisory_xact_lock(hashtextextended('scansafe-duty:'||p_staff::text,0));
 select full_name into nm from public.profiles where id=p_staff and role in ('admin','staff');
 if not found or nullif(btrim(nm),'') is null then raise exception 'Current staff account required';end if;
 if not exists(select 1 from public.shelters where shelter_id=p_shelter and status='active') then raise exception 'Active shelter required';end if;
 if exists(select 1 from scansafe_private.personnel_duties where staff_id=p_staff and cancelled_at is null and starts_at<p_end and ends_at>p_start) then raise exception using errcode='22023',message='Overlapping staff duty';end if;
 insert into scansafe_private.personnel_duties(staff_id,staff_name,shelter_id,duty,starts_at,ends_at,created_by,reason) values(p_staff,nm,p_shelter,p_duty,p_start,p_end,auth.uid(),note) returning duty_id into did;
 perform public.log_scansafe_audit('personnel_duty_scheduled','duty',did::text,jsonb_build_object('staff_id',p_staff,'shelter_id',p_shelter,'duty',p_duty));
 return jsonb_build_object('viewer_id',auth.uid(),'duty_id',did,'staff_id',p_staff,'starts_at',p_start,'ends_at',p_end);
end$$;
create function scansafe_private.cancel_personnel_duty(p_id bigint,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare d scansafe_private.personnel_duties%rowtype; note text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if length(note) not between 1 and 300 then raise exception using errcode='22023',message='Cancellation reason required';end if;
 select * into d from scansafe_private.personnel_duties where duty_id=p_id for update;
 if not found or d.cancelled_at is not null or d.ends_at<=now() then raise exception 'Duty not cancellable';end if;
 update scansafe_private.personnel_duties set cancelled_at=now(),cancelled_by=auth.uid(),cancellation_reason=note where duty_id=p_id;
 perform public.log_scansafe_audit('personnel_duty_cancelled','duty',p_id::text,jsonb_build_object('reason',note));
 return jsonb_build_object('viewer_id',auth.uid(),'duty_id',p_id,'cancelled',true);
end$$;
create function public.get_scansafe_management() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.management_packet()$$;
create function public.save_scansafe_capacity_advisory(p_version integer,p_percent integer,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.save_advisory(p_version,p_percent,p_reason)$$;
create function public.edit_scansafe_empty_space_capacity(p_space bigint,p_expected_capacity integer,p_capacity integer,p_reason text,p_confirmed boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.edit_empty_space_capacity(p_space,p_expected_capacity,p_capacity,p_reason,p_confirmed)$$;
create function public.schedule_scansafe_personnel_duty(p_staff uuid,p_shelter bigint,p_duty text,p_start timestamptz,p_end timestamptz,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.schedule_personnel_duty(p_staff,p_shelter,p_duty,p_start,p_end,p_reason)$$;
create function public.cancel_scansafe_personnel_duty(p_id bigint,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.cancel_personnel_duty(p_id,p_reason)$$;
do $$declare f regprocedure;begin
 foreach f in array array['scansafe_private.management_packet()','scansafe_private.save_advisory(integer,integer,text)','scansafe_private.edit_empty_space_capacity(bigint,integer,integer,text,boolean)','scansafe_private.schedule_personnel_duty(uuid,bigint,text,timestamptz,timestamptz,text)','scansafe_private.cancel_personnel_duty(bigint,text)','public.get_scansafe_management()','public.save_scansafe_capacity_advisory(integer,integer,text)','public.edit_scansafe_empty_space_capacity(bigint,integer,integer,text,boolean)','public.schedule_scansafe_personnel_duty(uuid,bigint,text,timestamptz,timestamptz,text)','public.cancel_scansafe_personnel_duty(bigint,text)']::regprocedure[] loop
 execute format('revoke all on function %s from public,anon,authenticated',f);
 execute format('grant execute on function %s to authenticated',f);
 end loop;
end$$;
notify pgrst,'reload schema';
