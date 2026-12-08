-- Preserve a current contact-only overlay when the restricted admin correction copies a roster.
create function scansafe_private.carry_reconciled_contact() returns trigger language plpgsql security definer set search_path='' as $$
declare u scansafe_private.household_contact_updates%rowtype; v uuid;
begin
 if not exists(select 1 from scansafe_private.roster_reconciliation_events x where x.evacuee_id=new.evacuee_id and x.group_id=new.group_id and x.action='same_person_correction' and x.new_revision=new.revision and x.actor_id=auth.uid() and x.transaction_id=txid_current()) then return new;end if;
 select auth_user_id into v from public.evacuees where evacuee_id=new.evacuee_id;
 select * into u from scansafe_private.household_contact_updates where evacuee_id=new.evacuee_id order by revision desc limit 1;
 if found and u.owner_id=v and u.group_id=new.group_id and u.roster_revision=new.revision-1 and u.primary_contact=new.primary_contact then
  insert into scansafe_private.household_contact_updates(evacuee_id,group_id,owner_id,revision,roster_revision,primary_contact) values(new.evacuee_id,new.group_id,v,u.revision+1,new.revision,u.primary_contact);
 end if;
 return new;
end$$;
revoke all on function scansafe_private.carry_reconciled_contact() from public,anon,authenticated;
create trigger scansafe_carry_reconciled_contact after insert on scansafe_private.household_roster_submissions for each row execute function scansafe_private.carry_reconciled_contact();
notify pgrst,'reload schema';
