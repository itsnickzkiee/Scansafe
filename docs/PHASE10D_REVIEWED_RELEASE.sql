-- Phase 10D.4 production integration candidate. No roster or allocation data changes.
create function scansafe_private.release_review(p_group_id bigint) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a public.accommodation_assignments%rowtype; s public.accommodation_spaces%rowtype;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 select * into a from public.accommodation_assignments where group_id=p_group_id and assignment_status='active';
 if not found or not exists(select 1 from public.scansafe_operations where operation_id=a.operation_id and status='active') or not exists(select 1 from public.scansafe_operation_stays where operation_id=a.operation_id and group_id=p_group_id and status='assigned' and released_at is null) then raise exception using errcode='40001',message='No current assigned shelter stay; refresh the record';end if;
 select * into s from public.accommodation_spaces where space_id=a.space_id;
 if not found or a.occupant_count is null or a.occupant_count<1 then raise exception using errcode='23514',message='Assignment requires reconciliation';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'group_id',a.group_id,'assignment_id',a.assignment_id,'operation_id',a.operation_id,'space_id',a.space_id,'space_code',s.space_code,'space_name',coalesce(s.space_name,s.space_code),'reserved_slots',a.occupant_count);
end$$;
create function public.get_scansafe_release_review(p_group_id bigint) returns jsonb
language sql stable security invoker set search_path='' as $$select scansafe_private.release_review(p_group_id)$$;
create function scansafe_private.release_reviewed(p_group_id bigint,p_expected_assignment bigint,p_expected_operation bigint,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $$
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
end$$;
create function public.release_scansafe_reviewed(p_group_id bigint,p_expected_assignment bigint,p_expected_operation bigint,p_reason text) returns jsonb
language sql security invoker set search_path='' as $$select scansafe_private.release_reviewed(p_group_id,p_expected_assignment,p_expected_operation,p_reason)$$;
revoke all on function scansafe_private.release_review(bigint),scansafe_private.release_reviewed(bigint,bigint,bigint,text),public.get_scansafe_release_review(bigint),public.release_scansafe_reviewed(bigint,bigint,bigint,text) from public,anon,authenticated;
grant execute on function scansafe_private.release_review(bigint),scansafe_private.release_reviewed(bigint,bigint,bigint,text),public.get_scansafe_release_review(bigint),public.release_scansafe_reviewed(bigint,bigint,bigint,text) to authenticated;
-- Old entry points must not bypass the reviewed assignment check. Owner-internal call retained.
revoke execute on function public.release_scansafe_group(bigint,text),public.release_group_assignment(bigint) from public,anon,authenticated;
notify pgrst,'reload schema';
