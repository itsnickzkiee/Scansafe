-- Phase 3G-1: exceptional split-household proposals; NO occupancy/reservation writes.
create table scansafe_private.household_split_proposals(
 proposal_id bigint generated always as identity primary key,
 group_id bigint not null references public.evacuee_groups(group_id),
 operation_id bigint not null references public.scansafe_operations(operation_id),
 created_by uuid not null,
 created_at timestamptz not null default now(),
 snapshot_token text not null,
 reason text not null check(length(btrim(reason)) between 1 and 500),
 placements jsonb not null check(jsonb_typeof(placements)='array'),
 status text not null default 'proposed_not_reserved' check(status='proposed_not_reserved'),
 guardian_review_confirmed boolean not null check(guardian_review_confirmed)
);
alter table scansafe_private.household_split_proposals enable row level security;
revoke all on scansafe_private.household_split_proposals from public,anon,authenticated;
create index scansafe_split_proposals_group_idx on scansafe_private.household_split_proposals(group_id,operation_id,proposal_id desc);
create function scansafe_private.split_proposal_packet(p_group_id bigint)
returns jsonb language plpgsql stable security definer set search_path='' as $$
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
 select jsonb_build_object('proposal_id',p.proposal_id,'created_at',p.created_at,'status',p.status,'snapshot_matches',p.snapshot_token=md5(packet::text)) into latest from scansafe_private.household_split_proposals p where p.group_id=p_group_id and p.operation_id=op order by p.proposal_id desc limit 1;
 return packet||jsonb_build_object('viewer_id',auth.uid(),'review_token',md5(packet::text),'latest_proposal',latest);
end$$;
revoke all on function scansafe_private.split_proposal_packet(bigint) from public,anon,authenticated;
grant execute on function scansafe_private.split_proposal_packet(bigint) to authenticated;
create function public.get_scansafe_split_proposal_options(p_group_id bigint) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.split_proposal_packet(p_group_id)$$;
revoke all on function public.get_scansafe_split_proposal_options(bigint) from public,anon,authenticated;
grant execute on function public.get_scansafe_split_proposal_options(bigint) to authenticated;

create function scansafe_private.save_split_proposal(p_group_id bigint,p_review_token text,p_placements jsonb,p_reason text,p_guardian_review boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare d jsonb; op bigint; n int; plan_id bigint; clean jsonb; reason text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_guardian_review is distinct from true or length(reason) not between 1 and 500 or jsonb_typeof(p_placements) is distinct from 'array' then raise exception using errcode='22023',message='Reason, member placements and guardian review are required';end if;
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
 select proposal_id into plan_id from scansafe_private.household_split_proposals where group_id=p_group_id and operation_id=op and snapshot_token=p_review_token and placements=clean and household_split_proposals.reason=save_split_proposal.reason order by proposal_id desc limit 1;
 if plan_id is null then
  insert into scansafe_private.household_split_proposals(group_id,operation_id,created_by,snapshot_token,reason,placements,guardian_review_confirmed) values(p_group_id,op,auth.uid(),p_review_token,reason,clean,true) returning proposal_id into plan_id;
  perform public.log_scansafe_audit('household_split_proposed','group',p_group_id::text,jsonb_build_object('operation_id',op,'proposal_id',plan_id,'member_count',n,'reservations_changed',false));
 end if;
 return jsonb_build_object('proposal_id',plan_id,'group_id',p_group_id,'operation_id',op,'viewer_id',auth.uid(),'status','proposed_not_reserved','reservations_changed',false);
end$$;
revoke all on function scansafe_private.save_split_proposal(bigint,text,jsonb,text,boolean) from public,anon,authenticated;
grant execute on function scansafe_private.save_split_proposal(bigint,text,jsonb,text,boolean) to authenticated;
create function public.save_scansafe_split_proposal(p_group_id bigint,p_review_token text,p_placements jsonb,p_reason text,p_guardian_review boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.save_split_proposal(p_group_id,p_review_token,p_placements,p_reason,p_guardian_review)$$;
revoke all on function public.save_scansafe_split_proposal(bigint,text,jsonb,text,boolean) from public,anon,authenticated;
grant execute on function public.save_scansafe_split_proposal(bigint,text,jsonb,text,boolean) to authenticated;
notify pgrst,'reload schema';
