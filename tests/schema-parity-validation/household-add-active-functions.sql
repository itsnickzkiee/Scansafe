-- Read-only captured production function definitions for isolated fixture.
CREATE OR REPLACE FUNCTION public.scansafe_operations_members(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('evacuee_id',e.evacuee_id,
    'full_name',e.full_name,'auth_user_id',e.auth_user_id,'approval_status',e.approval_status,
    'current_status',e.current_status) order by e.evacuee_id),'[]'::jsonb)
  from public.evacuees e where e.group_id=p_group_id;
$function$;
CREATE OR REPLACE FUNCTION public.scansafe_operations_group(p_group_id bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_operation bigint:=public.scansafe_operations_current();
begin
  if exists(select 1 from public.scansafe_operation_stays
    where operation_id=v_operation and group_id=p_group_id and status='released')
    or exists(select 1 from public.evacuees where group_id=p_group_id
      and approval_status='approved' and lower(replace(coalesce(current_status,''),'-','_'))='released') then
    raise exception 'This group has been released. Use Readmit Group for a new operation before assigning again.';
  end if;
  if not exists(select 1 from public.evacuees e join public.barcodes b on b.evacuee_id=e.evacuee_id
    where e.group_id=p_group_id and e.approval_status='approved' and b.status='active') then
    raise exception 'An approved registration and active barcode are required for assignment';
  end if;
  return v_operation;
end;
$function$;
CREATE OR REPLACE FUNCTION public.scansafe_operations_current()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_id bigint;
begin
  perform pg_advisory_xact_lock_shared(1363433499::bigint);
  select operation_id into v_id from public.scansafe_operations where status='active';
  if v_id is null then
    raise exception using errcode='P5503',message='No active evacuation operation. An administrator must start an operation before assigning accommodation.';
  end if;
  return v_id;
end;
$function$;
CREATE OR REPLACE FUNCTION public.scansafe_operations_assignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_operation bigint; v_size integer;
begin
  if tg_op='UPDATE' then
    if new.operation_id is distinct from old.operation_id or new.occupant_count is distinct from old.occupant_count
      or new.space_snapshot is distinct from old.space_snapshot
      or new.group_id is distinct from old.group_id or new.space_id is distinct from old.space_id then
      raise exception 'Assignment history is immutable. Use a new assignment for a transfer.';
    end if;
    if new.assignment_status='active' and old.assignment_status is distinct from 'active' then
      raise exception 'A completed assignment cannot be reactivated. Create a new stay.';
    end if;
    if old.assignment_status='active' and new.assignment_status is distinct from 'active' then
      new.completed_at:=coalesce(new.completed_at,now());
    end if;
    return new;
  end if;
  if new.assignment_status is distinct from 'active' then return new; end if;
  v_operation:=public.scansafe_operations_group(new.group_id);
  select group_size into v_size from public.evacuee_groups where group_id=new.group_id;
  if coalesce(v_size,0)<1 then raise exception 'A positive group size is required'; end if;
  if new.operation_id is not null and new.operation_id<>v_operation then raise exception 'The operation changed. Refresh before assigning.'; end if;
  new.operation_id:=v_operation; new.occupant_count:=v_size;
  select jsonb_build_object('space_code',s.space_code,'space_name',coalesce(s.space_name,s.space_code),
    'shelter_name',sh.shelter_name) into new.space_snapshot
  from public.accommodation_spaces s left join public.shelters sh on sh.shelter_id=s.shelter_id where s.space_id=new.space_id;
  insert into public.scansafe_operation_stays(operation_id,group_id,group_size,full_name,members,status)
  values(v_operation,new.group_id,v_size,
    coalesce((select full_name from public.evacuees where group_id=new.group_id order by evacuee_id limit 1),'Evacuee group'),
    public.scansafe_operations_members(new.group_id),'assigned')
  on conflict(operation_id,group_id) do update set status='assigned',
    group_size=case when scansafe_operation_stays.status='admitted' then excluded.group_size else scansafe_operation_stays.group_size end,
    members=case when scansafe_operation_stays.status='admitted' then excluded.members else scansafe_operation_stays.members end
    where public.scansafe_operation_stays.status<>'released';
  return new;
end;
$function$;
CREATE OR REPLACE FUNCTION scansafe_private.household_scan_packet(p_barcode_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v text:=btrim(coalesce(p_barcode_value,'')); e public.evacuees%rowtype; b public.barcodes%rowtype; st public.scansafe_operation_stays%rowtype; a public.accommodation_assignments%rowtype; ids bigint[]; op bigint; members jsonb; roster jsonb; mode text; msg text; token text;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 if length(v) not between 1 and 200 then raise exception using errcode='22023',message='Invalid barcode length'; end if;
 select array_agg(distinct z.barcode_id) into ids from (select barcode_id from public.barcodes where barcode_value=v union select barcode_id from public.scansafe_barcode_aliases where barcode_value=v) z;
 if coalesce(cardinality(ids),0)<>1 then return jsonb_build_object('valid',false,'mode','invalid','message','Barcode not found or ambiguous','viewer_id',auth.uid()); end if;
 select * into b from public.barcodes where barcode_id=ids[1];
 select * into e from public.evacuees where evacuee_id=b.evacuee_id;
 if b.status is distinct from 'active' or e.approval_status is distinct from 'approved' or e.group_id is null then return jsonb_build_object('valid',false,'mode','invalid','message','Active barcode and approved linked registration required','viewer_id',auth.uid()); end if;
 select operation_id into op from public.scansafe_operations where status='active';
 select * into st from public.scansafe_operation_stays where operation_id=op and group_id=e.group_id;
 select * into a from public.accommodation_assignments where operation_id=op and group_id=e.group_id and assignment_status='active' order by assignment_id desc limit 1;
 roster:=scansafe_private.read_verified_members(e.evacuee_id);
 if op is null then mode:='blocked';msg:='No active evacuation operation.';
 elsif exists(select 1 from split_stage.reservations z where z.group_id=e.group_id and z.operation_id=op and z.status<>'released') then mode:='blocked';msg:='Managed household requires the unified attendance workflow. Do not use legacy check-in.';
 elsif not e.registration_require_roster and roster->>'state'='legacy_verification_required' then mode:='legacy';msg:='Legacy group record: individual identities not verified. Use the existing whole-group process only if all members are present.';
 elsif roster->>'state'<>'verified' then mode:='blocked';msg:='Verified household identities require staff reconciliation.';
 elsif e.current_status='released' or st.status='released' then mode:='blocked';msg:='Released household requires authorized readmission before member arrivals.';
 elsif st.checked_in_at is not null and not exists(select 1 from scansafe_private.member_arrivals where stay_id=st.stay_id) then mode:='blocked';msg:='Existing group check-in requires reconciliation; do not infer individual arrivals.';
 elsif not exists(select 1 from public.evacuee_groups g where g.group_id=e.group_id and g.group_size=e.group_size) or exists(select 1 from public.accommodation_assignments x where x.group_id=e.group_id and x.assignment_status='active' and x.operation_id is distinct from op) then mode:='blocked';msg:='Group or accommodation requires reconciliation.';
 else mode:='members';msg:='Barcode verified. Select only people physically present.';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('person_id',x.person_id,'full_name',m.full_name,'relationship',m.relationship,'arrived_at',r.arrived_at) order by m.ordinal),'[]'::jsonb) into members from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id left join scansafe_private.member_arrivals r on r.person_id=x.person_id and r.stay_id=st.stay_id where x.evacuee_id=e.evacuee_id;
 token:=md5(jsonb_build_object('barcode_id',b.barcode_id,'operation',op,'stay',st.stay_id,'assignment',a.assignment_id,'mode',mode,'members',members,'size',e.group_size)::text);
 return jsonb_build_object('valid',true,'viewer_id',auth.uid(),'mode',mode,'message',msg,'evacuee_id',e.evacuee_id,'group_id',e.group_id,'full_name',e.full_name,'group_size',e.group_size,'operation_id',op,'review_token',token,'members',members,'reserved_capacity',coalesce(a.occupant_count,0),'space_name',(select coalesce(s.space_name,s.space_code) from public.accommodation_spaces s where s.space_id=a.space_id));
end $function$;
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
CREATE OR REPLACE FUNCTION scansafe_private.guard_assignment_suitability()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d jsonb; s public.accommodation_spaces%rowtype;
begin
 if new.assignment_status<>'active' then return new;end if;
 d:=scansafe_private.group_suitability(new.group_id);
 if d->>'roster_state'='reconciliation_required' then raise exception using errcode='22023',message='Verified roster requires reconciliation before allocation';end if;
 select * into s from public.accommodation_spaces where space_id=new.space_id for update;
 if not found or s.status='inactive' or not ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')) then raise exception 'Destination is not an eligible accommodation space';end if;
 if (d->>'requires_accessibility')::boolean and not coalesce(s.accessible,false) then raise exception using errcode='22023',message='This household requires accessible accommodation';end if;
 return new;
end$function$;
CREATE OR REPLACE FUNCTION scansafe_private.assert_space_reservations(p_space bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.accommodation_spaces%rowtype; n bigint;
begin
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found then raise exception 'Space missing';end if;
 select coalesce(sum(reserved_slots),0) into n from scansafe_private.active_reservation_ledger where space_id=p_space;
 if s.current_occupancy<>n or n>s.capacity or n<0 or (s.status='inactive' and n<>0) then raise exception using errcode='23514',message='Combined reservation mismatch';end if;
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
CREATE OR REPLACE FUNCTION scansafe_private.guard_household_group_checkin()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if new.checked_in_at is not null and (tg_op='INSERT' or old.checked_in_at is null) and (exists(select 1 from public.evacuees e where e.group_id=new.group_id and e.registration_require_roster) or exists(select 1 from scansafe_private.verified_household_members where group_id=new.group_id)) then
  if (select count(*) from scansafe_private.member_visits v join scansafe_private.verified_household_members x on x.person_id=v.person_id where v.stay_id=new.stay_id and v.admission_started_at=new.admitted_at and v.departed_at is null and x.group_id=new.group_id)<>new.group_size then raise exception using errcode='22023',message='Use household member attendance selection before group check-in'; end if;
 end if;
 return new;
end$function$;
CREATE OR REPLACE FUNCTION scansafe_private.log_member_visit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare epoch timestamptz; n integer;
begin
 if tg_table_name='member_arrivals' then
  select admitted_at into epoch from public.scansafe_operation_stays where stay_id=new.stay_id and status='assigned' and released_at is null;
  if epoch is null then raise exception 'Active stay required for member visit'; end if;
  insert into scansafe_private.member_visits(stay_id,admission_started_at,person_id,assignment_id,split_reservation_id,arrived_at,arrived_by) values(new.stay_id,epoch,new.person_id,new.assignment_id,new.split_reservation_id,new.arrived_at,new.recorded_by);
 else
  update scansafe_private.member_visits set departed_at=new.departed_at,departed_by=new.recorded_by,departure_reason=new.reason where stay_id=new.stay_id and person_id=new.person_id and departed_at is null;
  get diagnostics n=row_count;
  if n<>1 then raise exception 'Exactly one open visit required for departure'; end if;
 end if;
 return new;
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
  raise exception using errcode='P5504',message='First arrival requires the ILP allocation endpoint. Refresh to the current ScanSafe client.';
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
CREATE OR REPLACE FUNCTION scansafe_private.household_attendance_packet(p_barcode_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d jsonb; sid bigint; people jsonb; latest public.scansafe_operation_stays%rowtype; roster jsonb; ready boolean;
begin
 d:=scansafe_private.household_scan_packet(p_barcode_value);
 if d->>'mode'='blocked' and d->>'valid'='true' and d->>'operation_id' is not null then
  roster:=scansafe_private.read_verified_members((d->>'evacuee_id')::bigint);
  select * into latest from public.scansafe_operation_stays where group_id=(d->>'group_id')::bigint and status='released' and released_at is not null order by released_at desc,stay_id desc limit 1;
  if roster->>'state'='verified' and latest.stay_id is not null and exists(select 1 from public.evacuees where evacuee_id=(d->>'evacuee_id')::bigint and current_status='released') and not exists(select 1 from public.accommodation_assignments where group_id=latest.group_id and assignment_status='active') and not exists(select 1 from scansafe_private.member_visits v join public.scansafe_operation_stays s on s.stay_id=v.stay_id where s.group_id=latest.group_id and v.departed_at is null) then
   ready:=now()>=latest.released_at+interval '12 hours';
   return d||jsonb_build_object('readmission_ready',ready,'cooldown_until',latest.released_at+interval '12 hours','review_token',md5((d->>'review_token')||latest.stay_id::text||latest.released_at::text||ready::text),'message',case when ready then 'Eligible for confirmed household readmission. No member arrival is inferred.' else 'Automatic readmission cooldown is active. Refer urgent shelter needs to authorized personnel.' end);
  end if;
 end if;
 if d->>'mode' is distinct from 'members' then return d; end if;
 select stay_id into sid from public.scansafe_operation_stays where operation_id=(d->>'operation_id')::bigint and group_id=(d->>'group_id')::bigint;
 select coalesce(jsonb_agg(m.value||jsonb_build_object('departed_at',x.departed_at) order by m.ordinality),'[]'::jsonb) into people
 from jsonb_array_elements(d->'members') with ordinality m(value,ordinality)
 left join scansafe_private.member_departures x on x.stay_id=sid and x.person_id=(m.value->>'person_id')::uuid;
 return d||jsonb_build_object('members',people,'review_token',md5((d->>'review_token')||people::text),
 'space_id',(select a.space_id from public.accommodation_assignments a
 where a.group_id=(d->>'group_id')::bigint and a.operation_id=(d->>'operation_id')::bigint
 and a.assignment_status='active' and a.occupant_count=(d->>'group_size')::integer));
end$function$;
CREATE OR REPLACE FUNCTION public.sync_space_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if new.current_occupancy >= new.capacity then
    new.status := 'full';
  elsif new.current_occupancy >= ceil(new.capacity * 0.8) then
    new.status := 'near_full';
  elsif new.status <> 'inactive' then
    new.status := 'available';
  end if;
  return new;
end;
$function$;
CREATE OR REPLACE FUNCTION public.notify_scansafe_assignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  sname text;
begin
  if new.assignment_status='active' then
    select coalesce(space_name,space_code)
      into sname
    from public.accommodation_spaces
    where space_id=new.space_id;

    insert into public.notifications(
      created_by,recipient_id,title,message,notification_level,
      status,audience,category
    )
    select
      new.assigned_by,e.auth_user_id,
      'Accommodation Assignment',
      'Your group has been assigned to ' || coalesce(sname,'an accommodation space') || '.',
      'info','active','specific','accommodation'
    from public.evacuees e
    where e.group_id=new.group_id
      and e.auth_user_id is not null;
  end if;

  return new;
end;
$function$;
CREATE OR REPLACE FUNCTION split_stage.guard_whole()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if new.assignment_status='active' and exists(select 1 from split_stage.reservations where group_id=new.group_id and status='split') then raise exception using errcode='23505',message='Active split reservation exists';end if;
 return new;
end$function$;
CREATE OR REPLACE FUNCTION split_stage.guard_managed_whole()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if old.assignment_status='active' and new.assignment_status<>'active' and exists(select 1 from split_stage.reservations where whole_assignment_id=old.assignment_id and status='reunified') then raise exception using errcode='22023',message='Managed reservation requires unified lifecycle action';end if;
 return new;
end$function$;
CREATE OR REPLACE FUNCTION split_stage.guard_stay_release()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if old.status<>'released' and new.status='released' and exists(select 1 from split_stage.reservations where operation_id=old.operation_id and group_id=old.group_id and status<>'released') then raise exception using errcode='22023',message='Use managed release before closing stay';end if;
 return new;
end$function$;
