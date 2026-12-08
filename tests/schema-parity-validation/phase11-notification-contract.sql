-- Phase 11 staged contract extension. Apply only after phase10f-notification-candidate.sql in a disposable database.
create function scansafe_private.set_push_preference_reviewed(p_owner uuid,p_token text,p_enabled boolean,p_confirmed boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare p scansafe_private.push_preferences%rowtype;
begin
 if auth.uid() is null or auth.uid() is distinct from p_owner or not exists(select 1 from public.profiles where id=p_owner and role='evacuee') then raise exception using errcode='42501',message='Current account required';end if;
 -- Serialize preferences on the profile row and avoid cancelling existing jobs on a repeated identical registration.
 perform 1 from public.profiles where id=p_owner for update;
 select * into p from scansafe_private.push_preferences where owner_id=p_owner for update;
 if p_enabled is true and p_confirmed is true and p.enabled is true and p.device_token=p_token then return jsonb_build_object('viewer_id',p_owner,'enabled',true,'revision',p.revision);end if;
 if p_enabled is false and (not found or p.enabled is false) then return jsonb_build_object('viewer_id',p_owner,'enabled',false,'revision',coalesce(p.revision,0));end if;
 return scansafe_private.set_push_preference(p_token,p_enabled,p_confirmed);
end$$;
create function public.stage_set_scansafe_push_preference_v2(p_owner uuid,p_token text,p_enabled boolean,p_confirmed boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.set_push_preference_reviewed(p_owner,p_token,p_enabled,p_confirmed)$$;
create function scansafe_private.read_push_preference() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=auth.uid();p scansafe_private.push_preferences%rowtype;
begin
 if u is null or not exists(select 1 from public.profiles where id=u and role='evacuee') then raise exception using errcode='42501',message='Evacuee account required';end if;
 select * into p from scansafe_private.push_preferences where owner_id=u;
 return jsonb_build_object('viewer_id',u,'enabled',coalesce(p.enabled,false),'revision',coalesce(p.revision,0));
end$$;
create function public.stage_get_scansafe_push_preference() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.read_push_preference()$$;
revoke all on function scansafe_private.set_push_preference_reviewed(uuid,text,boolean,boolean),public.stage_set_scansafe_push_preference_v2(uuid,text,boolean,boolean),scansafe_private.read_push_preference(),public.stage_get_scansafe_push_preference() from public,anon,authenticated;
revoke all on function public.stage_set_scansafe_push_preference(text,boolean,boolean),scansafe_private.set_push_preference(text,boolean,boolean) from public,anon,authenticated;
grant execute on function scansafe_private.set_push_preference_reviewed(uuid,text,boolean,boolean),public.stage_set_scansafe_push_preference_v2(uuid,text,boolean,boolean),scansafe_private.read_push_preference(),public.stage_get_scansafe_push_preference() to authenticated;
