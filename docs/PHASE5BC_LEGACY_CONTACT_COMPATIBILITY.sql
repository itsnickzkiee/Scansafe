-- Keep older client contact lookup aligned with support routing.
do $$
declare d text; marker text:='FUNCTION public.get_my_scansafe_message_contact()';
begin
 select pg_get_functiondef('public.get_my_scansafe_message_contact()'::regprocedure) into d;
 if strpos(d,marker)=0 then raise exception 'Legacy contact signature changed';end if;
 execute replace(d,marker,'FUNCTION scansafe_private.previous_support_contact()');
 select pg_get_functiondef('scansafe_private.support_contact_packet()'::regprocedure) into d;
 if strpos(d,'public.get_my_scansafe_message_contact()')=0 then raise exception 'Fallback marker missing';end if;
 execute replace(d,'public.get_my_scansafe_message_contact()','scansafe_private.previous_support_contact()');
end$$;
revoke all on function scansafe_private.previous_support_contact() from public,anon,authenticated;
create or replace function public.get_my_scansafe_message_contact() returns jsonb language sql stable security definer set search_path='' as $$
select nullif(scansafe_private.support_contact_packet()->'contact','null'::jsonb)
$$;
revoke all on function public.get_my_scansafe_message_contact() from public,anon,authenticated;
grant execute on function public.get_my_scansafe_message_contact() to authenticated;
notify pgrst,'reload schema';
