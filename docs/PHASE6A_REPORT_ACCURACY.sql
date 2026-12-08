-- Phase 6A: correct stay history, preserve archived episodes, exact report filter logs.
do $$declare d text;begin
 select pg_get_functiondef('public.get_scansafe_stay_history(integer)'::regprocedure) into d;
 if strpos(d,'order by q.admitted_at desc')=0 then raise exception 'Stay history alias marker missing';end if;
 execute replace(d,'order by q.admitted_at desc','order by q.time_in desc,q.stay_id desc');
end$$;
alter table public.report_exports add column filters_verified boolean not null default false,
 add column shelter_filter text,
 add column snapshot_only boolean not null default false;
create function scansafe_private.log_report_filters(p_report_type text,p_format text,p_start date,p_end date,p_shelter text,p_snapshot boolean) returns bigint language plpgsql security definer set search_path='' as $$
declare rid bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_report_type is null or p_report_type not in ('Overview','Evacuee Analytics','Shelter Analytics','Needs Analytics','Stay History','Attendance Analytics') or p_format is null or p_format not in ('csv','pdf') or (p_start is not null and p_end is not null and p_start>p_end) or p_snapshot is null or length(coalesce(p_shelter,''))>200 then raise exception using errcode='22023',message='Invalid report filters';end if;
 if p_report_type in ('Needs Analytics','Attendance Analytics') and nullif(btrim(p_shelter),'') is not null then raise exception 'This report is all-shelters';end if;
 if p_report_type='Shelter Analytics' and (p_start is not null or p_end is not null or not p_snapshot) then raise exception 'Shelter report is a current snapshot';end if;
 insert into public.report_exports(report_name,report_type,format,date_start,date_end,generated_by,filters_verified,shelter_filter,snapshot_only)
 values('ScanSafe - '||p_report_type,p_report_type,p_format,p_start,p_end,auth.uid(),true,nullif(btrim(p_shelter),''),p_snapshot) returning report_id into rid;
 return rid;
end$$;
create function public.log_scansafe_report_export_v2(p_report_type text,p_format text,p_start date,p_end date,p_shelter text,p_snapshot boolean) returns bigint language sql security invoker set search_path='' as $$select scansafe_private.log_report_filters(p_report_type,p_format,p_start,p_end,p_shelter,p_snapshot)$$;
-- History distinguishes old fixed-range logs from explicit filters.
do $$declare d text; marker text:='case
            when q.date_start is null then ''Current Data''
            else to_char(q.date_start,''Mon DD, YYYY'') || '' – '' || to_char(q.date_end,''Mon DD, YYYY'')
          end';
begin
 select replace(pg_get_functiondef('public.get_recent_report_exports(integer)'::regprocedure),chr(13),'') into d;
 if strpos(d,marker)=0 then raise exception 'Export history date marker missing';end if;
 d:=replace(d,marker,'case when not q.filters_verified then ''Legacy log (range unverified)'' when q.snapshot_only then ''Current snapshot'' else coalesce(to_char(q.date_start,''YYYY-MM-DD''),''All earlier dates'')||'' to ''||coalesce(to_char(q.date_end,''YYYY-MM-DD''),''All later dates'') end');
 d:=replace(d,'''generated_at'',q.generated_at,','''filters_verified'',q.filters_verified,''shelter_filter'',q.shelter_filter,''snapshot_only'',q.snapshot_only,''generated_at'',q.generated_at,');
 execute d;
end$$;
create function scansafe_private.attendance_report(p_start date,p_end date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_start is not null and p_end is not null and p_start>p_end then raise exception using errcode='22023',message='Invalid report dates';end if;
 with events as (
 select (v.arrived_at at time zone 'Asia/Manila')::date event_day,'arrival' kind,v.person_id from scansafe_private.member_visits v
 union all
 select (v.departed_at at time zone 'Asia/Manila')::date,'departure',v.person_id from scansafe_private.member_visits v where v.departed_at is not null
 ), filtered as (
 select * from events where (p_start is null or event_day>=p_start) and (p_end is null or event_day<=p_end)
 ), days as (
 select event_day,count(*) filter(where kind='arrival') arrivals,count(*) filter(where kind='departure') departures from filtered group by event_day
 )
 select jsonb_build_object('viewer_id',auth.uid(),'date_start',p_start,'date_end',p_end,'timezone','Asia/Manila',
 'arrival_events',(select count(*) from filtered where kind='arrival'),'departure_events',(select count(*) from filtered where kind='departure'),
 'distinct_arrived_people',(select count(distinct person_id) from filtered where kind='arrival'),
 'days',coalesce((select jsonb_agg(to_jsonb(days) order by event_day) from days),'[]'::jsonb),
 'current_capacity',scansafe_private.attendance_capacity_summary()) into result;
 return result;
end$$;
create function public.get_scansafe_attendance_report(p_start date,p_end date) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.attendance_report(p_start,p_end)$$;
-- Latest current/archived household episodes; avoid counting the same archived release twice.
create function scansafe_private.report_stay_episodes(p_limit integer) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return coalesce((select jsonb_agg(to_jsonb(q) order by q.time_in desc nulls last,q.episode_id desc) from (
 select * from (
 select 'current-'||st.stay_id::text episode_id,st.stay_id,st.operation_id,op.name operation_name,st.group_id,st.full_name,st.group_size,st.status,st.admitted_at time_in,st.released_at departure_time,
 case when st.released_at is not null then extract(epoch from(st.released_at-st.admitted_at))::bigint end duration_seconds,
 coalesce(a.space_snapshot->>'space_code',s.space_code) space_code,coalesce(a.space_snapshot->>'space_name',s.space_name) space_name,coalesce(a.space_snapshot->>'shelter_name',sh.shelter_name) shelter_name,'current_stay' record_source
 from public.scansafe_operation_stays st left join public.scansafe_operations op using(operation_id)
 left join lateral (select aa.* from public.accommodation_assignments aa where aa.operation_id=st.operation_id and aa.group_id=st.group_id and aa.assigned_at>=st.admitted_at order by aa.assignment_id desc limit 1) a on true
 left join public.accommodation_spaces s on s.space_id=a.space_id left join public.shelters sh on sh.shelter_id=s.shelter_id
 where not exists(select 1 from public.scansafe_stay_history h where h.source_stay_id=st.stay_id and h.departure_time=st.released_at)
 union all
 select 'archive-'||h.history_id::text,h.source_stay_id,h.operation_id,op.name,h.group_id,h.full_name,h.group_size,'released',h.arrival_time,h.departure_time,h.duration_seconds,h.space_code,h.space_name,h.shelter_name,'archived_stay'
 from public.scansafe_stay_history h left join public.scansafe_operations op using(operation_id)
 ) u order by u.time_in desc nulls last,u.episode_id desc limit greatest(1,least(coalesce(p_limit,1000),2000))
 ) q),'[]'::jsonb);
end$$;
create function public.get_scansafe_report_stay_episodes(p_limit integer default 1000) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.report_stay_episodes(p_limit)$$;
do $$declare f regprocedure;begin
 foreach f in array array['scansafe_private.log_report_filters(text,text,date,date,text,boolean)','public.log_scansafe_report_export_v2(text,text,date,date,text,boolean)','scansafe_private.attendance_report(date,date)','public.get_scansafe_attendance_report(date,date)','scansafe_private.report_stay_episodes(integer)','public.get_scansafe_report_stay_episodes(integer)']::regprocedure[] loop
 execute format('revoke all on function %s from public,anon,authenticated',f);
 execute format('grant execute on function %s to authenticated',f);
 end loop;
end$$;
notify pgrst,'reload schema';
