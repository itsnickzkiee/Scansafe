-- Phase 6B/C: aggregate-only operational reporting, no person-level identifiers.
create function scansafe_private.advanced_report(p_start date,p_end date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb; lo timestamptz; hi timestamptz; asof date:=(now() at time zone 'Asia/Manila')::date;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_start is not null and p_end is not null and p_start>p_end then raise exception using errcode='22023',message='Invalid report dates';end if;
 lo:=coalesce(p_start::timestamp at time zone 'Asia/Manila','-infinity'::timestamptz);
 hi:=coalesce((p_end+1)::timestamp at time zone 'Asia/Manila','infinity'::timestamptz);
 with approved_groups as materialized (
 select g.group_id,g.group_size,scansafe_private.group_suitability(g.group_id)->>'roster_state' roster_state
 from public.evacuee_groups g where g.group_size>0 and exists(select 1 from public.evacuees e where e.group_id=g.group_id and e.approval_status='approved')
 ), people as materialized (
 select v.person_id,m.gender,m.assistance_categories,
 case when m.ordinal=1 then e.age when m.birth_date is not null and m.birth_date<=(v.verified_at at time zone 'Asia/Manila')::date then extract(year from age((v.verified_at at time zone 'Asia/Manila')::date,m.birth_date))::integer end age_years
 from approved_groups g join scansafe_private.verified_household_members v using(group_id)
 join public.evacuees e on e.evacuee_id=v.evacuee_id
 join scansafe_private.household_roster_members m on m.member_id=v.source_member_id
 where g.roster_state='verified'
 ), age_bands as (
 select case when age_years is null or age_years<0 or age_years>120 then 'Unknown' when age_years<5 then '0-4' when age_years<13 then '5-12' when age_years<18 then '13-17' when age_years<60 then '18-59' else '60+' end label,count(*) n from people group by 1
 ), genders as (
 select coalesce(nullif(gender,''),'Not recorded') label,count(*) n from people group by 1
 ), assistance as (
 select c.label,count(distinct p.person_id) n from people p cross join lateral unnest(p.assistance_categories) c(label) group by c.label
 ), assignments as materialized (
 select a.* from public.accommodation_assignments a where a.assigned_at>=lo and a.assigned_at<hi
 ), publications as materialized (
 select p.notification_id,p.requires_ack from scansafe_private.announcement_publications p where p.published_at>=lo and p.published_at<hi
 ), movement_rows as (
 select s.shelter_id,sh.shelter_name,s.category,s.item_name,s.unit,
 coalesce(sum(m.quantity_delta) filter(where m.movement_type='receipt'),0) received,
 coalesce(-sum(m.quantity_delta) filter(where m.movement_type='fulfillment'),0) handed_over,
 coalesce(sum(m.quantity_delta) filter(where m.movement_type='adjustment'),0) adjustment
 from scansafe_private.relief_stock s join public.shelters sh using(shelter_id)
 join scansafe_private.relief_stock_movements m on m.stock_id=s.stock_id and m.created_at>=lo and m.created_at<hi
 group by s.shelter_id,sh.shelter_name,s.category,s.item_name,s.unit
 ), stock_rows as (
 select sh.shelter_name,s.category,s.item_name,s.unit,s.quantity,s.low_threshold from scansafe_private.relief_stock s join public.shelters sh using(shelter_id)
 ), handovers as (
 select i.category,i.item_name,i.unit,count(*) events,sum(f.quantity) quantity from scansafe_private.need_item_fulfillments f join public.need_request_items i on i.item_id=f.item_id and i.request_id=f.request_id where f.created_at>=lo and f.created_at<hi group by i.category,i.item_name,i.unit
 ), incident_rows as (
 select category,status,count(*) n from scansafe_private.shelter_incidents where created_at>=lo and created_at<hi group by category,status
 ), comm as (
 select count(*) intended,count(*) filter(where nr.user_id is not null) opened,count(*) filter(where r.acknowledged_at is not null) acknowledged,count(*) filter(where p.requires_ack) ack_required from publications p join scansafe_private.announcement_recipients r using(notification_id) left join public.notification_reads nr on nr.notification_id=r.notification_id and nr.user_id=r.user_id
 )
 select jsonb_build_object('viewer_id',auth.uid(),'date_start',p_start,'date_end',p_end,'timezone','Asia/Manila','snapshot_at',now(),
 'demographics',jsonb_build_object('approved_groups',(select count(*) from approved_groups),'verified_groups',(select count(*) from approved_groups where roster_state='verified'),'declared_people',(select coalesce(sum(group_size),0) from approved_groups),'verified_people',(select count(*) from people),'people_with_assistance',(select count(*) from people where cardinality(assistance_categories)>0),'age_bands',(select coalesce(jsonb_agg(to_jsonb(a) order by a.label),'[]'::jsonb) from age_bands a),'genders',(select coalesce(jsonb_agg(to_jsonb(g) order by g.label),'[]'::jsonb) from genders g),'assistance',(select coalesce(jsonb_agg(to_jsonb(a) order by a.label),'[]'::jsonb) from assistance a)),
 'allocation',jsonb_build_object('assignment_records',(select count(*) from assignments),'distinct_households',(select count(distinct group_id) from assignments),'reserved_slot_events',(select coalesce(sum(occupant_count),0) from assignments),'flagged_overrides',(select count(*) from assignments where override_flag),'transferred_records',(select count(*) from assignments where assignment_status='transferred'),'split_proposals',(select count(*) from scansafe_private.household_split_proposals where created_at>=lo and created_at<hi),'active_capacity',(select coalesce(sum(capacity),0) from public.accommodation_spaces where status<>'inactive'),'active_reserved',(select coalesce(sum(current_occupancy),0) from public.accommodation_spaces where status<>'inactive')),
 'stock',(select coalesce(jsonb_agg(to_jsonb(s) order by s.shelter_name,s.category,s.item_name,s.unit),'[]'::jsonb) from stock_rows s),
 'movements',(select coalesce(jsonb_agg(to_jsonb(m) order by m.shelter_name,m.category,m.item_name,m.unit),'[]'::jsonb) from movement_rows m),
 'handovers',(select coalesce(jsonb_agg(to_jsonb(h) order by h.category,h.item_name,h.unit),'[]'::jsonb) from handovers h),
 'incidents',(select coalesce(jsonb_agg(to_jsonb(i) order by i.category,i.status),'[]'::jsonb) from incident_rows i),
 'communications',(select to_jsonb(c)||jsonb_build_object('publications',(select count(*) from publications),'message_records',(select count(*) from public.messages where sent_at>=lo and sent_at<hi)) from comm c)
 ) into result;
 return result;
end$$;
revoke all on function scansafe_private.advanced_report(date,date) from public,anon,authenticated;
grant execute on function scansafe_private.advanced_report(date,date) to authenticated;
create function public.get_scansafe_advanced_report(p_start date,p_end date) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.advanced_report(p_start,p_end)$$;
revoke all on function public.get_scansafe_advanced_report(date,date) from public,anon,authenticated;
grant execute on function public.get_scansafe_advanced_report(date,date) to authenticated;
do $$declare d text;begin
 select pg_get_functiondef('scansafe_private.log_report_filters(text,text,date,date,text,boolean)'::regprocedure) into d;
 if strpos(d,'''Stay History'',''Attendance Analytics''')=0 or strpos(d,'''Needs Analytics'',''Attendance Analytics''')=0 then raise exception 'Report export marker missing';end if;
 d:=replace(d,'''Stay History'',''Attendance Analytics''','''Stay History'',''Attendance Analytics'',''Operational Analytics''');
 d:=replace(d,'''Needs Analytics'',''Attendance Analytics''','''Needs Analytics'',''Attendance Analytics'',''Operational Analytics''');
 execute d;
end$$;
notify pgrst,'reload schema';
