CREATE OR REPLACE FUNCTION scansafe_private.roster_contact_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if new.primary_contact !~ '^09[0-9]{9}$' or (new.alternate_contact is not null and new.alternate_contact !~ '^09[0-9]{9}$') or (new.emergency_contact is not null and new.emergency_contact !~ '^09[0-9]{9}$') then raise exception using errcode='22023',message='Use 11-digit mobile numbers starting with 09'; end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.roster_reconciliation_blocker(p_group bigint)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if exists(select 1 from public.accommodation_assignments where group_id=p_group) or exists(select 1 from public.scansafe_operation_stays where group_id=p_group) or exists(select 1 from public.scansafe_stay_history where group_id=p_group) or exists(select 1 from public.need_requests where group_id=p_group) or exists(select 1 from scansafe_private.household_split_proposals where group_id=p_group) or exists(select 1 from public.scan_logs l join public.barcodes b on b.barcode_id=l.barcode_id join public.evacuees e on e.evacuee_id=b.evacuee_id where e.group_id=p_group) or exists(select 1 from scansafe_private.verified_household_members x where x.group_id=p_group and (exists(select 1 from scansafe_private.member_visits v where v.person_id=x.person_id) or exists(select 1 from scansafe_private.member_arrivals a where a.person_id=x.person_id) or exists(select 1 from scansafe_private.member_departures d where d.person_id=x.person_id))) then return 'Operational history exists; advanced reconciliation is required';end if;
 return null;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.save_accommodation_plan(p_id bigint, p_version integer, p_kind text, p_parent bigint, p_shelter bigint, p_code text, p_name text, p_location text, p_capacity integer, p_type text, p_accessible boolean, p_reason text, p_archive boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare oldrow scansafe_private.accommodation_plans%rowtype; r scansafe_private.accommodation_plans%rowtype; why text:=btrim(coalesce(p_reason,'')); c text:=upper(btrim(coalesce(p_code,''))); nm text:=btrim(coalesce(p_name,'')); loc text:=btrim(coalesce(p_location,'')); act text;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if length(why) not between 1 and 300 or p_archive is null then raise exception using errcode='22023',message='Record a planning reason';end if;
 -- Serialize catalog hierarchy edits, not operational allocation.
 perform pg_advisory_xact_lock(1363433560::bigint);
 if p_id is not null then
  select * into oldrow from scansafe_private.accommodation_plans where plan_id=p_id for update;
  if not found or oldrow.version is distinct from p_version or oldrow.archived then raise exception using errcode='40001',message='Plan changed or archived; refresh';end if;
  if p_kind is distinct from oldrow.kind or p_parent is distinct from oldrow.parent_id or p_shelter is distinct from oldrow.live_shelter_id then raise exception 'Draft hierarchy cannot be moved; archive and recreate';end if;
 elsif p_version is distinct from 0 or p_archive then raise exception 'Invalid new draft revision';end if;
 if p_archive then
  if exists(select 1 from scansafe_private.accommodation_plans where parent_id=p_id and not archived) then raise exception using errcode='22023',message='Archive child drafts first';end if;
  update scansafe_private.accommodation_plans set archived=true,version=version+1,updated_by=auth.uid(),updated_at=now() where plan_id=p_id returning * into r;
  act:='archive';
 else
  if p_kind is null or p_kind not in ('shelter','floor','space') or c !~ '^[A-Z0-9][A-Z0-9_-]{0,29}$' or length(nm) not between 1 and 150 or length(loc) not between 1 and 250 then raise exception using errcode='22023',message='Check code, name and location';end if;
  if p_kind='shelter' then
   if p_parent is not null or p_shelter is not null then raise exception 'Shelter must be a root draft';end if;
  elsif p_kind='floor' then
   if (p_parent is null)=(p_shelter is null) or (p_parent is not null and not exists(select 1 from scansafe_private.accommodation_plans where plan_id=p_parent and kind='shelter' and not archived)) or (p_shelter is not null and not exists(select 1 from public.shelters where shelter_id=p_shelter)) then raise exception 'Choose a live shelter or draft shelter for the floor';end if;
  elsif p_parent is null or p_shelter is not null or not exists(select 1 from scansafe_private.accommodation_plans where plan_id=p_parent and kind='floor' and not archived) then raise exception 'Choose a draft floor for the space';end if;
  if p_kind='space' then
   if p_capacity is null or p_capacity not between 1 and 10000 or p_type is null or p_type not in ('hallway','corridor','other','overflow_room') or p_accessible is null then raise exception using errcode='22023',message='Enter proposed capacity, space type and accessibility';end if;
  elsif p_capacity is not null or p_type is not null or p_accessible is not null then raise exception 'Only space drafts have proposed capacity';end if;
  if p_id is null then
   insert into scansafe_private.accommodation_plans(kind,parent_id,live_shelter_id,code,name,location,capacity,space_type,accessible,updated_by) values(p_kind,p_parent,p_shelter,c,nm,loc,p_capacity,p_type,p_accessible,auth.uid()) returning * into r;act:='create';
  else
   update scansafe_private.accommodation_plans set code=c,name=nm,location=loc,capacity=p_capacity,space_type=p_type,accessible=p_accessible,version=version+1,updated_by=auth.uid(),updated_at=now() where plan_id=p_id returning * into r;act:='edit';
  end if;
 end if;
 insert into scansafe_private.accommodation_plan_events(plan_id,actor_id,action,before_record,after_record,reason) values(r.plan_id,auth.uid(),act,case when p_id is not null then to_jsonb(oldrow) end,to_jsonb(r),why);
 return jsonb_build_object('viewer_id',auth.uid(),'plan',to_jsonb(r)-'updated_by');
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.save_advisory(p_version integer, p_percent integer, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.save_split_proposal(p_group_id bigint, p_review_token text, p_placements jsonb, p_reason text, p_guardian_review boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d jsonb; op bigint; n int; plan_id bigint; clean jsonb; v_reason text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_guardian_review is distinct from true or length(v_reason) not between 1 and 500 or jsonb_typeof(p_placements) is distinct from 'array' then raise exception using errcode='22023',message='Reason, member placements and guardian review are required';end if;
 if jsonb_array_length(p_placements) not between 2 and 50 then raise exception 'Invalid placement count';end if;
 if exists(select 1 from jsonb_array_elements(p_placements) p where jsonb_typeof(p) is distinct from 'object' or coalesce(p->>'person_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' or coalesce(p->>'space_id','') !~ '^[1-9][0-9]{0,17}$') then raise exception 'Invalid member or destination';end if;
 op:=public.scansafe_operations_current();
 perform 1 from public.evacuee_groups where group_id=p_group_id for update;
 perform 1 from public.evacuees where group_id=p_group_id for update;
 perform 1 from public.accommodation_spaces where space_id in (select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p) order by space_id for update;
 d:=scansafe_private.split_proposal_packet(p_group_id);
 n:=(d->>'group_size')::integer;
 if (d->>'operation_id')::bigint is distinct from op or d->>'review_token' is distinct from p_review_token then raise exception using errcode='40001',message='Roster or capacity changed. Reload proposal options.';end if;
 if jsonb_array_length(p_placements)<>n or (select count(distinct lower(p->>'person_id')) from jsonb_array_elements(p_placements) p)<>n or exists(select 1 from jsonb_array_elements(p_placements) p where not exists(select 1 from jsonb_array_elements(d->'members') m where m->>'person_id'=lower(p->>'person_id')) or not exists(select 1 from jsonb_array_elements(d->'spaces') s where s->>'space_id'=p->>'space_id')) then raise exception 'Every verified member must be assigned exactly once to an eligible space';end if;
 if (select count(distinct p->>'space_id') from jsonb_array_elements(p_placements) p)<2 then raise exception 'At least two spaces required for split proposal';end if;
 if (select count(distinct s->>'shelter_id') from jsonb_array_elements(d->'spaces') s join jsonb_array_elements(p_placements) p on p->>'space_id'=s->>'space_id')<>1 then raise exception 'All proposed spaces must be within the same shelter';end if;
 if exists(select 1 from jsonb_array_elements(p_placements) p join jsonb_array_elements(d->'spaces') s on s->>'space_id'=p->>'space_id' group by s->>'space_id',s->>'available' having count(*)>(s->>'available')::integer) then raise exception 'Proposed space exceeds currently available capacity';end if;
 if exists(select 1 from jsonb_array_elements(p_placements) p join jsonb_array_elements(d->'members') m on m->>'person_id'=lower(p->>'person_id') group by p->>'space_id' having not bool_or((m->>'known_adult')::boolean)) then raise exception 'Each proposed space must include a known adult; staff must confirm actual guardianship and household agreement';end if;
 select jsonb_agg(jsonb_build_object('person_id',lower(p->>'person_id'),'space_id',(p->>'space_id')::bigint) order by lower(p->>'person_id')) into clean from jsonb_array_elements(p_placements) p;
 select proposal_id into plan_id from scansafe_private.household_split_proposals where group_id=p_group_id and operation_id=op and snapshot_token=p_review_token and placements=clean and household_split_proposals.reason=v_reason order by proposal_id desc limit 1;
 if plan_id is null then
  insert into scansafe_private.household_split_proposals(group_id,operation_id,created_by,snapshot_token,reason,placements,guardian_review_confirmed) values(p_group_id,op,auth.uid(),p_review_token,v_reason,clean,true) returning proposal_id into plan_id;
  perform public.log_scansafe_audit('household_split_proposed','group',p_group_id::text,jsonb_build_object('operation_id',op,'proposal_id',plan_id,'member_count',n,'reservations_changed',false));
 end if;
 return jsonb_build_object('proposal_id',plan_id,'group_id',p_group_id,'operation_id',op,'viewer_id',auth.uid(),'status','proposed_not_reserved','reservations_changed',false);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.schedule_personnel_duty(p_staff uuid, p_shelter bigint, p_duty text, p_start timestamp with time zone, p_end timestamp with time zone, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.send_support_message(p_receiver uuid, p_message text, p_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m text:=btrim(coalesce(p_message,'')); r public.messages%rowtype; v_contact jsonb; v_id bigint;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 if p_receiver is null or p_token is null or length(m) not between 1 and 2000 then raise exception using errcode='22023',message='Invalid message or recipient';end if;
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||p_token::text,0));
 select q.* into r from scansafe_private.support_message_receipts x join public.messages q on q.message_id=x.message_id where x.sender_id=auth.uid() and x.client_token=p_token;
 if found then
  if r.receiver_id is distinct from p_receiver or r.message_text is distinct from m then raise exception using errcode='22023',message='Retry token belongs to another message';end if;
 else
  v_contact:=scansafe_private.support_contact_packet()->'contact';
  if v_contact->>'user_id' is distinct from p_receiver::text then raise exception using errcode='40001',message='Support contact changed; refresh before sending';end if;
  if not exists(select 1 from public.profiles where id=p_receiver and role in ('admin','staff')) then raise exception 'Support account unavailable';end if;
  insert into public.messages(sender_id,receiver_id,message_text,sent_at) values(auth.uid(),p_receiver,m,now()) returning * into r;
  insert into scansafe_private.support_message_receipts(sender_id,client_token,receiver_id,message_id) values(auth.uid(),p_token,p_receiver,r.message_id);
 end if;
 return jsonb_build_object('owner_id',auth.uid(),'message_id',r.message_id,'receiver_id',r.receiver_id,'sent_at',r.sent_at);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.set_sms_preference(p_enabled boolean, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n text;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 if p_enabled is null then raise exception 'Choose SMS preference';end if;
 n:=scansafe_private.sms_number(auth.uid());
 if p_enabled and (p_confirmed is distinct from true or n is null) then raise exception using errcode='22023',message='Confirm the current representative number and permission to receive operational SMS';end if;
 if p_enabled then
  insert into scansafe_private.sms_preferences(owner_id,number,enabled) values(auth.uid(),n,true)
  on conflict(owner_id) do update set number=excluded.number,enabled=true,updated_at=now() where not sms_preferences.enabled or sms_preferences.number is distinct from excluded.number;
 else
  update scansafe_private.sms_preferences set enabled=false,updated_at=now() where owner_id=auth.uid() and enabled;
  update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where owner_id=auth.uid() and status='queued';
 end if;
 return scansafe_private.sms_preference();
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.sms_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'jobs',(select coalesce(jsonb_agg(to_jsonb(q) order by q.sms_id desc),'[]'::jsonb) from (select s.sms_id,s.kind,case when s.status='queued' and s.expires_at<=now() then 'expired' when s.status='processing' and s.claimed_at<now()-interval '2 minutes' then 'uncertain' else s.status end status,s.created_at,s.expires_at,s.updated_at,s.notification_id,s.provider_id from scansafe_private.sms_outbox s order by s.sms_id desc limit 100) q));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.sms_number(p_owner uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select case when (select count(*) from public.evacuees e join public.profiles p on p.id=e.auth_user_id and p.role='evacuee' where e.auth_user_id=p_owner)=1 then coalesce((
 select u.primary_contact from public.evacuees e join scansafe_private.household_contact_updates u on u.evacuee_id=e.evacuee_id and u.group_id=e.group_id and u.owner_id=p_owner
 where e.auth_user_id=p_owner and u.revision=(select max(x.revision) from scansafe_private.household_contact_updates x where x.evacuee_id=e.evacuee_id)
 and u.roster_revision=coalesce((select max(r.revision) from scansafe_private.household_roster_submissions r where r.evacuee_id=e.evacuee_id),0)
 ),scansafe_private.sms_registered_number(p_owner)) end
$function$;

CREATE OR REPLACE FUNCTION scansafe_private.sms_preference()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n text; p scansafe_private.sms_preferences%rowtype;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 n:=scansafe_private.sms_number(auth.uid());
 select * into p from scansafe_private.sms_preferences where owner_id=auth.uid();
 return jsonb_build_object('viewer_id',auth.uid(),'eligible',n is not null,'masked_number',case when n is not null then '*******'||right(n,4) end,'enabled',coalesce(p.enabled and p.number=n,false));
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.sms_registered_number(p_owner uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 with own as (
 select e.evacuee_id,e.group_id,nullif(btrim(e.contact_number),'') contact
 from public.evacuees e join public.profiles p on p.id=e.auth_user_id and p.role='evacuee'
 where e.auth_user_id=p_owner
 ), candidate as (
 select o.contact,nullif(btrim(r.primary_contact),'') roster_contact
 from own o left join lateral (
 select primary_contact from scansafe_private.household_roster_submissions r where r.evacuee_id=o.evacuee_id and r.group_id=o.group_id order by r.revision desc limit 1
 ) r on true
 ), normalized as (
 select case when contact ~ '^09[0-9]{9}$' then contact when contact ~ '^[+]?[6]39[0-9]{9}$' then '0'||right(contact,10) when contact ~ '^9[0-9]{9}$' then '0'||contact end local_number,
 case when roster_contact ~ '^09[0-9]{9}$' then roster_contact when roster_contact ~ '^[+]?[6]39[0-9]{9}$' then '0'||right(roster_contact,10) when roster_contact ~ '^9[0-9]{9}$' then '0'||roster_contact end roster_number,contact,roster_contact from candidate
 )
 select case when count(*)=1 then max(case when (contact is null or local_number is not null) and (roster_contact is null or roster_number is not null) and (local_number is null or roster_number is null or local_number=roster_number) then coalesce(roster_number,local_number) end) end from normalized
$function$;

CREATE OR REPLACE FUNCTION scansafe_private.sms_specific_notice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k text; rid bigint;
begin
 if new.recipient_id is null or new.audience<>'specific' or new.status<>'active' then return new;end if;
 if new.title='Registration Approved' and new.category='system' then k:='approval';
 elsif new.title='Accommodation Assignment' and new.category='accommodation' then k:='accommodation';
 elsif new.title ~ '^Needs Request #[0-9]{1,18} Updated$' and new.message like 'Your needs request is now ready for pickup%' then
  rid:=substring(new.title from '#([0-9]+)')::bigint;
  if exists(select 1 from public.need_requests r where r.request_id=rid and r.owner_id=new.recipient_id and r.status='ready_for_pickup') then k:='pickup';end if;
 end if;
 if k is not null then perform scansafe_private.enqueue_sms(new.notification_id,new.recipient_id,k);end if;
 return new;
exception when others then
 raise warning 'ScanSafe SMS enqueue failed for notification %',new.notification_id;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.sms_urgent_notice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if exists(select 1 from public.notifications n join scansafe_private.announcement_publications p using(notification_id) where n.notification_id=new.notification_id and n.status='active' and n.notification_level='urgent' and p.requires_ack and n.audience in ('all','evacuees')) then
 perform scansafe_private.enqueue_sms(new.notification_id,new.user_id,'urgent');
 end if;
 return new;
exception when others then
 raise warning 'ScanSafe urgent SMS enqueue failed for notification %',new.notification_id;
 return new;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.split_proposal_packet(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op bigint; e public.evacuees%rowtype; n integer; d jsonb; members jsonb; spaces jsonb; packet jsonb; latest jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 select operation_id into op from public.scansafe_operations where status='active';
 if op is null then raise exception 'No active evacuation operation';end if;
 select group_size into n from public.evacuee_groups where group_id=p_group_id;
 if n is null or n<2 or n>50 then raise exception 'Split planning requires a household of 2-50 members';end if;
 select * into e from public.evacuees where group_id=p_group_id and approval_status='approved' and current_status<>'released';
 if not found or e.group_size<>n or not exists(select 1 from public.barcodes b where b.evacuee_id=e.evacuee_id and b.status='active') or exists(select 1 from public.accommodation_assignments a where a.group_id=p_group_id and a.assignment_status='active') or exists(select 1 from public.scansafe_operation_stays st where st.group_id=p_group_id and st.operation_id=op and (st.status='released' or st.checked_in_at is not null)) then raise exception 'Unassigned approved household with active barcode required';end if;
 d:=scansafe_private.group_suitability(p_group_id);
 if d->>'roster_state' is distinct from 'verified' then raise exception 'Current verified roster required for split planning';end if;
 if (public.gbeaa_recommend_space(p_group_id)->>'recommended') is distinct from 'false' then raise exception 'Keep the household together: GBEAA has a whole-household recommendation';end if;
 select coalesce(jsonb_agg(jsonb_build_object('person_id',x.person_id,'full_name',m.full_name,'relationship',m.relationship,'known_adult',coalesce(case when m.relationship='Representative' then e.age>=18 else m.birth_date<=((now() at time zone 'Asia/Manila')::date-interval '18 years')::date end,false)) order by m.ordinal),'[]'::jsonb) into members
 from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id where x.group_id=p_group_id;
 if jsonb_array_length(members)<>n then raise exception 'Verified member count differs from group size';end if;
 with candidates as (
 select s.space_id,s.shelter_id,s.space_code,coalesce(s.space_name,s.space_code) space_name,s.capacity-s.current_occupancy available,s.accessible,s.is_primary
 from public.accommodation_spaces s
 where s.status<>'inactive' and s.capacity>s.current_occupancy and s.capacity-s.current_occupancy<n
 and ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room'))
 and (not (d->>'requires_accessibility')::boolean or s.accessible)
 and s.current_occupancy=(select coalesce(sum(a.occupant_count),0) from public.accommodation_assignments a where a.space_id=s.space_id and a.assignment_status='active')
 ), eligible_shelters as (select shelter_id from candidates group by shelter_id having sum(available)>=n and count(*)>=2)
 select coalesce(jsonb_agg(to_jsonb(c) order by c.shelter_id,c.is_primary desc,c.space_code,c.space_id),'[]'::jsonb) into spaces from candidates c join eligible_shelters es using(shelter_id);
 packet:=jsonb_build_object('group_id',p_group_id,'operation_id',op,'group_size',n,'members',members,'spaces',spaces,'requires_accessibility',(d->>'requires_accessibility')::boolean,'reservations_changed',false);
 select jsonb_build_object('proposal_id',p.proposal_id,'created_at',p.created_at,'status',p.status,'snapshot_matches',p.snapshot_token=md5(packet::text),'placements',p.placements,'reason',p.reason) into latest from scansafe_private.household_split_proposals p where p.group_id=p_group_id and p.operation_id=op order by p.proposal_id desc limit 1;
 return packet||jsonb_build_object('viewer_id',auth.uid(),'review_token',md5(packet::text),'latest_proposal',latest);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.staff_group_suitability(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return scansafe_private.group_suitability(p_group_id)||jsonb_build_object('viewer_id',auth.uid());
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.submit_household(p_expected_revision integer, p_members jsonb, p_contact jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); e public.evacuees%rowtype; gsize integer; rev integer; sid bigint; m jsonb; n integer:=0; dob date; rel text; gen text; cats text[]; nm text; notes text; primary_phone text; alt_phone text; ename text; ephone text; erel text;
begin
 if uid is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee access required'; end if;
 select * into e from public.evacuees where auth_user_id=uid order by evacuee_id desc limit 1 for update;
 if e.evacuee_id is null or e.group_id is null then raise exception using errcode='P0002',message='Linked registration required'; end if;
 select group_size into gsize from public.evacuee_groups where group_id=e.group_id for share;
 if gsize is null or gsize<>e.group_size or gsize not between 1 and 50 then raise exception using errcode='22023',message='Group size requires staff review'; end if;
 select coalesce(max(revision),0) into rev from scansafe_private.household_roster_submissions where evacuee_id=e.evacuee_id;
 if p_expected_revision is distinct from rev then raise exception using errcode='40001',message='Roster changed; refresh before submitting'; end if;
 if jsonb_typeof(p_members) is distinct from 'array' or jsonb_array_length(p_members)<>gsize or jsonb_typeof(p_contact) is distinct from 'object' then raise exception using errcode='22023',message='Complete exactly the declared number of members'; end if;
 primary_phone:=btrim(coalesce(p_contact->>'primary_contact',''));alt_phone:=nullif(btrim(coalesce(p_contact->>'alternate_contact','')),'');ename:=nullif(btrim(coalesce(p_contact->>'emergency_name','')),'');ephone:=nullif(btrim(coalesce(p_contact->>'emergency_contact','')),'');erel:=nullif(btrim(coalesce(p_contact->>'emergency_relationship','')),'');
 if primary_phone !~ '^[+0-9() -]{7,25}$' or length(regexp_replace(primary_phone,'[^0-9]','','g'))<7 or (alt_phone is not null and (alt_phone !~ '^[+0-9() -]{7,25}$' or length(regexp_replace(alt_phone,'[^0-9]','','g'))<7)) or (ephone is not null and (ephone !~ '^[+0-9() -]{7,25}$' or length(regexp_replace(ephone,'[^0-9]','','g'))<7)) or length(coalesce(ename,''))>150 or length(coalesce(erel,''))>80 or ((ename is null)<>(ephone is null)) or ((ename is null)<>(erel is null)) then raise exception using errcode='22023',message='Check contact details; emergency contact fields must be completed together or left empty'; end if;
 insert into scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact,alternate_contact,emergency_name,emergency_contact,emergency_relationship,submitted_by) values(e.evacuee_id,e.group_id,rev+1,gsize,primary_phone,alt_phone,ename,ephone,erel,uid) returning submission_id into sid;
 for m in select value from jsonb_array_elements(p_members) loop
  n:=n+1;
  if jsonb_typeof(m) is distinct from 'object' then raise exception using errcode='22023',message='Invalid member'; end if;
  nm:=case when n=1 then e.full_name else btrim(coalesce(m->>'full_name','')) end;
  rel:=case when n=1 then 'Representative' else coalesce(m->>'relationship','') end;
  gen:=coalesce(m->>'gender','');
  dob:=nullif(m->>'birth_date','')::date;
  notes:=btrim(coalesce(m->>'assistance_notes',''));
  if jsonb_typeof(m->'assistance_categories') is distinct from 'array' then raise exception using errcode='22023',message='Invalid assistance categories'; end if;
  select coalesce(array_agg(distinct value),'{}'::text[]) into cats from jsonb_array_elements_text(m->'assistance_categories');
  if length(nm) not between 1 and 150 or (n>1 and rel not in ('Spouse','Child','Parent','Sibling','Grandparent','Grandchild','Guardian','Other')) or gen not in ('Male','Female','Other','Prefer not to say','Not recorded') or (n>1 and dob is null) or (dob is not null and (dob>(now() at time zone 'Asia/Manila')::date or dob<((now() at time zone 'Asia/Manila')::date-interval '121 years')::date)) or length(notes)>500 or not cats <@ array['mobility','medical','maternal','infant','senior','sensory','medication','other']::text[] then raise exception using errcode='22023',message='Check member details and assistance categories'; end if;
  insert into scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship,assistance_categories,assistance_notes) values(sid,n,nm,dob,gen,rel,cats,notes);
 end loop;
 return scansafe_private.read_household(null);
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.submit_need_recipient(p_items jsonb, p_notes text, p_priority text, p_client_token uuid, p_recipient_scope text, p_recipient_person_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_evacuee public.evacuees%rowtype;
  v_assignment public.accommodation_assignments%rowtype;
  v_space public.accommodation_spaces%rowtype;
  v_group_id bigint;
  v_group_size integer;
  v_name text;
  v_shelter_name text;
  v_existing public.need_requests%rowtype;
  v_request_id bigint;
  v_items jsonb:='[]'::jsonb;
  v_item jsonb;
  v_category text;
  v_item_name text;
  v_unit text;
  v_quantity numeric;
  v_key text;
  v_keys text[]:=array[]::text[];
  v_notes text:=btrim(coalesce(p_notes,''));
  v_priority text:=lower(btrim(coalesce(p_priority,'')));
  v_payload jsonb;
  v_recipient jsonb; v_roster jsonb; v_recipient_name text; v_recipient_relationship text;
begin
  if v_uid is null or not exists (select 1 from public.profiles where id=v_uid and role='evacuee') then
    raise exception using errcode='42501',message='An authenticated evacuee account is required to request needs';
  end if;
  if p_recipient_scope is null or p_recipient_scope not in ('household','member') or (p_recipient_scope='member') is distinct from (p_recipient_person_id is not null) then raise exception using errcode='22023',message='Select a valid request recipient';end if;
  if p_client_token is null then raise exception 'A request retry token is required'; end if;
  if length(v_notes)>1000 then raise exception 'Notes must be at most 1000 characters'; end if;
  if v_priority not in ('normal','urgent') then raise exception 'Select a normal or urgent priority'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Request items must be a list'; end if;
  if jsonb_array_length(p_items) not between 1 and 20 then raise exception 'Include between 1 and 20 items'; end if;
  for v_item in select value from jsonb_array_elements(p_items) loop
    if jsonb_typeof(v_item) is distinct from 'object' then raise exception 'Each item must contain a category, item name, quantity and unit'; end if;
    v_category:=lower(btrim(coalesce(v_item->>'category','')));
    v_item_name:=regexp_replace(btrim(coalesce(v_item->>'item_name','')),'\s+',' ','g');
    v_unit:=regexp_replace(btrim(coalesce(v_item->>'unit','')),'\s+',' ','g');
    if v_category not in ('food','water','hygiene','bedding','baby','medical','other') then raise exception 'Invalid item category'; end if;
    if length(v_item_name) not between 1 and 100 or length(v_unit) not between 1 and 30 then raise exception 'Item name (1-100) and unit (1-30) are required'; end if;
    if jsonb_typeof(v_item->'quantity') is distinct from 'number' then raise exception 'Item quantity must be a number'; end if;
    v_quantity:=(v_item->>'quantity')::numeric;
    if v_quantity<=0 or v_quantity>10000 or v_quantity<>round(v_quantity,2) then raise exception 'Item quantity must be between 0.01 and 10000 with at most two decimals'; end if;
    v_key:=v_category||':'||lower(v_item_name);
    if v_key=any(v_keys) then raise exception using errcode='P5502',message='Combine duplicate items into one quantity before submitting'; end if;
    v_keys:=array_append(v_keys,v_key);
    v_items:=v_items||jsonb_build_array(jsonb_build_object('category',v_category,'item_name',v_item_name,'quantity',v_quantity,'unit',v_unit));
  end loop;
  -- Canonical payload permits identical retries without trusting a client owner,
  -- assignment ID, space code, name, group size, or status.
  v_payload:=jsonb_build_object('items',v_items,'notes',v_notes,'priority',v_priority,'recipient_scope',p_recipient_scope,'recipient_person_id',p_recipient_person_id);
  perform pg_advisory_xact_lock(hashtextextended('scansafe-needs-owner:'||v_uid::text,0));
  select r.* into v_existing from public.need_requests r
  where r.owner_id=v_uid and r.client_token=p_client_token;
  if found then
    if v_existing.submit_payload is distinct from v_payload then raise exception 'This retry token belongs to a different request'; end if;
    return public.scansafe_need_request_json(v_existing.request_id);
  end if;

  select e.group_id into v_group_id from public.evacuees e
  where e.auth_user_id=v_uid order by e.evacuee_id desc limit 1;
  if not found or v_group_id is null then raise exception 'Waiting for accommodation assignment.'; end if;
  -- Match the scanner's group -> evacuee -> assignment lock order. The group
  -- lock serializes submissions from different signed-in members of one group.
  select g.group_size into v_group_size from public.evacuee_groups g where g.group_id=v_group_id for update;
  select e.* into v_evacuee from public.evacuees e where e.auth_user_id=v_uid
    order by e.evacuee_id desc limit 1 for update;
  if v_evacuee.group_id is distinct from v_group_id then raise exception using errcode='40001',message='Your registration changed. Refresh and try again'; end if;
  if v_evacuee.approval_status is distinct from 'approved' then raise exception 'Your registration must be approved before requesting needs'; end if;
  if lower(replace(coalesce(v_evacuee.current_status,''),'-','_'))='released' then raise exception 'Your shelter stay has ended. Staff must review your record'; end if;
  if coalesce(v_group_size,0)<1 then raise exception 'Your group details must be reviewed by staff'; end if;
  if p_recipient_scope='member' then
    v_roster:=scansafe_private.read_verified_members(null);
    if v_roster->>'state' is distinct from 'verified' or (v_roster->>'evacuee_id')::bigint is distinct from v_evacuee.evacuee_id or (v_roster->>'group_id')::bigint is distinct from v_group_id then raise exception using errcode='22023',message='Current verified household roster required for individual assistance';end if;
    select m into v_recipient from jsonb_array_elements(v_roster->'members') m where m->>'person_id'=p_recipient_person_id::text;
    if v_recipient is null then raise exception using errcode='42501',message='Recipient is not a verified member of your household';end if;
    v_recipient_name:=v_recipient->>'full_name'; v_recipient_relationship:=v_recipient->>'relationship';
  end if;
  select a.* into v_assignment from public.accommodation_assignments a
  where a.group_id=v_group_id and a.assignment_status='active'
    order by a.assigned_at desc nulls last,a.assignment_id desc limit 1 for update;
  if not found then raise exception 'Waiting for accommodation assignment.'; end if;
  select s.* into v_space from public.accommodation_spaces s
    where s.space_id=v_assignment.space_id and s.status<>'inactive' for share;
  if not found then raise exception 'Waiting for an active accommodation space.'; end if;

  if exists (select 1 from public.need_requests r join public.need_request_items i on i.request_id=r.request_id
    where r.group_id=v_group_id and r.status in ('pending','preparing','ready_for_pickup','for_delivery')
      and (p_recipient_scope='household' or r.recipient_scope in ('legacy_group','household') or r.recipient_person_id=p_recipient_person_id) and (i.category||':'||i.normalized_item)=any(v_keys)) then
    raise exception using errcode='P5502',message='An overlapping household or individual request already exists for one or more of these items. Check request history before submitting again.';
  end if;
  select sh.shelter_name into v_shelter_name from public.shelters sh where sh.shelter_id=v_space.shelter_id;
  v_name:=coalesce(nullif(v_evacuee.full_name,''),'Evacuee');
  insert into public.need_requests(owner_id,evacuee_id,group_id,assignment_id,space_id,
    full_name,group_size,space_code,space_name,shelter_name,notes,priority,client_token,submit_payload,recipient_scope,recipient_person_id,recipient_name,recipient_relationship)
  values(v_uid,v_evacuee.evacuee_id,v_group_id,v_assignment.assignment_id,v_space.space_id,
    v_name,v_group_size,v_space.space_code,coalesce(v_space.space_name,v_space.space_code),v_shelter_name,
    v_notes,v_priority,p_client_token,v_payload,p_recipient_scope,p_recipient_person_id,v_recipient_name,v_recipient_relationship) returning request_id into v_request_id;
  insert into public.need_request_items(request_id,category,item_name,normalized_item,quantity,unit)
  select v_request_id,i->>'category',i->>'item_name',lower(i->>'item_name'),(i->>'quantity')::numeric,i->>'unit'
  from jsonb_array_elements(v_items) i;
  insert into public.need_request_events(request_id,from_status,to_status,response,actor_id,actor_name)
  values(v_request_id,null,'pending','Request submitted',v_uid,v_name);
  insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
  values(v_uid,null,'New Needs Request #'||v_request_id,
    v_name||' at '||coalesce(v_space.space_name,v_space.space_code)||' submitted a '||v_priority||' needs request.',
    case when v_priority='urgent' then 'urgent' else 'info' end,'active','staff','system');
  perform public.log_scansafe_audit('need_request_submitted','need_request',v_request_id::text,
    jsonb_build_object('group_id',v_group_id,'space_code',v_space.space_code,'priority',v_priority,'item_count',jsonb_array_length(v_items),'recipient_scope',p_recipient_scope,'recipient_person_id',p_recipient_person_id));
  return public.scansafe_need_request_json(v_request_id);
end;
$function$;

CREATE OR REPLACE FUNCTION scansafe_private.submit_need_recipient_locked(p_items jsonb, p_notes text, p_priority text, p_client_token uuid, p_recipient_scope text, p_recipient_person_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and role='evacuee') then raise exception using errcode='42501',message='An authenticated evacuee account is required';end if;
 perform pg_advisory_xact_lock_shared(1363433499::bigint);
 return scansafe_private.submit_need_recipient(p_items,p_notes,p_priority,p_client_token,p_recipient_scope,p_recipient_person_id);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.support_contact_packet()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_role text:=public.current_user_role(); latest scansafe_private.support_duty%rowtype; contact jsonb; duty jsonb;
begin
 if auth.uid() is null or v_role is null or v_role not in ('admin','staff','evacuee') then raise exception using errcode='42501',message='ScanSafe account required';end if;
 select * into latest from scansafe_private.support_duty order by duty_id desc limit 1;
 if latest.ends_at>now() then
 select jsonb_build_object('user_id',p.id,'full_name',p.full_name,'ends_at',latest.ends_at,'duty_id',latest.duty_id) into duty from public.profiles p where p.id=latest.staff_id and p.role in ('admin','staff');
 end if;
 if v_role='evacuee' then contact:=coalesce(duty,scansafe_private.previous_support_contact());end if;
 return jsonb_build_object('viewer_id',auth.uid(),'can_manage',v_role='admin','contact',contact,'designated',duty,'last_duty_id',latest.duty_id,'personnel',case when v_role='admin' then (select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.full_name,'role',p.role) order by p.full_name,p.id),'[]'::jsonb) from public.profiles p where p.role in ('admin','staff')) else '[]'::jsonb end);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.transfer_household(p_group_id bigint, p_expected_assignment bigint, p_destination_id bigint, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op bigint; d jsonb; old_a public.accommodation_assignments%rowtype; new_id bigint; sz integer; reason text:=btrim(coalesce(p_reason,'')); target public.accommodation_spaces%rowtype;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 if length(reason) not between 1 and 500 then raise exception using errcode='22023',message='Transfer reason required (1-500 characters)'; end if;
 op:=public.scansafe_operations_current();
 perform 1 from public.evacuee_groups where group_id=p_group_id for update;
 select * into old_a from public.accommodation_assignments where group_id=p_group_id and assignment_status='active' for update;
 if not found or old_a.assignment_id is distinct from p_expected_assignment or old_a.operation_id is distinct from op then raise exception using errcode='40001',message='Assignment changed; reload transfer options'; end if;
 perform 1 from public.accommodation_spaces where space_id in (old_a.space_id,p_destination_id) order by space_id for update;
 d:=scansafe_private.transfer_options(p_group_id);
 if (d->>'assignmentId')::bigint is distinct from p_expected_assignment or not exists(select 1 from jsonb_array_elements(d->'destinations') s where (s->>'space_id')::bigint=p_destination_id) then raise exception using errcode='40001',message='Destination is no longer eligible; reload transfer options'; end if;
 sz:=(d->>'size')::integer;
 select * into target from public.accommodation_spaces where space_id=p_destination_id;
 update public.accommodation_assignments set assignment_status='transferred',completed_at=now() where assignment_id=old_a.assignment_id;
 update public.accommodation_spaces set current_occupancy=current_occupancy-sz where space_id=old_a.space_id;
 update public.accommodation_spaces set current_occupancy=current_occupancy+sz where space_id=p_destination_id;
 insert into public.accommodation_assignments(group_id,space_id,assigned_by,assignment_status,override_flag,operation_id) values(p_group_id,p_destination_id,auth.uid(),'active',true,op) returning assignment_id into new_id;
 perform public.log_scansafe_audit('household_transferred','group',p_group_id::text,jsonb_build_object('operation_id',op,'old_assignment_id',old_a.assignment_id,'new_assignment_id',new_id,'source_space_id',old_a.space_id,'destination_space_id',p_destination_id,'reserved_slots',sz,'reason',reason));
 return jsonb_build_object('transferred',true,'viewer_id',auth.uid(),'group_id',p_group_id,'old_assignment_id',old_a.assignment_id,'assignment_id',new_id,'space_id',p_destination_id,'space_code',target.space_code,'reserved_slots',sz);
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.transfer_options(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.accommodation_assignments%rowtype; src public.accommodation_spaces%rowtype; sz integer; op bigint; need_access boolean; options jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 select operation_id into op from public.scansafe_operations where status='active';
 if op is null then raise exception 'No active evacuation operation'; end if;
 select group_size into sz from public.evacuee_groups where group_id=p_group_id;
 select * into a from public.accommodation_assignments where group_id=p_group_id and assignment_status='active';
 if not found or a.operation_id is distinct from op or a.occupant_count is distinct from sz or sz is null or sz<1 then raise exception 'Active household reservation requires reconciliation'; end if;
 if not exists(select 1 from public.scansafe_operation_stays st where st.group_id=p_group_id and st.operation_id=op and st.status='assigned' and st.released_at is null and st.group_size=sz) then raise exception 'Active assigned stay required'; end if;
 if not exists(select 1 from public.evacuees e join public.barcodes b on b.evacuee_id=e.evacuee_id where e.group_id=p_group_id and e.approval_status='approved' and e.current_status<>'released' and b.status='active') or exists(select 1 from public.evacuees where group_id=p_group_id and (approval_status<>'approved' or current_status='released')) then raise exception 'Approved household and active barcode required'; end if;
 select * into src from public.accommodation_spaces where space_id=a.space_id;
 if not found then raise exception 'Source space unavailable'; end if;
 if src.current_occupancy is distinct from (select coalesce(sum(x.occupant_count),0) from public.accommodation_assignments x where x.space_id=src.space_id and x.assignment_status='active') then raise exception 'Source reservation totals require reconciliation'; end if;
 need_access:=(scansafe_private.group_suitability(p_group_id)->>'requires_accessibility')::boolean;
 select coalesce(jsonb_agg(to_jsonb(s) order by s.is_primary desc,s.space_code,s.space_id),'[]'::jsonb) into options from public.accommodation_spaces s where s.space_id<>src.space_id and s.shelter_id=src.shelter_id and s.status<>'inactive' and ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')) and s.capacity-s.current_occupancy>=sz and (not need_access or s.accessible) and s.current_occupancy=(select coalesce(sum(x.occupant_count),0) from public.accommodation_assignments x where x.space_id=s.space_id and x.assignment_status='active');
 return jsonb_build_object('viewer_id',auth.uid(),'group_id',p_group_id,'assignmentId',a.assignment_id,'size',sz,'source',to_jsonb(src),'destinations',options,'requiresAccessibility',need_access);
end $function$;

CREATE OR REPLACE FUNCTION scansafe_private.update_household_contact(p_revision integer, p_roster_revision integer, p_number text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; d jsonb; n text:=btrim(coalesce(p_number,''));v uuid:=auth.uid();
begin
 if v is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 if p_confirmed is distinct from true or n !~ '^09[0-9]{9}$' then raise exception using errcode='22023',message='Confirm a valid 11-digit representative mobile number';end if;
 if (select count(*) from public.evacuees where auth_user_id=v)<>1 then raise exception 'Registration link requires staff review';end if;
 select * into e from public.evacuees where auth_user_id=v for update;
 d:=scansafe_private.contact_packet(null);
 if p_revision is distinct from (d->>'contact_revision')::integer or p_roster_revision is distinct from (d->>'roster_revision')::integer then raise exception using errcode='40001',message='Contact or roster changed. Refresh first';end if;
 if n is not distinct from d->>'primary_contact' then return d;end if;
 insert into scansafe_private.household_contact_updates(evacuee_id,group_id,owner_id,revision,roster_revision,primary_contact) values(e.evacuee_id,e.group_id,v,p_revision+1,p_roster_revision,n);
 -- Never transfer old SMS consent to a new number.
 update scansafe_private.sms_preferences set enabled=false,updated_at=now() where owner_id=v and enabled;
 update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where owner_id=v and status='queued';
 return scansafe_private.contact_packet(null);
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.verify_registration_decision(p_evacuee_id bigint, p_review_token text, p_action text, p_checks jsonb, p_issues text[], p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.evacuees%rowtype; packet jsonb; code text;
begin
 if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin') then raise exception using errcode='42501',message='Administrator review required'; end if;
 select * into e from public.evacuees where evacuee_id=p_evacuee_id for update;
 if not found or e.approval_status is distinct from 'pending' then raise exception using errcode='40001',message='Registration is no longer pending'; end if;
 packet:=scansafe_private.registration_review_packet(p_evacuee_id);
 if packet->>'review_token' is distinct from p_review_token then raise exception using errcode='40001',message='Registration, household or ID changed; reopen the review'; end if;
 if p_action='reject' then
  if coalesce(cardinality(p_issues),0)=0 or exists(select 1 from unnest(p_issues) i where i is null or i not in ('invalid_id','id_unreadable','id_mismatch','missing_information','address_verification','other')) or length(coalesce(p_note,''))>1000 or ('other'=any(p_issues) and nullif(btrim(p_note),'') is null) then raise exception using errcode='22023',message='Provide valid correction reasons'; end if;
  return public.reject_evacuee_registration_v2(p_evacuee_id,p_issues,p_note);
 elsif p_action='approve' then
  if p_checks is null or not (p_checks @> '{"identity":true,"address":true,"household":true,"assistance":true}'::jsonb) then raise exception using errcode='22023',message='Complete the review checklist'; end if;
  if not coalesce((packet->>'roster_ready')::boolean,false) or not coalesce((packet->>'id_ready')::boolean,false) then raise exception using errcode='22023',message='Household roster and private ID are required'; end if;
  if (packet->>'duplicate_count')::integer<>0 then raise exception using errcode='23505',message='Possible duplicate ID requires authorized review'; end if;
  insert into scansafe_private.registration_verifications(evacuee_id,reviewer_id,review_token,roster_revision,registration_revision,transaction_id,checks)
  values(e.evacuee_id,auth.uid(),p_review_token,(packet->'household'->>'revision')::integer,e.registration_revision,txid_current(),p_checks);
  code:=public.approve_evacuee_registration(p_evacuee_id);
  if nullif(btrim(code),'') is null then raise exception 'Barcode issuance not confirmed'; end if;
  return jsonb_build_object('approved',true,'evacuee_id',p_evacuee_id,'barcode_issued',true);
 else raise exception using errcode='22023',message='Invalid review action'; end if;
end $function$;
