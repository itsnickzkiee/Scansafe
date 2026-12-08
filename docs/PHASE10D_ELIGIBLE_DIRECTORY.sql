create function scansafe_private.allocation_eligible_groups() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare op bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 select operation_id into op from public.scansafe_operations where status='active';
 if op is null then return '[]'::jsonb;end if;
 return (select coalesce(jsonb_agg(to_jsonb(q) order by q.group_id),'[]'::jsonb) from (
 select g.group_id,e.full_name,g.group_size,e.approval_status,e.current_status
 from public.evacuee_groups g join public.evacuees e on e.group_id=g.group_id
 where e.approval_status='approved' and coalesce(e.current_status,'')<>'released' and g.group_size>0 and e.group_size=g.group_size
 and (select count(*) from public.evacuees x where x.group_id=g.group_id)=1
 and exists(select 1 from public.barcodes b where b.evacuee_id=e.evacuee_id and b.status='active')
 and not exists(select 1 from public.accommodation_assignments a where a.group_id=g.group_id and a.assignment_status='active')
 and not exists(select 1 from public.scansafe_operation_stays st where st.operation_id=op and st.group_id=g.group_id and st.status='released')
 ) q);
end$$;
create function public.get_scansafe_allocation_eligible_groups() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.allocation_eligible_groups()$$;
revoke all on function scansafe_private.allocation_eligible_groups(),public.get_scansafe_allocation_eligible_groups() from public,anon,authenticated;
grant execute on function scansafe_private.allocation_eligible_groups(),public.get_scansafe_allocation_eligible_groups() to authenticated;
notify pgrst,'reload schema';
