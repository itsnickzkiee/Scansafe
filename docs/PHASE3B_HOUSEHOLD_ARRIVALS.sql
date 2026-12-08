-- Phase 3B: one representative barcode, explicit member arrivals.
create table scansafe_private.member_arrivals (
 stay_id bigint not null references public.scansafe_operation_stays(stay_id),
 person_id uuid not null references scansafe_private.verified_household_members(person_id),
 assignment_id bigint not null references public.accommodation_assignments(assignment_id),
 arrived_at timestamptz not null default now(),
 recorded_by uuid not null,
 primary key(stay_id,person_id)
);
alter table scansafe_private.member_arrivals enable row level security;
revoke all on scansafe_private.member_arrivals from public,anon,authenticated;

create function scansafe_private.household_scan_packet(p_barcode_value text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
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
end $$;
revoke all on function scansafe_private.household_scan_packet(text) from public,anon,authenticated;
grant execute on function scansafe_private.household_scan_packet(text) to authenticated;
create function public.lookup_scansafe_household_barcode(p_barcode_value text) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.household_scan_packet(p_barcode_value)$$;
revoke all on function public.lookup_scansafe_household_barcode(text) from public,anon,authenticated;
grant execute on function public.lookup_scansafe_household_barcode(text) to authenticated;

-- Prevent old scanners from marking a new household fully checked in without member records.
create function scansafe_private.guard_household_group_checkin() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.checked_in_at is not null and (tg_op='INSERT' or old.checked_in_at is null) and exists(select 1 from public.evacuees e where e.group_id=new.group_id and e.registration_require_roster) then
  if (select count(*) from scansafe_private.member_arrivals r join scansafe_private.verified_household_members x on x.person_id=r.person_id where r.stay_id=new.stay_id and x.group_id=new.group_id)<>new.group_size then raise exception using errcode='22023',message='Use household member attendance selection before group check-in'; end if;
 end if;
 return new;
end $$;
revoke all on function scansafe_private.guard_household_group_checkin() from public,anon,authenticated;
create trigger scansafe_guard_household_group_checkin before insert or update of checked_in_at on public.scansafe_operation_stays for each row execute function scansafe_private.guard_household_group_checkin();

create function scansafe_private.confirm_member_arrivals(p_barcode_value text,p_review_token text,p_person_ids uuid[])
returns jsonb language plpgsql security definer set search_path='' as $$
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
 if exists(select 1 from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id where x.evacuee_id=eid and 'mobility'=any(m.assistance_categories)) and not exists(select 1 from public.accommodation_spaces s where s.space_id=a.space_id and s.accessible) then raise exception using errcode='22023',message='Verified mobility needs require an accessible space. Request staff assignment review.'; end if;
 select * into st from public.scansafe_operation_stays where group_id=gid and operation_id=op for update;
 if not found or st.status is distinct from 'assigned' or st.released_at is not null or st.group_size is distinct from a.occupant_count then raise exception 'Active assigned stay required'; end if;
 insert into scansafe_private.member_arrivals(stay_id,person_id,assignment_id,recorded_by) select st.stay_id,id,a.assignment_id,auth.uid() from unnest(p_person_ids) id;
 select count(*) into n from scansafe_private.member_arrivals where stay_id=st.stay_id;
 if n=st.group_size then update public.scansafe_operation_stays set checked_in_at=coalesce(checked_in_at,now()) where stay_id=st.stay_id; end if;
 perform public.log_scansafe_audit('household_member_arrivals','group',gid::text,jsonb_build_object('operation_id',op,'stay_id',st.stay_id,'new_arrivals',cardinality(p_person_ids),'total_arrived',n,'reserved_capacity',a.occupant_count));
 return scansafe_private.household_scan_packet(p_barcode_value)||jsonb_build_object('recorded_count',cardinality(p_person_ids),'confirmed',true);
end $$;
revoke all on function scansafe_private.confirm_member_arrivals(text,text,uuid[]) from public,anon,authenticated;
grant execute on function scansafe_private.confirm_member_arrivals(text,text,uuid[]) to authenticated;
create function public.confirm_scansafe_household_arrivals(p_barcode_value text,p_review_token text,p_person_ids uuid[]) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.confirm_member_arrivals(p_barcode_value,p_review_token,p_person_ids)$$;
revoke all on function public.confirm_scansafe_household_arrivals(text,text,uuid[]) from public,anon,authenticated;
grant execute on function public.confirm_scansafe_household_arrivals(text,text,uuid[]) to authenticated;
notify pgrst,'reload schema';
