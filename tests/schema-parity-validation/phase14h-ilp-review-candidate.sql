-- Review candidate only; no production or staging DDL applied by this file.
-- Exact single-household objective equivalent to ILP 14C.2, for read-only
-- recommendations and independent manual/split feasibility review.
-- NOT a replacement for the CP-SAT arrival writer. No reservation writes.
begin;
create function scansafe_private.ilp_review_whole_space(p_group_id bigint)
returns jsonb language plpgsql stable security definer set search_path='' as $f$
declare n integer; q boolean; suitability jsonb; ledger jsonb; op bigint; s jsonb; choices jsonb; total integer; primary_count integer; overflow_count integer; base jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then
  raise exception using errcode='42501',message='Staff access required';
 end if;
 select group_size into n from public.evacuee_groups where group_id=p_group_id;
 if n is null or n not between 1 and 100000 then
  raise exception using errcode='22023',message='Valid household required';
 end if;
 ledger:=scansafe_private.reservation_snapshot();
 if ledger->>'consistent' is distinct from 'true' or (ledger->>'active_operation_count')::integer is distinct from 1 or ledger->>'operation_id' is null then
  raise exception using errcode='23514',message='Reconciled active operation required';
 end if;
 op:=(ledger->>'operation_id')::bigint;
 if exists(select 1 from scansafe_private.active_reservation_ledger where group_id=p_group_id)
 or exists(select 1 from public.scansafe_operation_stays where operation_id=op and group_id=p_group_id and status='released')
 or not exists(select 1 from public.evacuees e join public.barcodes b on b.evacuee_id=e.evacuee_id where e.group_id=p_group_id and e.approval_status='approved' and e.current_status<>'released' and b.status='active') then
  raise exception using errcode='22023',message='Unassigned approved household with active barcode required';
 end if;
 suitability:=scansafe_private.group_suitability(p_group_id);
 if suitability->>'roster_state' is distinct from 'verified' or jsonb_typeof(suitability->'requires_accessibility') is distinct from 'boolean' then
  raise exception using errcode='22023',message='Verified household suitability required';
 end if;
 q:=(suitability->>'requires_accessibility')::boolean;
 -- Reserve the complete household. Whole and split occupancy are included
 -- in the authoritative ledger. This is read-only, not mixed-mode commit support.
 select coalesce(jsonb_agg(r order by not (r->>'is_primary')::boolean,
   (not q and coalesce((r->>'accessible')::boolean,false)),(r->>'space_id') collate "C"),'[]'::jsonb)
 into choices from jsonb_array_elements(ledger->'spaces') r
 join public.shelters sh on sh.shelter_id=(r->>'shelter_id')::bigint
 where sh.status='active' and r->>'status'<>'inactive'
 and r->>'mismatch'='false'
 and (r->>'capacity')::bigint-(r->>'reserved_slots')::bigint>=n
 and (( (r->>'is_primary')::boolean and r->>'space_type' in ('hallway','corridor','other'))
 or (not (r->>'is_primary')::boolean and r->>'space_type'='overflow_room'))
 and (not q or coalesce((r->>'accessible')::boolean,false));
 select count(*)::integer,count(*) filter(where (j->>'is_primary')::boolean)::integer,count(*) filter(where not (j->>'is_primary')::boolean)::integer
 into total,primary_count,overflow_count from jsonb_array_elements(choices) j;
 base:=jsonb_build_object('algorithm','ILP','recommendation_method','exact_single_household_objective','solver_version','14C.2',
 'group_id',p_group_id,'group_size',n,'operation_id',op,'requires_accessibility',q,'candidate_count',total,'primary_candidate_count',primary_count,'overflow_candidate_count',overflow_count,
 'reservations_changed',false);
 if total=0 then return base||jsonb_build_object('recommended',false,'reason','No eligible whole-household space in the reconciled capacity snapshot.');end if;
 s:=choices->0;
 return base||jsonb_build_object('recommended',true,'space_id',(s->>'space_id')::bigint,'space_code',s->>'space_code','space_name',s->>'space_name',
 'space_type',s->>'space_type','is_primary',(s->>'is_primary')::boolean,'overflow_used',not (s->>'is_primary')::boolean,
 'accessible',coalesce((s->>'accessible')::boolean,false),'capacity',(s->>'capacity')::integer,'current_occupancy',(s->>'reserved_slots')::integer,
 'available_before',(s->>'capacity')::integer-(s->>'reserved_slots')::integer,'remaining_after',(s->>'capacity')::integer-(s->>'reserved_slots')::integer-n,
 'reason','Exact single-household ILP objective: feasible whole placement, primary before overflow, preserve accessible space where possible, deterministic space ID. Advisory only.');
end$f$;
revoke all on function scansafe_private.ilp_review_whole_space(bigint) from public,anon,authenticated,service_role,scansafe_ilp_service;
commit;