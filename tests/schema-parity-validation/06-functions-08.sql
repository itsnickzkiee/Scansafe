CREATE OR REPLACE FUNCTION scansafe_private.contact_packet(p_evacuee_id bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; u scansafe_private.household_contact_updates%rowtype; r scansafe_private.household_roster_submissions%rowtype; v uuid:=auth.uid(); n text; verified boolean;
begin
 if v is null then raise exception using errcode='42501',message='Sign in required';end if;
 if p_evacuee_id is not null then
  if not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
  select * into e from public.evacuees where evacuee_id=p_evacuee_id;
 else
  if public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
  if (select count(*) from public.evacuees where auth_user_id=v)<>1 then raise exception using errcode='22023',message='Registration link requires staff review';end if;
  select * into e from public.evacuees where auth_user_id=v;
 end if;
 if e.evacuee_id is null or e.group_id is null then raise exception 'Linked registration required';end if;
 select * into r from scansafe_private.household_roster_submissions where evacuee_id=e.evacuee_id order by revision desc limit 1;
 select * into u from scansafe_private.household_contact_updates where evacuee_id=e.evacuee_id order by revision desc limit 1;
 select exists(select 1 from scansafe_private.verified_household_members where evacuee_id=e.evacuee_id) into verified;
 n:=case when u.owner_id=e.auth_user_id and u.group_id=e.group_id and u.roster_revision=coalesce(r.revision,0) then u.primary_contact when r.group_id=e.group_id then r.primary_contact else e.contact_number end;
 return jsonb_build_object('viewer_id',v,'evacuee_id',e.evacuee_id,'contact_revision',coalesce(u.revision,0),'roster_revision',coalesce(r.revision,0),'primary_contact',n,'verified_locked',verified,'can_edit',p_evacuee_id is null,'can_review',p_evacuee_id is not null and public.current_user_role()='admin','requests',(select coalesce(jsonb_agg(to_jsonb(q) order by q.request_id desc),'[]'::jsonb) from (select request_id,category,reason,status,created_at,reviewed_at,review_note,roster_revision from scansafe_private.household_correction_requests where evacuee_id=e.evacuee_id and group_id=e.group_id and owner_id=e.auth_user_id order by request_id desc limit 20) q));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.create_relief_stock(p_shelter bigint, p_category text, p_item text, p_unit text, p_low numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare id bigint; name text:=regexp_replace(btrim(coalesce(p_item,'')),'[[:space:]]+',' ','g'); u text:=regexp_replace(btrim(coalesce(p_unit,'')),'[[:space:]]+',' ','g');
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_category is null or p_category not in ('food','water','hygiene','bedding','baby') or length(name) not between 1 and 100 or length(u) not between 1 and 30 or p_low is null or p_low<0 or p_low>1000000 or p_low<>round(p_low,2) then raise exception 'Invalid catalog item';end if;
 insert into scansafe_private.relief_stock(shelter_id,category,item_name,item_key,unit,unit_key,low_threshold) values(p_shelter,p_category,name,lower(name),u,lower(u),p_low) returning stock_id into id;
 perform public.log_scansafe_audit('relief_stock_created','stock',id::text,jsonb_build_object('shelter_id',p_shelter));
 return jsonb_build_object('viewer_id',auth.uid(),'stock_id',id,'quantity',0);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.create_shelter_incident(p_shelter bigint, p_category text, p_summary text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op bigint; id bigint; v_actor text; note text:=btrim(coalesce(p_summary,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff required';end if;
 if p_category is null or p_category not in ('medical_referral','facility','sanitation','safety','other') or length(note) not between 1 and 500 then raise exception 'Select category and provide operational summary';end if;
 op:=public.scansafe_operations_current();select full_name into v_actor from public.profiles p where p.id=auth.uid();
 insert into scansafe_private.shelter_incidents(operation_id,shelter_id,category,summary,created_by,creator_name) values(op,p_shelter,p_category,note,auth.uid(),coalesce(v_actor,'Shelter staff')) returning incident_id into id;
 insert into scansafe_private.shelter_incident_events(incident_id,status,note,actor_id,actor_name) values(id,'reported',note,auth.uid(),coalesce(v_actor,'Shelter staff'));
 perform public.log_scansafe_audit('shelter_incident_reported','incident',id::text,jsonb_build_object('category',p_category,'shelter_id',p_shelter));
 return jsonb_build_object('viewer_id',auth.uid(),'incident_id',id,'status','reported','version',1);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.deduct_relief_on_handover()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare i public.need_request_items%rowtype; s scansafe_private.relief_stock%rowtype; sid bigint;
begin
 select * into i from public.need_request_items where item_id=new.item_id and request_id=new.request_id;
 if not found then raise exception 'Request item not found';end if;
 if i.category not in ('food','water','hygiene','bedding','baby') then return new;end if;
 select a_space.shelter_id into sid from public.need_requests r join public.accommodation_assignments a on a.group_id=r.group_id and a.operation_id=r.operation_id and a.assignment_status='active' join public.accommodation_spaces a_space on a_space.space_id=a.space_id where r.request_id=new.request_id for share of a;
 if sid is null then raise exception 'Current shelter assignment required';end if;
 select * into s from scansafe_private.relief_stock where shelter_id=sid and category=i.category and item_key=lower(regexp_replace(btrim(i.item_name),'[[:space:]]+',' ','g')) and unit_key=lower(regexp_replace(btrim(i.unit),'[[:space:]]+',' ','g')) for update;
 if not found then raise exception using errcode='22023',message='No exact relief catalog match. Ask administrator to register and receive the actual stock before recording handover';end if;
 if s.quantity<new.quantity then raise exception using errcode='22023',message='Insufficient relief stock; record actual incoming stock before handover confirmation';end if;
 update scansafe_private.relief_stock set quantity=quantity-new.quantity,version=version+1 where stock_id=s.stock_id;
 insert into scansafe_private.relief_stock_movements(stock_id,movement_type,quantity_delta,balance_after,reason,fulfillment_id,actor_id,actor_name)
 values(s.stock_id,'fulfillment',-new.quantity,s.quantity-new.quantity,'Confirmed request item handover',new.fulfillment_id,new.confirmed_by,new.actor_name);
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.designate_support(p_staff_id uuid, p_hours integer, p_reason text, p_expected_duty bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id bigint; prior bigint; t text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_hours is null or p_hours not between 1 and 12 or length(t) not between 1 and 300 then raise exception 'Enter valid duty duration and reason';end if;
 perform pg_advisory_xact_lock(1363433501::bigint);
 select duty_id into prior from scansafe_private.support_duty order by duty_id desc limit 1;
 if prior is distinct from p_expected_duty then raise exception using errcode='40001',message='Support designation changed; refresh';end if;
 if not exists(select 1 from public.profiles where id=p_staff_id and role in ('admin','staff')) then raise exception 'Select current staff account';end if;
 insert into scansafe_private.support_duty(staff_id,ends_at,assigned_by,reason) values(p_staff_id,now()+make_interval(hours=>p_hours),auth.uid(),t) returning duty_id into v_id;
 perform public.log_scansafe_audit('support_contact_designated','support',v_id::text,jsonb_build_object('staff_id',p_staff_id,'hours',p_hours));
 return scansafe_private.support_contact_packet();
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.edit_empty_space_capacity(p_space bigint, p_expected_capacity integer, p_capacity integer, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.enqueue_sms(p_notification bigint, p_owner uuid, p_kind text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 insert into scansafe_private.sms_outbox(notification_id,owner_id,consent_at,kind,expires_at)
 select p_notification,p.owner_id,p.updated_at,p_kind,now()+case when p_kind='urgent' then interval '2 hours' else interval '24 hours' end
 from scansafe_private.sms_preferences p where p.owner_id=p_owner and p.enabled and p.number=scansafe_private.sms_number(p_owner)
 on conflict(notification_id,owner_id) do nothing;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.finish_sms(p_id bigint, p_token uuid, p_status text, p_provider_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if p_status is null or p_status not in ('provider_queued','provider_pending','network_sent','failed','refunded','uncertain') or (p_provider_id is not null and p_provider_id !~ '^[0-9]{1,30}$') or (p_status in ('provider_queued','provider_pending','network_sent','refunded') and p_provider_id is null) then raise exception 'Invalid provider receipt';end if;
 update scansafe_private.sms_outbox set status=p_status,provider_id=p_provider_id,updated_at=now() where sms_id=p_id and status='processing' and claim_token=p_token;
 if not found then raise exception using errcode='40001',message='SMS claim no longer valid';end if;
 return jsonb_build_object('sms_id',p_id,'status',p_status);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.group_suitability(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

CREATE OR REPLACE FUNCTION scansafe_private.guard_need_fulfillment_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not old.fulfillment_tracking or new.status is not distinct from old.status or new.status='cancelled' then return new;end if;
 if auth.uid() is null or not coalesce(public.is_staff(),false) or old.assigned_staff_id is null or (auth.uid()<>old.assigned_staff_id and public.current_user_role()<>'admin') or not exists(select 1 from public.profiles where id=old.assigned_staff_id and role in ('admin','staff')) then raise exception using errcode='42501',message='Assign responsible personnel before updating tracked fulfillment';end if;
 if new.status='provided' and (not exists(select 1 from public.need_request_items where request_id=old.request_id) or exists(select 1 from public.need_request_items i where i.request_id=old.request_id and i.quantity<>coalesce((select sum(f.quantity) from scansafe_private.need_item_fulfillments f where f.request_id=i.request_id and f.item_id=i.item_id),0))) then raise exception using errcode='22023',message='Record all delivered or collected quantities before completing the request';end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.guard_personnel_duty_assignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if new.cancelled_at is null and new.ends_at>now() then perform scansafe_private.require_active_personnel(new.staff_id);end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.guard_personnel_household_link()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r text;
begin
 if new.auth_user_id is not null and (tg_op='INSERT' or new.auth_user_id is distinct from old.auth_user_id) then
  select role into r from public.profiles where id=new.auth_user_id for share;
  if r is distinct from 'evacuee' then raise exception using errcode='42501',message='Only an evacuee profile may be linked to a household';end if;
 end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.guard_personnel_need_assignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if new.assigned_staff_id is not null and new.status in ('pending','preparing','ready_for_pickup','for_delivery') and (tg_op='INSERT' or new.assigned_staff_id is distinct from old.assigned_staff_id or new.status is distinct from old.status) then perform scansafe_private.require_active_personnel(new.assigned_staff_id);end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.guard_personnel_role()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if new.role is not distinct from old.role then return new;end if;
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' or new.id=auth.uid() or not exists(select 1 from scansafe_private.personnel_access_events x where x.account_id=old.id and x.actor_id=auth.uid() and x.transaction_id=txid_current() and x.from_role=old.role and x.to_role=new.role) then raise exception using errcode='42501',message='Role changes require authorized personnel lifecycle review';end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.guard_support_assignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if new.ends_at>now() then perform scansafe_private.require_active_personnel(new.staff_id);end if;
 return new;
end$function$;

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
 return d||jsonb_build_object('members',people,'review_token',md5((d->>'review_token')||people::text));
end$function$;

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

CREATE OR REPLACE FUNCTION scansafe_private.issue_verified_member_identities()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v scansafe_private.registration_verifications%rowtype; s scansafe_private.household_roster_submissions%rowtype;
begin
 if new.approval_status is distinct from 'approved' or old.approval_status is not distinct from 'approved' then return new; end if;
 select * into v from scansafe_private.registration_verifications x where x.evacuee_id=new.evacuee_id and x.reviewer_id=auth.uid() and x.transaction_id=txid_current() order by x.verification_id desc limit 1;
 if not found then
  if new.registration_require_roster then raise exception 'Verified roster required before issuing individual identities'; end if;
  return new;
 end if;
 select * into s from scansafe_private.household_roster_submissions x where x.evacuee_id=new.evacuee_id and x.revision=v.roster_revision;
 if not found or s.group_id is distinct from new.group_id or s.declared_size is distinct from new.group_size then raise exception 'Verified roster no longer matches the registration'; end if;
 if exists(select 1 from scansafe_private.verified_household_members x where x.evacuee_id=new.evacuee_id and x.source_submission_id<>s.submission_id) then raise exception 'Existing member identities require authorized reconciliation'; end if;
 insert into scansafe_private.verified_household_members(evacuee_id,group_id,source_member_id,source_submission_id,verification_id)
 select new.evacuee_id,new.group_id,m.member_id,s.submission_id,v.verification_id from scansafe_private.household_roster_members m where m.submission_id=s.submission_id
 on conflict(source_member_id) do nothing;
 if (select count(*) from scansafe_private.verified_household_members x where x.evacuee_id=new.evacuee_id and x.source_submission_id=s.submission_id)<>new.group_size then raise exception 'Verified individual identity count does not match group size'; end if;
 return new;
end $function$;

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
  insert into scansafe_private.member_visits(stay_id,admission_started_at,person_id,assignment_id,arrived_at,arrived_by) values(new.stay_id,epoch,new.person_id,new.assignment_id,new.arrived_at,new.recorded_by);
 else
  update scansafe_private.member_visits set departed_at=new.departed_at,departed_by=new.recorded_by,departure_reason=new.reason where stay_id=new.stay_id and person_id=new.person_id and departed_at is null;
  get diagnostics n=row_count;
  if n<>1 then raise exception 'Exactly one open visit required for departure'; end if;
 end if;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.log_report_filters(p_report_type text, p_format text, p_start date, p_end date, p_shelter text, p_snapshot boolean)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rid bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_report_type is null or p_report_type not in ('Overview','Evacuee Analytics','Shelter Analytics','Needs Analytics','Stay History','Attendance Analytics','Operational Analytics') or p_format is null or p_format not in ('csv','pdf') or (p_start is not null and p_end is not null and p_start>p_end) or p_snapshot is null or length(coalesce(p_shelter,''))>200 then raise exception using errcode='22023',message='Invalid report filters';end if;
 if p_report_type in ('Needs Analytics','Attendance Analytics','Operational Analytics') and nullif(btrim(p_shelter),'') is not null then raise exception 'This report is all-shelters';end if;
 if p_report_type='Shelter Analytics' and (p_start is not null or p_end is not null or not p_snapshot) then raise exception 'Shelter report is a current snapshot';end if;
 insert into public.report_exports(report_name,report_type,format,date_start,date_end,generated_by,filters_verified,shelter_filter,snapshot_only)
 values('ScanSafe - '||p_report_type,p_report_type,p_format,p_start,p_end,auth.uid(),true,nullif(btrim(p_shelter),''),p_snapshot) returning report_id into rid;
 return rid;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.management_packet()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'can_manage',public.current_user_role()='admin','settings',(select jsonb_build_object('advisory_percent',advisory_percent,'version',version,'updated_at',updated_at) from scansafe_private.operational_settings where singleton),
 'spaces',(select coalesce(jsonb_agg(jsonb_build_object('space_id',s.space_id,'shelter_id',s.shelter_id,'space_name',coalesce(s.space_name,s.space_code),'space_code',s.space_code,'capacity',s.capacity,'reserved',s.current_occupancy,'status',s.status,'active_assignments',(select count(*) from public.accommodation_assignments a where a.space_id=s.space_id and a.assignment_status='active')) order by s.shelter_id,s.space_code),'[]'::jsonb) from public.accommodation_spaces s),
 'shelters',(select coalesce(jsonb_agg(jsonb_build_object('id',shelter_id,'name',shelter_name) order by shelter_id),'[]'::jsonb) from public.shelters),
 'personnel',case when public.current_user_role()='admin' then (select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',full_name,'role',role) order by full_name,id),'[]'::jsonb) from public.profiles where role in ('admin','staff')) else '[]'::jsonb end,
 'duties',(select coalesce(jsonb_agg(to_jsonb(d)-'created_by'-'cancelled_by' order by d.starts_at desc,d.duty_id desc),'[]'::jsonb) from (select * from scansafe_private.personnel_duties where public.current_user_role()='admin' or staff_id=auth.uid() order by starts_at desc,duty_id desc limit 200) d));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.move_relief_stock(p_stock bigint, p_version integer, p_delta numeric, p_type text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s scansafe_private.relief_stock%rowtype; v_actor text; v_reason text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_type is null or p_type not in ('receipt','adjustment') or p_delta is null or p_delta=0 or abs(p_delta)>1000000 or p_delta<>round(p_delta,2) or (p_type='receipt' and p_delta<0) or length(v_reason) not between 1 and 500 then raise exception 'Valid quantity and reason required';end if;
 select * into s from scansafe_private.relief_stock where stock_id=p_stock for update;
 if not found or s.version is distinct from p_version then raise exception using errcode='40001',message='Stock changed; refresh';end if;
 if s.quantity+p_delta<0 then raise exception 'Insufficient stock';end if;
 select full_name into v_actor from public.profiles where id=auth.uid();
 update scansafe_private.relief_stock set quantity=quantity+p_delta,version=version+1 where stock_id=p_stock;
 insert into scansafe_private.relief_stock_movements(stock_id,movement_type,quantity_delta,balance_after,reason,actor_id,actor_name) values(p_stock,p_type,p_delta,s.quantity+p_delta,v_reason,auth.uid(),coalesce(v_actor,'Administrator'));
 perform public.log_scansafe_audit('relief_stock_moved','stock',p_stock::text,jsonb_build_object('type',p_type,'delta',p_delta));
 return jsonb_build_object('viewer_id',auth.uid(),'stock_id',p_stock,'quantity',s.quantity+p_delta,'version',s.version+1);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.need_staff_options()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'can_assign',public.current_user_role()='admin','personnel',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',full_name,'role',role) order by full_name,id),'[]'::jsonb) from public.profiles where role in ('admin','staff')));
end$function$;
