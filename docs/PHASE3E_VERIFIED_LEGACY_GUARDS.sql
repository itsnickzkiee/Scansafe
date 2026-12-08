-- Phase 3E follow-up: verified legacy households also use visit guards.
do $$
declare d text; old_text text; new_text text;
begin
 old_text:='not exists(select 1 from public.evacuees where group_id=new.group_id and registration_require_roster)';
 new_text:='not (exists(select 1 from public.evacuees where group_id=new.group_id and registration_require_roster) or exists(select 1 from scansafe_private.verified_household_members where group_id=new.group_id))';
 select pg_get_functiondef('scansafe_private.prepare_member_readmission()'::regprocedure) into d;
 if strpos(d,old_text)=0 then raise exception 'Readmission guard differs';end if;
 execute replace(d,old_text,new_text);
 old_text:='exists(select 1 from public.evacuees e where e.group_id=new.group_id and e.registration_require_roster)';
 new_text:='(exists(select 1 from public.evacuees e where e.group_id=new.group_id and e.registration_require_roster) or exists(select 1 from scansafe_private.verified_household_members where group_id=new.group_id))';
 select pg_get_functiondef('scansafe_private.guard_household_group_checkin()'::regprocedure) into d;
 if strpos(d,old_text)=0 then raise exception 'Checkin guard differs';end if;
 execute replace(d,old_text,new_text);
end$$;
notify pgrst,'reload schema';
