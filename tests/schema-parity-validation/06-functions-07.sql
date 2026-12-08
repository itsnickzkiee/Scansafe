CREATE OR REPLACE FUNCTION public.update_scansafe_need_request(p_request_id bigint, p_status text, p_response text, p_expected_version integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  perform pg_advisory_xact_lock_shared(1363433499::bigint);
  return public.scansafe_ops_update_need_base(p_request_id,p_status,p_response,p_expected_version);
end;
$function$;

CREATE OR REPLACE FUNCTION public.verify_qr_code(p_qr_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_barcode_id bigint;
  v_evacuee_id bigint;
  v_qr_status text;
  v_full_name text;
  v_age integer;
  v_gender text;
  v_group_id bigint;
  v_group_size integer;
  v_approval_status text;
  v_current_status text;
  v_space_code text;
  v_space_name text;
  v_shelter_name text;
  v_result text;
  v_scan_id bigint;
  v_scanned_at timestamptz;
begin
  if not public.is_staff() then
    raise exception 'Not authorized';
  end if;

  if trim(coalesce(p_qr_value,'')) = '' then
    return jsonb_build_object(
      'valid', false,
      'result', 'invalid',
      'qr_value', coalesce(p_qr_value,''),
      'message', 'QR value is empty'
    );
  end if;

  select
    b.barcode_id,
    b.evacuee_id,
    b.status,
    e.full_name,
    e.age,
    e.gender,
    e.group_id,
    e.group_size,
    e.approval_status,
    e.current_status
  into
    v_barcode_id,
    v_evacuee_id,
    v_qr_status,
    v_full_name,
    v_age,
    v_gender,
    v_group_id,
    v_group_size,
    v_approval_status,
    v_current_status
  from public.barcodes b
  join public.evacuees e on e.evacuee_id = b.evacuee_id
  where b.barcode_value = trim(p_qr_value)
  limit 1;

  if not found then
    return jsonb_build_object(
      'valid', false,
      'result', 'invalid',
      'qr_value', trim(p_qr_value),
      'message', 'QR code was not found in ScanSafe'
    );
  end if;

  select
    s.space_code,
    coalesce(s.space_name, s.space_code),
    sh.shelter_name
  into
    v_space_code,
    v_space_name,
    v_shelter_name
  from public.accommodation_assignments a
  join public.accommodation_spaces s on s.space_id = a.space_id
  join public.shelters sh on sh.shelter_id = s.shelter_id
  where a.group_id = v_group_id
    and a.assignment_status = 'active'
  order by a.assigned_at desc
  limit 1;

  if v_qr_status = 'revoked' then
    v_result := 'revoked';
  elsif v_qr_status <> 'active' then
    v_result := 'inactive';
  elsif v_approval_status <> 'approved' then
    v_result := 'invalid';
  else
    v_result := 'verified';
  end if;

  insert into public.scan_logs(barcode_id, scanned_by, scan_result)
  values (v_barcode_id, auth.uid(), v_result)
  returning scan_id, scanned_at into v_scan_id, v_scanned_at;

  if v_result = 'verified' and v_current_status = 'registered' then
    update public.evacuees
    set current_status = 'verified'
    where evacuee_id = v_evacuee_id;
    v_current_status := 'verified';
  end if;

  return jsonb_build_object(
    'valid', v_result = 'verified',
    'result', v_result,
    'message',
      case
        when v_result = 'verified' then 'QR code verified successfully'
        when v_result = 'revoked' then 'This QR code has been revoked'
        when v_result = 'inactive' then 'This QR code is inactive'
        else 'Evacuee registration is not approved'
      end,
    'scan_id', v_scan_id,
    'scanned_at', v_scanned_at,
    'qr_value', trim(p_qr_value),
    'evacuee_id', v_evacuee_id,
    'full_name', v_full_name,
    'age', v_age,
    'gender', v_gender,
    'group_size', coalesce(v_group_size,1),
    'approval_status', v_approval_status,
    'current_status', v_current_status,
    'space_code', v_space_code,
    'space_name', v_space_name,
    'shelter_name', v_shelter_name
  );
end;
$function$;

CREATE OR REPLACE FUNCTION scansafe_private.accommodation_catalog()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),
 'plans',(select coalesce(jsonb_agg(to_jsonb(p)-'updated_by' order by p.plan_id),'[]'::jsonb) from scansafe_private.accommodation_plans p),
 'shelters',(select coalesce(jsonb_agg(to_jsonb(q) order by q.shelter_id),'[]'::jsonb) from (select sh.shelter_id,sh.shelter_name,sh.status,sh.total_capacity master_capacity,sh.current_occupancy master_occupancy,coalesce(sum(s.capacity) filter(where s.status<>'inactive'),0) live_capacity,coalesce(sum(s.current_occupancy) filter(where s.status<>'inactive'),0) live_reserved from public.shelters sh left join public.accommodation_spaces s using(shelter_id) group by sh.shelter_id) q),
 'spaces',(select coalesce(jsonb_agg(to_jsonb(q) order by q.space_id),'[]'::jsonb) from (select s.space_id,s.shelter_id,s.space_code,coalesce(s.space_name,s.space_code) space_name,s.capacity,s.current_occupancy reserved,s.status,s.accessible,s.is_primary,s.space_type, (select count(*) from public.accommodation_assignments a where a.space_id=s.space_id and a.assignment_status='active') active_assignments,
 coalesce((select e.action='deactivate' from scansafe_private.accommodation_plan_events e where e.space_id=s.space_id order by e.event_id desc limit 1),false) managed_inactive,
 coalesce((select max(e.event_id) from scansafe_private.accommodation_plan_events e where e.space_id=s.space_id),0) revision
 from public.accommodation_spaces s) q),
 'history',(select coalesce(jsonb_agg(to_jsonb(q) order by q.event_id desc),'[]'::jsonb) from (select event_id,plan_id,space_id,action,reason,created_at from scansafe_private.accommodation_plan_events order by event_id desc limit 50) q));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.ack_household_correction(p_request_id bigint, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r scansafe_private.household_correction_requests%rowtype; why text:=btrim(coalesce(p_note,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if length(why) not between 1 and 500 then raise exception using errcode='22023',message='Record a review note';end if;
 select * into r from scansafe_private.household_correction_requests where request_id=p_request_id for update;
 if not found or r.status<>'pending' then raise exception using errcode='40001',message='Request already reviewed or unavailable';end if;
 if not exists(select 1 from public.evacuees where evacuee_id=r.evacuee_id and group_id=r.group_id and auth_user_id=r.owner_id) then raise exception 'Registration link changed';end if;
 update scansafe_private.household_correction_requests set status='acknowledged',reviewed_at=now(),reviewed_by=auth.uid(),review_note=why where request_id=p_request_id;
 return scansafe_private.contact_packet(r.evacuee_id);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.acknowledge_announcement(p_notification_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare stamp timestamptz;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='Sign in required';end if;
 -- Reuse the stricter visibility check; acknowledging is explicit, not merely opening.
 perform public.mark_scansafe_center_notification_read(p_notification_id);
 if not exists(select 1 from scansafe_private.announcement_publications p join scansafe_private.announcement_recipients r using(notification_id) where p.notification_id=p_notification_id and p.requires_ack and r.user_id=auth.uid()) then raise exception using errcode='42501',message='Acknowledgment is not available for this account';end if;
 update scansafe_private.announcement_recipients set acknowledged_at=coalesce(acknowledged_at,now()) where notification_id=p_notification_id and user_id=auth.uid() returning acknowledged_at into stamp;
 return jsonb_build_object('owner_id',auth.uid(),'notification_id',p_notification_id,'acknowledged_at',stamp);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.admin_personnel_directory()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null or not exists (
    select 1 from public.profiles p where p.id=v_uid and p.role='admin'
  ) then
    raise exception using errcode='42501', message='Administrator access is required';
  end if;
  return jsonb_build_object(
    'owner_id',v_uid,
    'personnel',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'full_name',p.full_name,'role',p.role) order by p.full_name,p.id) from public.profiles p where p.role in ('admin','staff')),'[]'::jsonb),
    'evacuees',(select count(*) from public.profiles p where p.role='evacuee')
  );
end;
$function$;

CREATE OR REPLACE FUNCTION scansafe_private.advance_shelter_incident(p_incident bigint, p_version integer, p_status text, p_note text, p_destination text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare i scansafe_private.shelter_incidents%rowtype; op bigint; v_actor text; note text:=btrim(coalesce(p_note,'')); dest text:=btrim(coalesce(p_destination,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff required';end if;
 op:=public.scansafe_operations_current();
 select * into i from scansafe_private.shelter_incidents where incident_id=p_incident for update;
 if not found or i.version is distinct from p_version then raise exception using errcode='40001',message='Incident changed; refresh';end if;
 if i.operation_id<>op or length(note) not between 1 and 500 or not ((i.status='reported' and p_status='referred') or (i.status in ('reported','referred') and p_status='resolved' and (i.category<>'medical_referral' or i.status='referred'))) then raise exception 'Invalid incident transition or note';end if;
 if p_status='referred' and length(dest) not between 1 and 150 then raise exception 'Enter confirmed referral recipient or service';end if;
 select full_name into v_actor from public.profiles where id=auth.uid();
 update scansafe_private.shelter_incidents set status=p_status,version=version+1,referral_destination=case when p_status='referred' then dest else referral_destination end,resolution_note=case when p_status='resolved' then note else resolution_note end where incident_id=p_incident;
 insert into scansafe_private.shelter_incident_events(incident_id,status,note,actor_id,actor_name) values(p_incident,p_status,note,auth.uid(),coalesce(v_actor,'Shelter staff'));
 perform public.log_scansafe_audit('shelter_incident_updated','incident',p_incident::text,jsonb_build_object('status',p_status));
 return jsonb_build_object('viewer_id',auth.uid(),'incident_id',p_incident,'status',p_status,'version',i.version+1);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.advanced_report(p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.allocation_eligible_groups()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 select operation_id into op from public.scansafe_operations where status='active';
 if op is null then return '[]'::jsonb;end if;
 return (select coalesce(jsonb_agg(to_jsonb(q) order by q.group_id),'[]'::jsonb) from (
 select g.group_id,e.full_name,g.group_size,e.approval_status,e.current_status
 from public.evacuee_groups g join public.evacuees e on e.group_id=g.group_id
 where e.approval_status='approved' and coalesce(e.current_status,'')<>'released' and g.group_size>0 and e.group_size=g.group_size
 and (select count(*) from public.evacuees x where x.group_id=g.group_id)=1
 and exists(select 1 from public.barcodes b where b.evacuee_id=e.evacuee_id and b.status='active')
 and not exists(select 1 from public.accommodation_assignments a where a.group_id=g.group_id and a.assignment_status='active')
 and not exists(select 1 from public.scansafe_operation_stays st where st.operation_id=op and st.group_id=g.group_id and st.status='released')
 ) q);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.announcement_tracking()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'publications',(select coalesce(jsonb_agg(to_jsonb(x) order by x.notification_id desc),'[]'::jsonb) from (
 select n.notification_id,n.title,n.audience,n.notification_level,n.created_at,n.status,p.requires_ack,
 (select count(*) from scansafe_private.announcement_recipients ar where ar.notification_id=n.notification_id) intended_count,
 (select count(*) from scansafe_private.announcement_recipients ar join public.notification_reads r on r.notification_id=ar.notification_id and r.user_id=ar.user_id where ar.notification_id=n.notification_id) opened_count,
 (select count(*) from scansafe_private.announcement_recipients ar where ar.notification_id=n.notification_id and ar.acknowledged_at is not null) acknowledged_count
 from scansafe_private.announcement_publications p join public.notifications n using(notification_id) order by n.notification_id desc limit 100
 ) x));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.apply_roster_reconciliation(p_evacuee_id bigint, p_token text, p_checks jsonb, p_request_id bigint, p_person uuid, p_name text, p_categories text[], p_notes text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; g bigint; p jsonb; eligibility jsonb; s scansafe_private.household_roster_submissions%rowtype; target scansafe_private.household_roster_members%rowtype; req scansafe_private.household_correction_requests%rowtype; rev integer; sid bigint; vid bigint; oldmap jsonb; k text; reason text:=btrim(coalesce(p_reason,'')); nm text:=btrim(coalesce(p_name,'')); notes text:=btrim(coalesce(p_notes,'')); cats text[]; n integer; phone text;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if length(reason) not between 1 and 500 or not coalesce(p_checks @> '{"identity":true,"address":true,"household":true,"assistance":true}'::jsonb,false) then raise exception using errcode='22023',message='Complete all review checks and reason';end if;
 perform pg_advisory_xact_lock(1363433499::bigint);
 select group_id into g from public.evacuees where evacuee_id=p_evacuee_id;
 perform 1 from public.evacuee_groups where group_id=g for update;
 select * into e from public.evacuees where evacuee_id=p_evacuee_id for update;
 if not found or e.group_id is distinct from g then raise exception using errcode='40001',message='Registration changed';end if;
 eligibility:=scansafe_private.reconciliation_packet(p_evacuee_id);k:=eligibility->>'action';
 if k is null then raise exception using errcode='22023',message=coalesce(eligibility->>'blocker','Reconciliation unavailable');end if;
 p:=scansafe_private.registration_review_packet(p_evacuee_id);
 if p->>'review_token' is distinct from p_token then raise exception using errcode='40001',message='Registration review changed; reopen';end if;
 if not coalesce((p->>'roster_ready')::boolean,false) or not coalesce((p->>'id_ready')::boolean,false) or (p->>'duplicate_count')::integer<>0 then raise exception using errcode='22023',message='Complete roster, private ID and duplicate review required';end if;
 select * into s from scansafe_private.household_roster_submissions where evacuee_id=e.evacuee_id order by revision desc limit 1;
 if not found or s.group_id<>g or s.declared_size<>e.group_size or (select count(*) from scansafe_private.household_roster_members where submission_id=s.submission_id)<>e.group_size then raise exception 'Roster does not match registration';end if;
 rev:=s.revision;
 if k='legacy_verification' then
  if p_request_id is not null or p_person is not null or p_name is not null or p_categories is not null or p_notes is not null then raise exception 'Unexpected correction fields';end if;
  if exists(select 1 from scansafe_private.household_correction_requests where evacuee_id=e.evacuee_id and status='pending') then raise exception 'Review outstanding correction request before legacy verification';end if;
  insert into scansafe_private.registration_verifications(evacuee_id,reviewer_id,review_token,roster_revision,registration_revision,transaction_id,checks) values(e.evacuee_id,auth.uid(),p_token,rev,e.registration_revision,txid_current(),p_checks) returning verification_id into vid;
  insert into scansafe_private.verified_household_members(evacuee_id,group_id,source_member_id,source_submission_id,verification_id) select e.evacuee_id,g,m.member_id,s.submission_id,vid from scansafe_private.household_roster_members m where m.submission_id=s.submission_id;
  insert into scansafe_private.roster_reconciliation_events(evacuee_id,group_id,actor_id,transaction_id,action,old_submission_id,new_revision,verification_id,old_mapping,reason) values(e.evacuee_id,g,auth.uid(),txid_current(),k,s.submission_id,rev,vid,'[]'::jsonb,reason);
 else
  select * into req from scansafe_private.household_correction_requests where request_id=p_request_id and evacuee_id=e.evacuee_id and group_id=g and owner_id=e.auth_user_id for update;
  if not found or req.status<>'pending' or req.roster_revision<>rev or req.category not in ('identity','assistance') then raise exception using errcode='40001',message='Current pending identity or assistance request required';end if;
  select m.* into target from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id where x.person_id=p_person and x.evacuee_id=e.evacuee_id and x.group_id=g and x.source_submission_id=s.submission_id and m.submission_id=s.submission_id;
  if not found then raise exception 'Select the same verified individual';end if;
  if req.category='identity' then
   if target.ordinal=1 or length(nm) not between 1 and 150 or nm !~ '^[[:alpha:]][[:alpha:] .''-]*$' or nm=target.full_name or p_categories is not null or p_notes is not null then raise exception 'Only non-representative name spelling correction is supported';end if;
   if exists(select 1 from scansafe_private.household_roster_members m where m.submission_id=s.submission_id and m.member_id<>target.member_id and lower(btrim(m.full_name))=lower(nm) and m.birth_date is not distinct from target.birth_date) then raise exception 'Potential duplicate person';end if;
   cats:=target.assistance_categories;notes:=target.assistance_notes;
  else
   if p_name is not null or p_categories is null or p_notes is null or array_position(p_categories,null) is not null or not p_categories <@ array['mobility','medical','maternal','infant','senior','sensory','medication','other']::text[] or length(notes)>500 then raise exception 'Invalid assistance correction';end if;
   select coalesce(array_agg(distinct c order by c),'{}'::text[]) into cats from unnest(p_categories) c;
   if cats @> target.assistance_categories and cats <@ target.assistance_categories and notes=target.assistance_notes then raise exception 'No assistance change';end if;
   nm:=target.full_name;
  end if;
  phone:=scansafe_private.sms_number(e.auth_user_id);
  if phone is null then raise exception 'Resolve the current primary contact before reconciliation';end if;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.person_id),'[]'::jsonb) into oldmap from scansafe_private.verified_household_members x where x.evacuee_id=e.evacuee_id;
  rev:=rev+1;
  insert into scansafe_private.registration_verifications(evacuee_id,reviewer_id,review_token,roster_revision,registration_revision,transaction_id,checks) values(e.evacuee_id,auth.uid(),p_token,rev,e.registration_revision,txid_current(),p_checks) returning verification_id into vid;
  insert into scansafe_private.roster_reconciliation_events(evacuee_id,group_id,request_id,actor_id,transaction_id,action,old_submission_id,new_revision,verification_id,old_mapping,reason) values(e.evacuee_id,g,req.request_id,auth.uid(),txid_current(),k,s.submission_id,rev,vid,oldmap,reason);
  insert into scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact,alternate_contact,emergency_name,emergency_contact,emergency_relationship,submitted_by) values(e.evacuee_id,g,rev,e.group_size,phone,s.alternate_contact,s.emergency_name,s.emergency_contact,s.emergency_relationship,auth.uid()) returning submission_id into sid;
  insert into scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship,assistance_categories,assistance_notes)
   select sid,m.ordinal,case when m.member_id=target.member_id then nm else m.full_name end,m.birth_date,m.gender,m.relationship,case when m.member_id=target.member_id then cats else m.assistance_categories end,case when m.member_id=target.member_id then notes else m.assistance_notes end from scansafe_private.household_roster_members m where m.submission_id=s.submission_id;
  update scansafe_private.verified_household_members x set source_member_id=mnew.member_id,source_submission_id=sid,verification_id=vid,verified_at=now() from scansafe_private.household_roster_members mold join scansafe_private.household_roster_members mnew on mnew.submission_id=sid and mnew.ordinal=mold.ordinal where x.evacuee_id=e.evacuee_id and x.source_submission_id=s.submission_id and x.source_member_id=mold.member_id and mold.submission_id=s.submission_id;
  get diagnostics n=row_count;
  if n<>e.group_size then raise exception 'Identity mapping count changed';end if;
  update scansafe_private.household_correction_requests set status='acknowledged',reviewed_at=now(),reviewed_by=auth.uid(),review_note='Applied same-person correction in roster revision '||rev||'. '||left(reason,400) where request_id=req.request_id;
 end if;
 if scansafe_private.read_verified_members(e.evacuee_id)->>'state'<>'verified' or scansafe_private.group_suitability(g)->>'roster_state'<>'verified' then raise exception 'Reverification not confirmed';end if;
 return jsonb_build_object('evacuee_id',e.evacuee_id,'action',k,'roster_revision',rev,'verified_count',e.group_size,'barcode_unchanged',true);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.assert_space_reservations(p_space bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.accommodation_spaces%rowtype; reserved bigint;
begin
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found then
  if exists(select 1 from public.accommodation_assignments where space_id=p_space and assignment_status='active') then raise exception using errcode='23514',message='Active reservation has no space';end if;
  return;
 end if;
 select coalesce(sum(occupant_count),0) into reserved from public.accommodation_assignments where space_id=p_space and assignment_status='active';
 if s.current_occupancy<>reserved or reserved>s.capacity or (s.status='inactive' and reserved<>0) then raise exception using errcode='23514',message='Reservation and space occupancy disagree; reconcile before continuing';end if;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.assign_need_staff(p_request_id bigint, p_expected_version integer, p_staff_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.need_requests%rowtype; op bigint; v_name text; v_actor text; v_reason text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator access required';end if;
 if p_staff_id is null or length(v_reason) not between 1 and 500 then raise exception using errcode='22023',message='Select responsible personnel and enter a reason';end if;
 op:=public.scansafe_operations_current();
 select * into r from public.need_requests where request_id=p_request_id for update;
 if not found then raise exception 'Request not found';end if;
 if r.version is distinct from p_expected_version then raise exception using errcode='40001',message='Request changed; refresh before assigning';end if;
 if r.operation_id is distinct from op or r.status not in ('pending','preparing','ready_for_pickup','for_delivery') then raise exception 'Only active requests in the current operation may be assigned';end if;
 if not r.fulfillment_tracking and r.status<>'pending' then raise exception 'Legacy in-progress request requires reconciliation before item tracking';end if;
 select full_name into v_name from public.profiles where id=p_staff_id and role in ('admin','staff') for share;
 if not found or nullif(btrim(v_name),'') is null then raise exception 'Select a valid staff or admin account';end if;
 if r.assigned_staff_id is not distinct from p_staff_id then raise exception 'Personnel already assigned';end if;
 select full_name into v_actor from public.profiles where id=auth.uid();
 update public.need_requests set assigned_staff_id=p_staff_id,assigned_staff_name=v_name,staff_assigned_at=now(),fulfillment_tracking=true,version=version+1,updated_at=now() where request_id=r.request_id;
 insert into scansafe_private.need_staff_assignments(request_id,previous_staff_id,previous_staff_name,staff_id,staff_name,assigned_by,actor_name,reason,request_version)
 values(r.request_id,r.assigned_staff_id,r.assigned_staff_name,p_staff_id,v_name,auth.uid(),coalesce(v_actor,'Administrator'),v_reason,r.version+1);
 perform public.log_scansafe_audit('need_staff_assigned','need_request',r.request_id::text,jsonb_build_object('staff_id',p_staff_id,'previous_staff_id',r.assigned_staff_id,'version',r.version+1));
 return public.scansafe_need_request_json(r.request_id);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.attendance_capacity_summary()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op bigint; rows jsonb; reserved integer; present integer; unknown integer;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 select operation_id into op from public.scansafe_operations where status='active';
 with by_assignment as (
 select a.space_id,coalesce(a.occupant_count,0) slots,
 case when st.stay_id is not null and st.status='assigned' and st.released_at is null and exists(select 1 from scansafe_private.member_arrivals r where r.stay_id=st.stay_id) then (select count(*) from scansafe_private.member_arrivals r where r.stay_id=st.stay_id and not exists(select 1 from scansafe_private.member_departures d where d.stay_id=r.stay_id and d.person_id=r.person_id))::integer else 0 end as present,
 case when st.stay_id is not null and st.status='assigned' and st.released_at is null and (exists(select 1 from scansafe_private.member_arrivals r where r.stay_id=st.stay_id) or (st.checked_in_at is null and exists(select 1 from scansafe_private.verified_household_members x where x.group_id=a.group_id))) then 0 else coalesce(a.occupant_count,0) end as unknown
 from public.accommodation_assignments a left join public.scansafe_operation_stays st on st.group_id=a.group_id and st.operation_id=a.operation_id
 where a.assignment_status='active' and a.operation_id=op
 ), per_space as (
 select s.space_id,s.space_code,coalesce(s.space_name,s.space_code) space_name,s.capacity,s.current_occupancy reserved_capacity,coalesce(sum(b.present),0)::integer confirmed_present,
 (coalesce(sum(b.unknown),0)+greatest(0,s.current_occupancy-coalesce(sum(b.slots),0)))::integer unknown_reserved_slots,
 s.current_occupancy<>coalesce(sum(b.slots),0) as reservation_mismatch
 from public.accommodation_spaces s left join by_assignment b on b.space_id=s.space_id group by s.space_id
 )
 select coalesce(jsonb_agg(to_jsonb(p) order by p.space_code),'[]'::jsonb),coalesce(sum(p.reserved_capacity),0),coalesce(sum(p.confirmed_present),0),coalesce(sum(p.unknown_reserved_slots),0) into rows,reserved,present,unknown from per_space p;
 return jsonb_build_object('viewer_id',auth.uid(),'operation_id',op,'reserved_capacity',reserved,'confirmed_present',present,'unknown_reserved_slots',unknown,'spaces',rows);
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.attendance_report(p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.block_verified_roster_revision()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if exists(select 1 from scansafe_private.verified_household_members where evacuee_id=new.evacuee_id) and not (public.current_user_role()='admin' and exists(select 1 from scansafe_private.roster_reconciliation_events x where x.evacuee_id=new.evacuee_id and x.group_id=new.group_id and x.new_revision=new.revision and x.action='same_person_correction' and x.actor_id=auth.uid() and x.transaction_id=txid_current())) then raise exception using errcode='22023',message='Verified household identities require a staff correction request; direct roster changes are locked';end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.cancel_personnel_duty(p_id bigint, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d scansafe_private.personnel_duties%rowtype; note text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if length(note) not between 1 and 300 then raise exception using errcode='22023',message='Cancellation reason required';end if;
 select * into d from scansafe_private.personnel_duties where duty_id=p_id for update;
 if not found or d.cancelled_at is not null or d.ends_at<=now() then raise exception 'Duty not cancellable';end if;
 update scansafe_private.personnel_duties set cancelled_at=now(),cancelled_by=auth.uid(),cancellation_reason=note where duty_id=p_id;
 perform public.log_scansafe_audit('personnel_duty_cancelled','duty',p_id::text,jsonb_build_object('reason',note));
 return jsonb_build_object('viewer_id',auth.uid(),'duty_id',p_id,'cancelled',true);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.capacity_advisory_packet()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare threshold integer; ver integer;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 select advisory_percent,version into threshold,ver from scansafe_private.operational_settings where singleton;
 if threshold is null then raise exception 'Shared advisory unavailable';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'advisory_percent',threshold,'version',ver,
 'active_count',(select count(*) from public.accommodation_spaces where status<>'inactive'),
 'spaces',(select coalesce(jsonb_agg(to_jsonb(q) order by q.shelter_id,q.space_code),'[]'::jsonb) from (select space_id,shelter_id,space_code,coalesce(space_name,space_code) space_name,capacity,current_occupancy reserved from public.accommodation_spaces where status<>'inactive' and current_occupancy::bigint*100>=capacity::bigint*threshold) q));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.carry_reconciled_contact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u scansafe_private.household_contact_updates%rowtype; v uuid;
begin
 if not exists(select 1 from scansafe_private.roster_reconciliation_events x where x.evacuee_id=new.evacuee_id and x.group_id=new.group_id and x.action='same_person_correction' and x.new_revision=new.revision and x.actor_id=auth.uid() and x.transaction_id=txid_current()) then return new;end if;
 select auth_user_id into v from public.evacuees where evacuee_id=new.evacuee_id;
 select * into u from scansafe_private.household_contact_updates where evacuee_id=new.evacuee_id order by revision desc limit 1;
 if found and u.owner_id=v and u.group_id=new.group_id and u.roster_revision=new.revision-1 and u.primary_contact=new.primary_contact then
  insert into scansafe_private.household_contact_updates(evacuee_id,group_id,owner_id,revision,roster_revision,primary_contact) values(new.evacuee_id,new.group_id,v,u.revision+1,new.revision,u.primary_contact);
 end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.change_live_space_availability(p_space bigint, p_revision bigint, p_capacity integer, p_status text, p_enable boolean, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.accommodation_spaces%rowtype; r public.accommodation_spaces%rowtype; v bigint; last_action text; why text:=btrim(coalesce(p_reason,'')); evt bigint;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_confirmed is distinct from true or p_enable is null or length(why) not between 1 and 300 then raise exception using errcode='22023',message='Confirm physical inspection and reason';end if;
 perform pg_advisory_xact_lock(1363433499::bigint);
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 select event_id,action into v,last_action from scansafe_private.accommodation_plan_events where space_id=p_space order by event_id desc limit 1;
 if s.space_id is null or coalesce(v,0) is distinct from p_revision or s.capacity is distinct from p_capacity or s.status is distinct from p_status then raise exception using errcode='40001',message='Space changed; refresh';end if;
 if s.current_occupancy<>0 or exists(select 1 from public.accommodation_assignments where space_id=p_space and assignment_status='active') then raise exception using errcode='22023',message='Occupied or reserved spaces cannot change availability';end if;
 if p_enable then
  if s.status<>'inactive' or last_action is distinct from 'deactivate' or not exists(select 1 from public.shelters where shelter_id=s.shelter_id and status='active') then raise exception 'Only a previously managed inactive space in an active shelter may be reopened';end if;
 else
  if s.status='inactive' then raise exception 'Space already inactive';end if;
 end if;
 update public.accommodation_spaces set status=case when p_enable then 'available' else 'inactive' end where space_id=p_space returning * into r;
 insert into scansafe_private.accommodation_plan_events(space_id,actor_id,action,before_record,after_record,reason) values(s.space_id,auth.uid(),case when p_enable then 'reactivate' else 'deactivate' end,to_jsonb(s),to_jsonb(r),why) returning event_id into evt;
 perform public.log_scansafe_audit('space_availability_changed','space',s.space_id::text,jsonb_build_object('previous',s.status,'next',r.status,'reason',why));
 return jsonb_build_object('viewer_id',auth.uid(),'space_id',s.space_id,'status',r.status,'revision',evt,'reserved',r.current_occupancy);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.change_personnel_access(p_account uuid, p_expected_role text, p_revision bigint, p_action text, p_email text, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.profiles%rowtype; d jsonb; dest text; why text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_confirmed is distinct from true or length(why) not between 1 and 500 or p_account=auth.uid() then raise exception using errcode='22023',message='Explicit confirmation and reason required; self changes prohibited';end if;
 perform pg_advisory_xact_lock(1363433499::bigint);
 select * into p from public.profiles where id=p_account for update;
 if not found then raise exception 'Account not found';end if;
 d:=scansafe_private.personnel_account_packet(p_account);
 if p_expected_role is distinct from p.role or p_revision is distinct from (d->>'revision')::bigint then raise exception using errcode='40001',message='Account access changed; reopen review';end if;
 if d->>'blocker' is not null then raise exception using errcode='22023',message=d->>'blocker';end if;
 if p_action='enroll' and p.role='evacuee' then
  if lower(btrim(coalesce(p_email,''))) is distinct from lower(btrim(d->>'email')) then raise exception using errcode='22023',message='Confirm the exact dedicated Auth email';end if;
  dest:='staff';
 elsif p_action='suspend' and p.role='staff' then dest:='suspended_staff';
 elsif p_action='reactivate' and p.role='suspended_staff' then dest:='staff';
 else raise exception using errcode='22023',message='Unsupported role transition';end if;
 insert into scansafe_private.personnel_access_events(account_id,actor_id,from_role,to_role,transaction_id,reason) values(p.id,auth.uid(),p.role,dest,txid_current(),why);
 update public.profiles set role=dest where id=p.id;
 return scansafe_private.personnel_account_packet(p.id);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.check_assignment_reservations()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if tg_op='DELETE' then perform scansafe_private.assert_space_reservations(old.space_id);
 elsif tg_op='INSERT' then perform scansafe_private.assert_space_reservations(new.space_id);
 elsif (old.space_id,old.assignment_status,old.occupant_count) is distinct from (new.space_id,new.assignment_status,new.occupant_count) then
  perform scansafe_private.assert_space_reservations(new.space_id);
  if old.space_id<>new.space_id then perform scansafe_private.assert_space_reservations(old.space_id);end if;
 end if;
 return null;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.check_space_reservations()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if tg_op='INSERT' then perform scansafe_private.assert_space_reservations(new.space_id);
 elsif (old.current_occupancy,old.capacity,old.status) is distinct from (new.current_occupancy,new.capacity,new.status) then perform scansafe_private.assert_space_reservations(new.space_id);end if;
 return null;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.claim_sms(p_id bigint, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s scansafe_private.sms_outbox%rowtype; p scansafe_private.sms_preferences%rowtype; n public.notifications%rowtype; tok uuid:=gen_random_uuid(); msg text; rid bigint;
begin
 if not exists(select 1 from public.profiles where id=p_actor and role='admin') then raise exception using errcode='42501',message='Administrator required';end if;
 select * into s from scansafe_private.sms_outbox where sms_id=p_id for update;
 if not found or s.status<>'queued' or s.expires_at<=now() then raise exception using errcode='22023',message='SMS no longer eligible to send';end if;
 select * into p from scansafe_private.sms_preferences where owner_id=s.owner_id;
 select * into n from public.notifications where notification_id=s.notification_id;
 if not coalesce(p.enabled and p.updated_at=s.consent_at and p.number=scansafe_private.sms_number(s.owner_id),false) or n.status is distinct from 'active' then
 update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;
 return jsonb_build_object('sms_id',p_id,'status','cancelled');
 end if;
 if s.kind='pickup' then
 rid:=substring(n.title from '#([0-9]+)')::bigint;
 if not exists(select 1 from public.need_requests where request_id=rid and owner_id=s.owner_id and status='ready_for_pickup') then update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;return jsonb_build_object('sms_id',p_id,'status','cancelled');end if;
 elsif s.kind='approval' and not exists(select 1 from public.evacuees where auth_user_id=s.owner_id and approval_status='approved') then
 update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;return jsonb_build_object('sms_id',p_id,'status','cancelled');
 elsif s.kind='accommodation' and not exists(select 1 from public.evacuees e join public.accommodation_assignments a using(group_id) where e.auth_user_id=s.owner_id and a.assignment_status='active') then
 update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;return jsonb_build_object('sms_id',p_id,'status','cancelled');
 end if;
 msg:=case s.kind when 'approval' then 'ScanSafe: Your registration is approved. Open your account to view your representative barcode.' when 'accommodation' then 'ScanSafe: Your accommodation has been assigned. Open your account or ask shelter staff for your current area.' when 'pickup' then 'ScanSafe: Your assistance request is ready for pickup. Ask shelter staff for details.' else 'ScanSafe: An urgent shelter advisory is available. Check the app or contact authorized shelter staff for instructions.' end;
 update scansafe_private.sms_outbox set status='processing',claimed_at=now(),claimed_by=p_actor,claim_token=tok,updated_at=now() where sms_id=p_id;
 return jsonb_build_object('sms_id',p_id,'status','processing','number',p.number,'message',msg,'claim_token',tok);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.confirm_member_arrivals(p_barcode_value text, p_review_token text, p_person_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare packet jsonb; op bigint; gid bigint; eid bigint; a public.accommodation_assignments%rowtype; st public.scansafe_operation_stays%rowtype; n integer;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 if coalesce(cardinality(p_person_ids),0) not between 1 and 50 or array_position(p_person_ids,null) is not null or (select count(distinct x) from unnest(p_person_ids) x)<>cardinality(p_person_ids) then raise exception using errcode='22023',message='Select unique present members'; end if;
 op:=public.scansafe_operations_current();
 packet:=scansafe_private.household_scan_packet(p_barcode_value);
 if packet->>'mode' is distinct from 'members' then raise exception using errcode='22023',message='Household not eligible for member arrivals'; end if;
 gid:=(packet->>'group_id')::bigint;eid:=(packet->>'evacuee_id')::bigint;
 perform 1 from public.evacuee_groups where group_id=gid for update;
 perform 1 from public.evacuees where evacuee_id=eid for update;
 perform 1 from public.barcodes where evacuee_id=eid for update;
 packet:=scansafe_private.household_scan_packet(p_barcode_value);
 if packet->>'mode' is distinct from 'members' or packet->>'review_token' is distinct from p_review_token or (packet->>'operation_id')::bigint is distinct from op then raise exception using errcode='40001',message='Household or attendance changed. Scan again.'; end if;
 if exists(select 1 from unnest(p_person_ids) id where not exists(select 1 from jsonb_array_elements(packet->'members') m where m->>'person_id'=id::text and m->>'arrived_at' is null)) then raise exception using errcode='22023',message='Select only not-yet-arrived members of this household'; end if;
 select * into a from public.accommodation_assignments where group_id=gid and operation_id=op and assignment_status='active' for update;
 if not found then
  perform public.assign_group_gbeaa(gid);
  select * into a from public.accommodation_assignments where group_id=gid and operation_id=op and assignment_status='active' for update;
 end if;
 if a.assignment_id is null or a.occupant_count is distinct from (packet->>'group_size')::integer then raise exception 'Confirmed full household reservation required'; end if;
 if (scansafe_private.group_suitability(gid)->>'requires_accessibility')::boolean and not exists(select 1 from public.accommodation_spaces s where s.space_id=a.space_id and s.accessible) then raise exception using errcode='22023',message='Verified mobility needs require an accessible space. Request staff assignment review.'; end if;
 select * into st from public.scansafe_operation_stays where group_id=gid and operation_id=op for update;
 if not found or st.status is distinct from 'assigned' or st.released_at is not null or st.group_size is distinct from a.occupant_count then raise exception 'Active assigned stay required'; end if;
 insert into scansafe_private.member_arrivals(stay_id,person_id,assignment_id,recorded_by) select st.stay_id,id,a.assignment_id,auth.uid() from unnest(p_person_ids) id;
 select count(*) into n from scansafe_private.member_visits where stay_id=st.stay_id and admission_started_at=st.admitted_at and departed_at is null;
 if n=st.group_size then update public.scansafe_operation_stays set checked_in_at=coalesce(checked_in_at,now()) where stay_id=st.stay_id; end if;
 perform public.log_scansafe_audit('household_member_arrivals','group',gid::text,jsonb_build_object('operation_id',op,'stay_id',st.stay_id,'new_arrivals',cardinality(p_person_ids),'total_arrived',n,'reserved_capacity',a.occupant_count));
 return scansafe_private.household_scan_packet(p_barcode_value)||jsonb_build_object('recorded_count',cardinality(p_person_ids),'confirmed',true);
end $function$;
