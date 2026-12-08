create function scansafe_private.pending_household_corrections() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'total',(select count(*) from scansafe_private.household_correction_requests r join public.evacuees e on e.evacuee_id=r.evacuee_id and e.auth_user_id=r.owner_id and e.group_id=r.group_id where r.status='pending'),'items',(select coalesce(jsonb_agg(to_jsonb(q) order by q.request_id),'[]'::jsonb) from (select r.request_id,r.evacuee_id,r.category,r.created_at from scansafe_private.household_correction_requests r join public.evacuees e on e.evacuee_id=r.evacuee_id and e.auth_user_id=r.owner_id and e.group_id=r.group_id where r.status='pending' order by r.request_id limit 100) q));
end$$;
create function public.get_scansafe_pending_household_corrections() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.pending_household_corrections()$$;
revoke all on function scansafe_private.pending_household_corrections(),public.get_scansafe_pending_household_corrections() from public,anon,authenticated;
grant execute on function scansafe_private.pending_household_corrections(),public.get_scansafe_pending_household_corrections() to authenticated;
notify pgrst,'reload schema';
