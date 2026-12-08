CREATE OR REPLACE FUNCTION scansafe_private.pending_household_corrections()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'total',(select count(*) from scansafe_private.household_correction_requests r join public.evacuees e on e.evacuee_id=r.evacuee_id and e.auth_user_id=r.owner_id and e.group_id=r.group_id where r.status='pending'),'items',(select coalesce(jsonb_agg(to_jsonb(q) order by q.request_id),'[]'::jsonb) from (select r.request_id,r.evacuee_id,r.category,r.created_at from scansafe_private.household_correction_requests r join public.evacuees e on e.evacuee_id=r.evacuee_id and e.auth_user_id=r.owner_id and e.group_id=r.group_id where r.status='pending' order by r.request_id limit 100) q));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.personnel_account_packet(p_account uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.profiles%rowtype; u auth.users%rowtype; b text;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 select * into p from public.profiles where id=p_account;
 if not found then raise exception using errcode='P0002',message='No matching account profile';end if;
 select * into u from auth.users where id=p.id;
 b:=scansafe_private.personnel_blocker(p.id,p.role);
 return jsonb_build_object('viewer_id',auth.uid(),'account_id',p.id,'full_name',p.full_name,'role',p.role,'email',case when p.role<>'evacuee' or b is null then u.email else null end,'email_confirmed',u.email_confirmed_at is not null,'last_sign_in_at',case when p.role<>'evacuee' or b is null then u.last_sign_in_at else null end,'revision',coalesce((select max(event_id) from scansafe_private.personnel_access_events where account_id=p.id),0),'blocker',b,'history',(select coalesce(jsonb_agg(to_jsonb(q) order by q.event_id desc),'[]'::jsonb) from (select event_id,from_role,to_role,reason,created_at from scansafe_private.personnel_access_events where account_id=p.id order by event_id desc limit 30) q));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.personnel_blocker(p_account uuid, p_role text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u auth.users%rowtype;
begin
 if p_account=auth.uid() or p_role='admin' then return 'Administrator accounts are protected';end if;
 select * into u from auth.users where id=p_account;
 if not found then return 'Authentication account unavailable';end if;
 if p_role='evacuee' then
  if u.email_confirmed_at is null or nullif(btrim(u.email),'') is null or u.is_anonymous or u.deleted_at is not null then return 'Dedicated confirmed email account required';end if;
  if u.created_at>now()-interval '15 minutes' then return 'Wait until the initial registration link window expires';end if;
  if exists(select 1 from public.evacuees e where e.auth_user_id=p_account or lower(btrim(e.email))=lower(btrim(u.email))) then return 'Household registration or email link exists; never convert a resident account';end if;
  if exists(select 1 from public.messages where sender_id=p_account or receiver_id=p_account) or exists(select 1 from public.scansafe_account_media where owner_id=p_account) or exists(select 1 from public.need_requests where owner_id=p_account) or exists(select 1 from scansafe_private.household_correction_requests where owner_id=p_account) then return 'Existing resident activity requires review';end if;
 elsif p_role='staff' then
  if exists(select 1 from public.need_requests where assigned_staff_id=p_account and status in ('pending','preparing','ready_for_pickup','for_delivery')) then return 'Reassign active assistance requests first';end if;
  if exists(select 1 from scansafe_private.personnel_duties where staff_id=p_account and cancelled_at is null and ends_at>now()) then return 'Cancel or reassign current and future duty schedules first';end if;
  if exists(select 1 from (select staff_id,ends_at from scansafe_private.support_duty order by duty_id desc limit 1) d where staff_id=p_account and ends_at>now()) then return 'Designate another support contact first';end if;
 elsif p_role='suspended_staff' then
  if u.email_confirmed_at is null or u.deleted_at is not null or (u.banned_until is not null and u.banned_until>now()) then return 'Resolve Auth account status before reactivation';end if;
 else return 'Unsupported role';end if;
 return null;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.personnel_lifecycle_directory()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'items',(select coalesce(jsonb_agg(to_jsonb(q) order by q.full_name,q.account_id),'[]'::jsonb) from (select p.id account_id,p.full_name,p.role,coalesce((select max(event_id) from scansafe_private.personnel_access_events x where x.account_id=p.id),0) revision from public.profiles p where p.role in ('admin','staff','suspended_staff')) q));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.prepare_member_readmission()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare last_release timestamptz;
begin
 if new.status<>'admitted' or (tg_op='UPDATE' and old.status<>'released') or not (exists(select 1 from public.evacuees where group_id=new.group_id and registration_require_roster) or exists(select 1 from scansafe_private.verified_household_members where group_id=new.group_id)) then return new; end if;
 select max(released_at) into last_release from public.scansafe_operation_stays where group_id=new.group_id and status='released';
 if last_release is not null and now()<last_release+interval '12 hours' then raise exception '12-hour automatic readmission cooldown is active'; end if;
 if tg_op='UPDATE' then
  if exists(select 1 from scansafe_private.member_visits where stay_id=old.stay_id and departed_at is null) then raise exception 'Record all departures before readmission'; end if;
  if new.admitted_at<=old.admitted_at then raise exception 'New admission timestamp required'; end if;
  delete from scansafe_private.member_departures where stay_id=old.stay_id;
  delete from scansafe_private.member_arrivals where stay_id=old.stay_id;
 end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.previous_support_contact()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth'
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_id uuid;
  v_name text;
begin
  if v_uid is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  -- Prefer the staff/admin account from the most recent existing conversation.
  select p.id,p.full_name
    into v_id,v_name
  from public.messages m
  join public.profiles p
    on p.id=case when m.sender_id=v_uid then m.receiver_id else m.sender_id end
  where (m.sender_id=v_uid or m.receiver_id=v_uid)
    and p.role in ('admin','staff')
  order by m.sent_at desc,m.message_id desc
  limit 1;

  -- No previous conversation: use the primary administrator, then staff.
  if v_id is null then
    select p.id,p.full_name
      into v_id,v_name
    from public.profiles p
    where p.role='admin'
    order by p.created_at asc,p.id
    limit 1;
  end if;

  if v_id is null then
    select p.id,p.full_name
      into v_id,v_name
    from public.profiles p
    where p.role='staff'
    order by p.created_at asc,p.id
    limit 1;
  end if;

  if v_id is null then
    return null;
  end if;

  return jsonb_build_object(
    'user_id',v_id,
    'full_name',coalesce(nullif(trim(v_name),''),'ScanSafe Staff')
  );
end;
$function$;

CREATE OR REPLACE FUNCTION scansafe_private.read_household(p_evacuee_id bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; gsize integer; s scansafe_private.household_roster_submissions%rowtype; uid uuid:=auth.uid();
begin
 if uid is null then raise exception using errcode='42501',message='Sign in required'; end if;
 if p_evacuee_id is not null then
  if not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
  select * into e from public.evacuees where evacuee_id=p_evacuee_id;
 else
  select * into e from public.evacuees where auth_user_id=uid order by evacuee_id desc limit 1;
 end if;
 if e.evacuee_id is null or e.group_id is null then raise exception using errcode='P0002',message='Linked registration required'; end if;
 select group_size into gsize from public.evacuee_groups where group_id=e.group_id;
 if gsize is null or gsize<>e.group_size then raise exception using errcode='22023',message='Group size mismatch; staff review required'; end if;
 select * into s from scansafe_private.household_roster_submissions where evacuee_id=e.evacuee_id order by revision desc limit 1;
 return jsonb_build_object('viewer_id',uid,'evacuee_id',e.evacuee_id,'group_id',e.group_id,'declared_size',gsize,'representative',jsonb_build_object('full_name',e.full_name,'age',e.age,'birth_date',e.birth_date,'gender',e.gender),'legacy_contact',e.contact_number,'legacy_emergency_contact',e.emergency_contact,'revision',coalesce(s.revision,0),'submitted_at',s.submitted_at,'submitted_size',s.declared_size,'status',case when s.submission_id is null then 'not_submitted' when s.group_id<>e.group_id or s.declared_size<>gsize then 'needs_update' else 'reported' end,'contact',case when s.submission_id is null then null else jsonb_build_object('primary_contact',s.primary_contact,'alternate_contact',s.alternate_contact,'emergency_name',s.emergency_name,'emergency_contact',s.emergency_contact,'emergency_relationship',s.emergency_relationship) end,'members',coalesce((select jsonb_agg(jsonb_build_object('member_id',m.member_id,'ordinal',m.ordinal,'full_name',m.full_name,'birth_date',m.birth_date,'gender',m.gender,'relationship',m.relationship,'assistance_categories',m.assistance_categories,'assistance_notes',m.assistance_notes) order by m.ordinal) from scansafe_private.household_roster_members m where m.submission_id=s.submission_id),'[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.read_verified_members(p_evacuee_id bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); e public.evacuees%rowtype; latest_submission bigint; verified_submission bigint; n integer; state text; people jsonb;
begin
 if uid is null then raise exception using errcode='42501',message='Sign in required'; end if;
 if p_evacuee_id is null then
  select * into e from public.evacuees where auth_user_id=uid order by evacuee_id desc limit 1;
 else
  if not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
  select * into e from public.evacuees where evacuee_id=p_evacuee_id;
 end if;
 if not found then raise exception using errcode='P0002',message='Registration not found'; end if;
 select s.submission_id into latest_submission from scansafe_private.household_roster_submissions s where s.evacuee_id=e.evacuee_id order by s.revision desc limit 1;
 select x.source_submission_id into verified_submission from scansafe_private.verified_household_members x where x.evacuee_id=e.evacuee_id limit 1;
 select count(*),coalesce(jsonb_agg(jsonb_build_object('person_id',x.person_id,'full_name',m.full_name,'relationship',m.relationship,'verified_at',x.verified_at) order by m.ordinal),'[]'::jsonb) into n,people
 from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id where x.evacuee_id=e.evacuee_id;
 state:=case when e.approval_status<>'approved' then 'awaiting_registration_approval' when n=0 then 'legacy_verification_required' when verified_submission is distinct from latest_submission or n<>e.group_size or exists(select 1 from scansafe_private.verified_household_members x where x.evacuee_id=e.evacuee_id and (x.group_id is distinct from e.group_id or x.source_submission_id is distinct from verified_submission)) then 'reconciliation_required' else 'verified' end;
 return jsonb_build_object('viewer_id',uid,'evacuee_id',e.evacuee_id,'group_id',e.group_id,'declared_size',e.group_size,'verified_count',n,'state',state,'members',case when e.approval_status='approved' then people else '[]'::jsonb end,'attendance_mode','group_legacy');
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.readmit_verified_household(p_barcode_value text, p_review_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d jsonb; op bigint; gid bigint; eid bigint; prev public.scansafe_operation_stays%rowtype; a public.accommodation_assignments%rowtype; sz integer; current_row bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 op:=public.scansafe_operations_current();d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'readmission_ready' is distinct from 'true' then raise exception 'Readmission not eligible'; end if;
 gid:=(d->>'group_id')::bigint;eid:=(d->>'evacuee_id')::bigint;
 select group_size into sz from public.evacuee_groups where group_id=gid for update;
 perform 1 from public.evacuees where evacuee_id=eid for update;
 perform 1 from public.barcodes where evacuee_id=eid for update;
 d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'readmission_ready' is distinct from 'true' or d->>'review_token' is distinct from p_review_token or (d->>'operation_id')::bigint is distinct from op or sz is distinct from (d->>'group_size')::integer then raise exception using errcode='40001',message='Readmission changed; scan again'; end if;
 select * into prev from public.scansafe_operation_stays where group_id=gid and status='released' and released_at is not null order by released_at desc,stay_id desc limit 1 for update;
 if prev.stay_id is null or now()<prev.released_at+interval '12 hours' then raise exception 'Readmission cooldown active'; end if;
 if prev.operation_id=op then
  select * into a from public.accommodation_assignments where group_id=gid and operation_id=op order by coalesce(completed_at,assigned_at) desc,assignment_id desc limit 1;
  insert into public.scansafe_stay_history(source_stay_id,operation_id,group_id,group_size,full_name,members,arrival_time,departure_time,duration_seconds,space_code,space_name,shelter_name,release_reason)
  values(prev.stay_id,op,gid,prev.group_size,prev.full_name,prev.members,prev.checked_in_at,prev.released_at,case when prev.checked_in_at is not null then greatest(0,extract(epoch from prev.released_at-prev.checked_in_at)::bigint) end,a.space_snapshot->>'space_code',a.space_snapshot->>'space_name',a.space_snapshot->>'shelter_name','Completed before verified household readmission') on conflict(source_stay_id,departure_time) do nothing;
  update public.scansafe_operation_stays set status='admitted',admitted_at=now(),checked_in_at=null,released_at=null,group_size=sz,members=public.scansafe_operations_members(gid) where stay_id=prev.stay_id;
 else
  if exists(select 1 from public.scansafe_operation_stays where operation_id=op and group_id=gid) then raise exception 'Current operation stay requires reconciliation'; end if;
  insert into public.scansafe_operation_stays(operation_id,group_id,group_size,full_name,members,status) values(op,gid,sz,d->>'full_name',public.scansafe_operations_members(gid),'admitted');
 end if;
 update public.evacuees set current_status='registered' where group_id=gid and approval_status='approved' and current_status='released';
 perform public.log_scansafe_audit('verified_household_readmitted','group',gid::text,jsonb_build_object('operation_id',op,'previous_stay_id',prev.stay_id,'previous_release',prev.released_at));
 return scansafe_private.household_attendance_packet(p_barcode_value)||jsonb_build_object('readmission_confirmed',true);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.reconciliation_packet(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; h jsonb; b text; n integer; req jsonb; a text; bc integer;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 select * into e from public.evacuees where evacuee_id=p_evacuee_id;
 if not found then raise exception 'Registration not found';end if;
 h:=scansafe_private.read_verified_members(p_evacuee_id);
 n:=(h->>'verified_count')::integer;
 select count(*) into bc from public.barcodes where evacuee_id=e.evacuee_id and status='active' and nullif(btrim(barcode_value),'') is not null;
 if e.approval_status is distinct from 'approved' or e.group_id is null or e.auth_user_id is null then b:='Approved linked registration required';
 elsif (select count(*) from public.evacuees where group_id=e.group_id)<>1 or (select count(*) from public.evacuees where auth_user_id=e.auth_user_id)<>1 then b:='Ambiguous household or account link';
 elsif bc<>1 then b:='Existing active representative barcode required';
 elsif not exists(select 1 from public.evacuee_groups g where g.group_id=e.group_id and g.group_size=e.group_size) then b:='Group size requires review';
 else b:=scansafe_private.roster_reconciliation_blocker(e.group_id);end if;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.request_id),'[]'::jsonb) into req from (select request_id,category,reason,roster_revision from scansafe_private.household_correction_requests where evacuee_id=e.evacuee_id and group_id=e.group_id and owner_id=e.auth_user_id and status='pending' and category in ('identity','assistance')) q;
 if b is null then
  if n=0 and not e.registration_require_roster then a:='legacy_verification';
  elsif h->>'state'='verified' then a:='same_person_correction';
  else b:='Existing identity mapping requires advanced reconciliation';end if;
 end if;
 return jsonb_build_object('viewer_id',auth.uid(),'evacuee_id',e.evacuee_id,'action',a,'blocker',b,'people',case when a='same_person_correction' then h->'members' else '[]'::jsonb end,'requests',req,'history',(select coalesce(jsonb_agg(to_jsonb(q) order by q.event_id desc),'[]'::jsonb) from (select event_id,action,new_revision,reason,created_at from scansafe_private.roster_reconciliation_events where evacuee_id=e.evacuee_id order by event_id desc limit 20) q));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.record_household_attendance(p_barcode_value text, p_review_token text, p_person_ids uuid[], p_action text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d jsonb; base jsonb; op bigint; gid bigint; eid bigint; st public.scansafe_operation_stays%rowtype; a public.accommodation_assignments%rowtype; reason text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 if p_action is null or p_action not in ('arrival','departure','reentry') or coalesce(cardinality(p_person_ids),0) not between 1 and 50 or array_position(p_person_ids,null) is not null or (select count(distinct x) from unnest(p_person_ids) x)<>cardinality(p_person_ids) then raise exception using errcode='22023',message='Select unique members and valid action'; end if;
 if p_action='departure' and length(reason) not between 1 and 500 then raise exception using errcode='22023',message='Departure reason required'; end if;
 op:=public.scansafe_operations_current();d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'mode' is distinct from 'members' then raise exception 'Household attendance requires reconciliation'; end if;
 gid:=(d->>'group_id')::bigint;eid:=(d->>'evacuee_id')::bigint;
 perform 1 from public.evacuee_groups where group_id=gid for update;
 perform 1 from public.evacuees where evacuee_id=eid for update;
 perform 1 from public.barcodes where evacuee_id=eid for update;
 d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'mode' is distinct from 'members' or d->>'review_token' is distinct from p_review_token or (d->>'operation_id')::bigint is distinct from op then raise exception using errcode='40001',message='Attendance changed. Scan again.'; end if;
 if p_action='arrival' then
  base:=scansafe_private.household_scan_packet(p_barcode_value);
  perform scansafe_private.confirm_member_arrivals(p_barcode_value,base->>'review_token',p_person_ids);
 else
  select * into a from public.accommodation_assignments where group_id=gid and operation_id=op and assignment_status='active' for update;
  select * into st from public.scansafe_operation_stays where group_id=gid and operation_id=op and status='assigned' and released_at is null for update;
  if st.stay_id is null or a.assignment_id is null or a.occupant_count<>st.group_size then raise exception 'Active reservation required'; end if;
  if exists(select 1 from unnest(p_person_ids) id where not exists(select 1 from jsonb_array_elements(d->'members') m where m->>'person_id'=id::text and m->>'arrived_at' is not null and (case when p_action='departure' then m->>'departed_at' is null else m->>'departed_at' is not null end))) then raise exception using errcode='22023',message='Select eligible household members'; end if;
  if p_action='departure' then
   insert into scansafe_private.member_departures(stay_id,person_id,recorded_by,reason) select st.stay_id,id,auth.uid(),reason from unnest(p_person_ids) id;
  else
   delete from scansafe_private.member_departures where stay_id=st.stay_id and person_id=any(p_person_ids);
   update scansafe_private.member_arrivals set assignment_id=a.assignment_id,arrived_at=now(),recorded_by=auth.uid() where stay_id=st.stay_id and person_id=any(p_person_ids);
   if (select count(*) from scansafe_private.member_visits where stay_id=st.stay_id and admission_started_at=st.admitted_at and departed_at is null)=st.group_size then update public.scansafe_operation_stays set checked_in_at=coalesce(checked_in_at,now()) where stay_id=st.stay_id; end if;
  end if;
  perform public.log_scansafe_audit('household_member_'||p_action,'group',gid::text,jsonb_build_object('operation_id',op,'stay_id',st.stay_id,'count',cardinality(p_person_ids),'reason',nullif(reason,'')));
 end if;
 return scansafe_private.household_attendance_packet(p_barcode_value)||jsonb_build_object('confirmed',true,'recorded_count',cardinality(p_person_ids),'action',p_action);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.record_need_fulfillment(p_request_id bigint, p_expected_version integer, p_item_id bigint, p_quantity numeric, p_note text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.need_requests%rowtype; i public.need_request_items%rowtype; op bigint; delivered numeric; v_actor text; v_note text:=btrim(coalesce(p_note,'')); v_method text;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_confirmed is distinct from true or p_quantity is null or p_quantity<=0 or p_quantity>10000 or p_quantity<>round(p_quantity,2) or length(v_note) not between 1 and 500 then raise exception using errcode='22023',message='Confirm actual handover and enter a valid quantity and note';end if;
 op:=public.scansafe_operations_current();
 select * into r from public.need_requests where request_id=p_request_id for update;
 if not found then raise exception 'Request not found';end if;
 if r.version is distinct from p_expected_version then raise exception using errcode='40001',message='Request changed; refresh before recording fulfillment';end if;
 if not r.fulfillment_tracking or r.operation_id is distinct from op or r.status not in ('ready_for_pickup','for_delivery') then raise exception 'Request must be tracked and ready for pickup or delivery';end if;
 if r.assigned_staff_id is null or (auth.uid()<>r.assigned_staff_id and public.current_user_role()<>'admin') or not exists(select 1 from public.profiles where id=r.assigned_staff_id and role in ('admin','staff')) then raise exception using errcode='42501',message='Assigned personnel or administrator required';end if;
 if not exists(select 1 from public.accommodation_assignments a where a.group_id=r.group_id and a.operation_id=op and a.assignment_status='active') then raise exception 'No active household assignment; verify with shelter staff';end if;
 select * into i from public.need_request_items where item_id=p_item_id and request_id=r.request_id;
 if not found then raise exception 'Requested item not found';end if;
 select coalesce(sum(quantity),0) into delivered from scansafe_private.need_item_fulfillments where request_id=r.request_id and item_id=i.item_id;
 if delivered+p_quantity>i.quantity then raise exception using errcode='22023',message='Quantity exceeds remaining requested amount';end if;
 select coalesce(nullif(full_name,''),'Shelter staff') into v_actor from public.profiles where id=auth.uid();
 v_method:=case when r.status='ready_for_pickup' then 'pickup' else 'delivery' end;
 insert into scansafe_private.need_item_fulfillments(request_id,item_id,quantity,method,confirmed_by,actor_name,note,request_version)
 values(r.request_id,i.item_id,p_quantity,v_method,auth.uid(),coalesce(v_actor,'Shelter staff'),v_note,r.version+1);
 perform public.log_scansafe_audit('need_item_fulfilled','need_request',r.request_id::text,jsonb_build_object('item_id',i.item_id,'quantity',p_quantity,'method',v_method,'version',r.version+1));
 if not exists(select 1 from public.need_request_items x where x.request_id=r.request_id and x.quantity<>coalesce((select sum(f.quantity) from scansafe_private.need_item_fulfillments f where f.request_id=r.request_id and f.item_id=x.item_id),0)) then
  return public.scansafe_ops_update_need_base(r.request_id,'provided',r.response,r.version);
 end if;
 update public.need_requests set version=version+1,updated_at=now() where request_id=r.request_id;
 insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
 values(auth.uid(),r.owner_id,'Needs request #'||r.request_id||' partially fulfilled','Staff recorded a partial handover. Check your request for quantities remaining.','info','active','specific','system');
 return public.scansafe_need_request_json(r.request_id);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.registration_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k text; t text; r record;
begin
 if tg_op='INSERT' then
  new.registration_require_roster:=true;
  if new.auth_user_id is null then raise exception using errcode='42501',message='Authenticated registration required'; end if;
  if new.approval_status is distinct from 'pending' then raise exception using errcode='22023',message='New registrations require review'; end if;
 else
  new.registration_require_roster:=old.registration_require_roster;
 end if;
 if tg_op='INSERT' or (new.full_name,new.age,new.gender,new.group_size,new.needs_summary,new.address,new.barangay,new.city,new.valid_id_type,new.valid_id_number,new.contact_number) is distinct from (old.full_name,old.age,old.gender,old.group_size,old.needs_summary,old.address,old.barangay,old.city,old.valid_id_type,old.valid_id_number,old.contact_number) then
  if btrim(coalesce(new.full_name,''))='' or length(btrim(new.full_name))>150 or new.full_name !~ '^[[:alpha:]][[:alpha:] .,''’\-]*$' then raise exception using errcode='22023',message='Check full name'; end if;
  if new.age is null or new.age not between 1 and 120 or new.gender is null or new.gender not in ('Male','Female') or new.group_size is null or new.group_size not between 1 and 50 then raise exception using errcode='22023',message='Check age, gender and household size'; end if;
  if btrim(coalesce(new.address,''))='' or length(new.address)>250 or new.barangay is null or new.barangay not in ('Abangan Norte','Abangan Sur') or new.city is distinct from 'Marilao' then raise exception using errcode='22023',message='Select Abangan Norte or Abangan Sur, Marilao, Bulacan'; end if;
  if length(coalesce(new.needs_summary,''))>500 or (nullif(btrim(new.contact_number),'') is not null and new.contact_number !~ '^09[0-9]{9}$') then raise exception using errcode='22023',message='Check contact number and assistance notes'; end if;
  if new.valid_id_type is null or new.valid_id_type not in ('National ID','Barangay ID','Voter''s ID','Driver''s License','School ID','Senior Citizen ID','PWD ID','Passport','Other Government ID') or new.valid_id_number is null or length(btrim(new.valid_id_number)) not between 2 and 40 then raise exception using errcode='22023',message='Check ID type and number'; end if;
  if new.valid_id_type='National ID' then
   if regexp_replace(new.valid_id_number,'[- ]','','g') !~ '^[0-9]{16}$' then raise exception using errcode='22023',message='National ID card number must contain 16 digits'; end if;
  elsif btrim(new.valid_id_number) !~ '^[A-Za-z0-9][A-Za-z0-9 /-]{1,39}$' then raise exception using errcode='22023',message='Check printed ID number'; end if;
  if tg_op='UPDATE' and old.approval_status='approved' and auth.uid() is not null and old.auth_user_id=auth.uid() then raise exception using errcode='42501',message='Approved registration cannot be overwritten'; end if;
  if tg_op='INSERT' or (new.valid_id_type,new.valid_id_number) is distinct from (old.valid_id_type,old.valid_id_number) then
   t:=lower(btrim(new.valid_id_type)); k:=upper(regexp_replace(new.valid_id_number,'[^A-Za-z0-9]','','g'));
   perform pg_advisory_xact_lock(hashtextextended('scansafe-registration-id:'||t||':'||k,0));
   if exists(select 1 from public.evacuees e where e.evacuee_id is distinct from new.evacuee_id and lower(btrim(e.valid_id_type))=t and upper(regexp_replace(coalesce(e.valid_id_number,''),'[^A-Za-z0-9]','','g'))=k) then raise exception using errcode='23505',message='Registration requires ID review. Contact authorized personnel.'; end if;
  end if;
 end if;
 if new.registration_require_roster and new.approval_status='approved' and (tg_op='INSERT' or old.approval_status is distinct from 'approved') then
  select s.submission_id,s.group_id,s.declared_size into r from scansafe_private.household_roster_submissions s where s.evacuee_id=new.evacuee_id order by s.revision desc limit 1;
  if not found or r.group_id is distinct from new.group_id or r.declared_size is distinct from new.group_size or (select count(*) from scansafe_private.household_roster_members m where m.submission_id=r.submission_id)<>new.group_size then raise exception using errcode='22023',message='Complete the household roster before approval'; end if;
  if not exists(select 1 from public.scansafe_account_media m join storage.objects o on o.bucket_id='scansafe-account-media' and o.name=m.object_path where m.evacuee_id=new.evacuee_id and m.owner_id=new.auth_user_id and m.kind='valid-id') then raise exception using errcode='22023',message='Confirm the private ID image before approval'; end if;
 end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.registration_review_packet(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.release_review(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.accommodation_assignments%rowtype; s public.accommodation_spaces%rowtype;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 select * into a from public.accommodation_assignments where group_id=p_group_id and assignment_status='active';
 if not found or not exists(select 1 from public.scansafe_operations where operation_id=a.operation_id and status='active') or not exists(select 1 from public.scansafe_operation_stays where operation_id=a.operation_id and group_id=p_group_id and status='assigned' and released_at is null) then raise exception using errcode='40001',message='No current assigned shelter stay; refresh the record';end if;
 select * into s from public.accommodation_spaces where space_id=a.space_id;
 if not found or a.occupant_count is null or a.occupant_count<1 then raise exception using errcode='23514',message='Assignment requires reconciliation';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'group_id',a.group_id,'assignment_id',a.assignment_id,'operation_id',a.operation_id,'space_id',a.space_id,'space_code',s.space_code,'space_name',coalesce(s.space_name,s.space_code),'reserved_slots',a.occupant_count);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.release_reviewed(p_group_id bigint, p_expected_assignment bigint, p_expected_operation bigint, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.accommodation_assignments%rowtype; op bigint; d jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_group_id is null or p_expected_assignment is null or p_expected_operation is null or length(btrim(coalesce(p_reason,''))) not between 1 and 500 then raise exception using errcode='22023',message='Reviewed assignment, operation and reason required';end if;
 op:=public.scansafe_operations_current();
 perform 1 from public.evacuee_groups where group_id=p_group_id for update;
 select * into a from public.accommodation_assignments where group_id=p_group_id and assignment_status='active' for update;
 if not found or a.assignment_id is distinct from p_expected_assignment or a.operation_id is distinct from p_expected_operation or a.operation_id is distinct from op then raise exception using errcode='40001',message='Assignment changed; review departure again';end if;
 if not exists(select 1 from public.scansafe_operation_stays where operation_id=op and group_id=p_group_id and status='assigned' and released_at is null) then raise exception using errcode='40001',message='Shelter stay changed; review departure again';end if;
 d:=public.release_scansafe_group(p_group_id,btrim(p_reason));
 if d->>'released' is distinct from 'true' or (d->>'assignment_id')::bigint is distinct from p_expected_assignment or (d->>'group_id')::bigint is distinct from p_group_id then raise exception 'Reviewed release result mismatch';end if;
 return d||jsonb_build_object('viewer_id',auth.uid(),'operation_id',op);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.relief_operations_packet()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'can_manage_stock',public.current_user_role()='admin',
 'operation_id',(select operation_id from public.scansafe_operations where status='active'),
 'shelters',(select coalesce(jsonb_agg(jsonb_build_object('id',shelter_id,'name',shelter_name) order by shelter_id),'[]'::jsonb) from public.shelters),
 'stock',(select coalesce(jsonb_agg(to_jsonb(s) order by shelter_id,category,item_name),'[]'::jsonb) from scansafe_private.relief_stock s),
 'movements',(select coalesce(jsonb_agg(to_jsonb(m)-'actor_id' order by movement_id desc),'[]'::jsonb) from (select * from scansafe_private.relief_stock_movements order by movement_id desc limit 100) m),
 'incidents',(select coalesce(jsonb_agg((to_jsonb(i)-'created_by')||jsonb_build_object('events',(select coalesce(jsonb_agg(to_jsonb(e)-'actor_id' order by event_id),'[]'::jsonb) from scansafe_private.shelter_incident_events e where e.incident_id=i.incident_id)) order by i.incident_id desc),'[]'::jsonb) from (select * from scansafe_private.shelter_incidents order by incident_id desc limit 200) i));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.report_stay_episodes(p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.request_household_correction(p_roster_revision integer, p_category text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; d jsonb; v uuid:=auth.uid(); why text:=btrim(coalesce(p_reason,''));
begin
 if v is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 if p_category is null or p_category not in ('identity','household_size','assistance','barcode','other') or length(why) not between 1 and 500 then raise exception using errcode='22023',message='Choose a correction category and reason';end if;
 if (select count(*) from public.evacuees where auth_user_id=v)<>1 then raise exception 'Registration link requires staff review';end if;
 select * into e from public.evacuees where auth_user_id=v for update;
 d:=scansafe_private.contact_packet(null);
 if p_roster_revision is distinct from (d->>'roster_revision')::integer then raise exception using errcode='40001',message='Roster changed. Refresh first';end if;
 if exists(select 1 from scansafe_private.household_correction_requests where evacuee_id=e.evacuee_id and status='pending') then raise exception using errcode='22023',message='A correction request is already pending';end if;
 insert into scansafe_private.household_correction_requests(evacuee_id,group_id,owner_id,roster_revision,category,reason) values(e.evacuee_id,e.group_id,v,p_roster_revision,p_category,why);
 return scansafe_private.contact_packet(null);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.require_active_personnel(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r text;
begin
 if p_id is null then return;end if;
 select role into r from public.profiles where id=p_id for share;
 if r is null or r not in ('admin','staff') then raise exception using errcode='22023',message='Select an active authorized personnel account';end if;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.require_member_departures_before_release()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (new.status='released' or new.released_at is not null) and old.status<>'released' and exists(select 1 from scansafe_private.member_visits v where v.stay_id=old.stay_id and v.departed_at is null) then raise exception using errcode='22023',message='Record all present member departures before releasing this household or closing the operation'; end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.require_registration_verification()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if new.registration_require_roster and new.approval_status='approved' and old.approval_status is distinct from 'approved' then
  if not exists(select 1 from scansafe_private.registration_verifications v where v.evacuee_id=new.evacuee_id and v.reviewer_id=auth.uid() and v.transaction_id=txid_current()) then raise exception using errcode='42501',message='Complete the administrator verification checklist before approval'; end if;
 end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.reservation_snapshot()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.review_need_priority(p_request_id bigint, p_expected_version integer, p_staff_priority text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.need_requests%rowtype; v_priority text:=lower(btrim(coalesce(p_staff_priority,''))); v_reason text:=btrim(coalesce(p_reason,'')); v_actor text; op bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Only authorized staff may review priority';end if;
 if v_priority not in ('normal','high','urgent') or length(v_reason) not between 1 and 500 then raise exception using errcode='22023',message='Select operational priority and provide a reason (1-500 characters)';end if;
 op:=public.scansafe_operations_current();
 select * into r from public.need_requests where request_id=p_request_id for update;
 if not found then raise exception 'Request not found';end if;
 if p_expected_version is distinct from r.version then raise exception using errcode='40001',message='Request changed. Refresh before reviewing priority';end if;
 if r.operation_id is distinct from op or r.status not in ('pending','preparing','ready_for_pickup','for_delivery') then raise exception using errcode='22023',message='Only active requests in the current operation can be reviewed';end if;
 if r.staff_priority is not distinct from v_priority and r.priority_review_reason is not distinct from v_reason then raise exception using errcode='22023',message='This priority review is already recorded';end if;
 select coalesce(nullif(full_name,''),'Shelter staff') into v_actor from public.profiles where id=auth.uid();
 update public.need_requests set staff_priority=v_priority,priority_review_reason=v_reason,priority_reviewed_by=auth.uid(),priority_reviewed_at=now(),version=version+1,updated_at=now() where request_id=r.request_id;
 insert into scansafe_private.need_priority_reviews(request_id,previous_priority,reviewed_priority,requester_priority,reason,reviewed_by,reviewer_name,request_version)
 values(r.request_id,r.staff_priority,v_priority,r.priority,v_reason,auth.uid(),coalesce(v_actor,'Shelter staff'),r.version+1);
 insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
 values(auth.uid(),r.owner_id,'Needs request #'||r.request_id||' priority reviewed','Staff reviewed your operational request priority. View the request for details. For immediate emergencies, contact shelter personnel directly.','info','active','specific','system');
 perform public.log_scansafe_audit('need_priority_reviewed','need_request',r.request_id::text,jsonb_build_object('previous_priority',r.staff_priority,'reviewed_priority',v_priority,'requester_priority',r.priority,'version',r.version+1));
 return public.scansafe_need_request_json(r.request_id);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.reviewed_manual_assignment(p_group bigint, p_space bigint, p_expected_recommendation bigint, p_expected_capacity integer, p_expected_reserved integer, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end$function$;
