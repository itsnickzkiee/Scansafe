-- Staging only. Preserve normal whole attendance and add managed split rows.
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
 union all
 select m.space_id,count(*)::integer,count(*) filter(where m.present)::integer,0::integer
 from split_stage.member_current m
 join split_stage.reservations r using(reservation_id)
 where r.status='split' and r.operation_id=op
 group by m.space_id
 ), per_space as (
 select s.space_id,s.space_code,coalesce(s.space_name,s.space_code) space_name,s.capacity,s.current_occupancy reserved_capacity,coalesce(sum(b.present),0)::integer confirmed_present,
 (coalesce(sum(b.unknown),0)+greatest(0,s.current_occupancy-coalesce(sum(b.slots),0)))::integer unknown_reserved_slots,
 s.current_occupancy<>coalesce(sum(b.slots),0) as reservation_mismatch
 from public.accommodation_spaces s left join by_assignment b on b.space_id=s.space_id group by s.space_id
 )
 select coalesce(jsonb_agg(to_jsonb(p) order by p.space_code),'[]'::jsonb),coalesce(sum(p.reserved_capacity),0),coalesce(sum(p.confirmed_present),0),coalesce(sum(p.unknown_reserved_slots),0) into rows,reserved,present,unknown from per_space p;
 return jsonb_build_object('viewer_id',auth.uid(),'operation_id',op,'reserved_capacity',reserved,'confirmed_present',present,'unknown_reserved_slots',unknown,'spaces',rows);
end $function$;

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
