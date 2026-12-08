-- Minimal live advisory packet, separate from original map legend and GBEAA.
create function scansafe_private.capacity_advisory_packet() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare threshold integer; ver integer;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 select advisory_percent,version into threshold,ver from scansafe_private.operational_settings where singleton;
 if threshold is null then raise exception 'Shared advisory unavailable';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'advisory_percent',threshold,'version',ver,
 'active_count',(select count(*) from public.accommodation_spaces where status<>'inactive'),
 'spaces',(select coalesce(jsonb_agg(to_jsonb(q) order by q.shelter_id,q.space_code),'[]'::jsonb) from (select space_id,shelter_id,space_code,coalesce(space_name,space_code) space_name,capacity,current_occupancy reserved from public.accommodation_spaces where status<>'inactive' and current_occupancy::bigint*100>=capacity::bigint*threshold) q));
end$$;
create function public.get_scansafe_capacity_advisory() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.capacity_advisory_packet()$$;
revoke all on function scansafe_private.capacity_advisory_packet(),public.get_scansafe_capacity_advisory() from public,anon,authenticated;
grant execute on function scansafe_private.capacity_advisory_packet(),public.get_scansafe_capacity_advisory() to authenticated;
notify pgrst,'reload schema';
