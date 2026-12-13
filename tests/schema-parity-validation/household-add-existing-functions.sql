-- Read-only captured production function definitions; isolated fixture only.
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
