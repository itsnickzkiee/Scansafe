-- Read-only preview candidate. No publish, queue or provider changes.
begin;
create or replace function scansafe_private.sms_broadcast_candidates(p_scope text)
returns table(owner_id uuid,consent_at timestamptz) language sql stable security definer set search_path='' as $$
 select distinct on(p.number) p.owner_id,p.updated_at
 from scansafe_private.sms_preferences p join public.profiles pr on pr.id=p.owner_id and pr.role='evacuee'
 join public.evacuees e on e.auth_user_id=p.owner_id
 where p.enabled and p.number ~ '^09[0-9]{9}$' and p.number=scansafe_private.sms_number(p.owner_id)
 and (p_scope='registered' or p_scope='approved' and e.approval_status='approved')
 order by p.number,p.owner_id
$$;
revoke all on function scansafe_private.sms_broadcast_candidates(text) from public,anon,authenticated;
create or replace function scansafe_private.preview_sms_broadcast(p_scope text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c int;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_scope is null or p_scope not in ('registered','approved') then raise exception using errcode='22023',message='Invalid recipient scope';end if;
 select count(*) into c from scansafe_private.sms_broadcast_candidates(p_scope);
 return jsonb_build_object('owner_id',auth.uid(),'scope',p_scope,'eligible_numbers',c,'limit',200);
end$$;
create or replace function public.stage_preview_scansafe_sms_broadcast(p_scope text) returns jsonb language sql stable security invoker set search_path='' as $$ select scansafe_private.preview_sms_broadcast(p_scope) $$;
revoke all on function scansafe_private.preview_sms_broadcast(text),public.stage_preview_scansafe_sms_broadcast(text) from public,anon,authenticated;
grant execute on function scansafe_private.preview_sms_broadcast(text),public.stage_preview_scansafe_sms_broadcast(text) to authenticated;
commit;
