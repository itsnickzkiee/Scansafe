-- Phase 10A2: restricted pre-operational legacy verification and same-person correction.
create table scansafe_private.roster_reconciliation_events(
 event_id bigint generated always as identity primary key,
 evacuee_id bigint not null references public.evacuees(evacuee_id),
 group_id bigint not null,
 request_id bigint references scansafe_private.household_correction_requests(request_id),
 actor_id uuid not null, transaction_id bigint not null,
 action text not null check(action in ('legacy_verification','same_person_correction')),
 old_submission_id bigint not null references scansafe_private.household_roster_submissions(submission_id),
 new_revision integer not null,
 verification_id bigint not null references scansafe_private.registration_verifications(verification_id),
 old_mapping jsonb not null,
 reason text not null check(length(reason) between 1 and 500),
 created_at timestamptz not null default now(),
 unique(evacuee_id,new_revision)
);
alter table scansafe_private.roster_reconciliation_events enable row level security;
revoke all on scansafe_private.roster_reconciliation_events from public,anon,authenticated;
create function scansafe_private.roster_reconciliation_blocker(p_group bigint) returns text language plpgsql stable security definer set search_path='' as $$
begin
 if exists(select 1 from public.accommodation_assignments where group_id=p_group) or exists(select 1 from public.scansafe_operation_stays where group_id=p_group) or exists(select 1 from public.scansafe_stay_history where group_id=p_group) or exists(select 1 from public.need_requests where group_id=p_group) or exists(select 1 from scansafe_private.household_split_proposals where group_id=p_group) or exists(select 1 from public.scan_logs l join public.barcodes b on b.barcode_id=l.barcode_id join public.evacuees e on e.evacuee_id=b.evacuee_id where e.group_id=p_group) or exists(select 1 from scansafe_private.verified_household_members x where x.group_id=p_group and (exists(select 1 from scansafe_private.member_visits v where v.person_id=x.person_id) or exists(select 1 from scansafe_private.member_arrivals a where a.person_id=x.person_id) or exists(select 1 from scansafe_private.member_departures d where d.person_id=x.person_id))) then return 'Operational history exists; advanced reconciliation is required';end if;
 return null;
end$$;
create or replace function scansafe_private.block_verified_roster_revision() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from scansafe_private.verified_household_members where evacuee_id=new.evacuee_id) and not (public.current_user_role()='admin' and exists(select 1 from scansafe_private.roster_reconciliation_events x where x.evacuee_id=new.evacuee_id and x.group_id=new.group_id and x.new_revision=new.revision and x.action='same_person_correction' and x.actor_id=auth.uid() and x.transaction_id=txid_current())) then raise exception using errcode='22023',message='Verified household identities require a staff correction request; direct roster changes are locked';end if;
 return new;
end$$;
create function scansafe_private.reconciliation_packet(p_evacuee_id bigint) returns jsonb language plpgsql stable security definer set search_path='' as $$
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
end$$;
create function scansafe_private.apply_roster_reconciliation(p_evacuee_id bigint,p_token text,p_checks jsonb,p_request_id bigint,p_person uuid,p_name text,p_categories text[],p_notes text,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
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
end$$;
create function public.get_scansafe_reconciliation(p_evacuee_id bigint) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.reconciliation_packet(p_evacuee_id)$$;
create function public.apply_scansafe_roster_reconciliation(p_evacuee_id bigint,p_token text,p_checks jsonb,p_request_id bigint,p_person uuid,p_name text,p_categories text[],p_notes text,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.apply_roster_reconciliation(p_evacuee_id,p_token,p_checks,p_request_id,p_person,p_name,p_categories,p_notes,p_reason)$$;
revoke all on function scansafe_private.roster_reconciliation_blocker(bigint),scansafe_private.block_verified_roster_revision() from public,anon,authenticated;
revoke all on function scansafe_private.reconciliation_packet(bigint),scansafe_private.apply_roster_reconciliation(bigint,text,jsonb,bigint,uuid,text,text[],text,text),public.get_scansafe_reconciliation(bigint),public.apply_scansafe_roster_reconciliation(bigint,text,jsonb,bigint,uuid,text,text[],text,text) from public,anon,authenticated;
grant execute on function scansafe_private.reconciliation_packet(bigint),scansafe_private.apply_roster_reconciliation(bigint,text,jsonb,bigint,uuid,text,text[],text,text),public.get_scansafe_reconciliation(bigint),public.apply_scansafe_roster_reconciliation(bigint,text,jsonb,bigint,uuid,text,text[],text,text) to authenticated;
notify pgrst,'reload schema';
