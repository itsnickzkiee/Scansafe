-- Prevent new operational responsibility from being assigned concurrently to a suspended account.
create function scansafe_private.require_active_personnel(p_id uuid) returns void language plpgsql security definer set search_path='' as $$
declare r text;
begin
 if p_id is null then return;end if;
 select role into r from public.profiles where id=p_id for share;
 if r is null or r not in ('admin','staff') then raise exception using errcode='22023',message='Select an active authorized personnel account';end if;
end$$;
create function scansafe_private.guard_personnel_need_assignment() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.assigned_staff_id is not null and new.status in ('pending','preparing','ready_for_pickup','for_delivery') and (tg_op='INSERT' or new.assigned_staff_id is distinct from old.assigned_staff_id or new.status is distinct from old.status) then perform scansafe_private.require_active_personnel(new.assigned_staff_id);end if;
 return new;
end$$;
create trigger scansafe_active_staff_need_assignment before insert or update of assigned_staff_id,status on public.need_requests for each row execute function scansafe_private.guard_personnel_need_assignment();
create function scansafe_private.guard_personnel_duty_assignment() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.cancelled_at is null and new.ends_at>now() then perform scansafe_private.require_active_personnel(new.staff_id);end if;
 return new;
end$$;
create trigger scansafe_active_staff_duty_assignment before insert or update of staff_id,starts_at,ends_at,cancelled_at on scansafe_private.personnel_duties for each row execute function scansafe_private.guard_personnel_duty_assignment();
create function scansafe_private.guard_support_assignment() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.ends_at>now() then perform scansafe_private.require_active_personnel(new.staff_id);end if;
 return new;
end$$;
create trigger scansafe_active_support_staff before insert or update of staff_id,starts_at,ends_at on scansafe_private.support_duty for each row execute function scansafe_private.guard_support_assignment();
revoke all on function scansafe_private.require_active_personnel(uuid),scansafe_private.guard_personnel_need_assignment(),scansafe_private.guard_personnel_duty_assignment(),scansafe_private.guard_support_assignment() from public,anon,authenticated;
-- Prevent suspended staff from using broad authenticated direct-table policies.
create policy scansafe_suspended_staff_spaces_guard on public.accommodation_spaces as restrictive for select to authenticated using (public.current_user_role() is distinct from 'suspended_staff');
create policy scansafe_suspended_staff_shelters_guard on public.shelters as restrictive for select to authenticated using (public.current_user_role() is distinct from 'suspended_staff');
create policy scansafe_suspended_staff_messages_guard on public.messages as restrictive for all to authenticated using (public.current_user_role() is distinct from 'suspended_staff') with check (public.current_user_role() is distinct from 'suspended_staff');
create policy scansafe_suspended_staff_notifications_guard on public.notifications as restrictive for all to authenticated using (public.current_user_role() is distinct from 'suspended_staff') with check (public.current_user_role() is distinct from 'suspended_staff');
create policy scansafe_suspended_staff_reads_guard on public.notification_reads as restrictive for all to authenticated using (public.current_user_role() is distinct from 'suspended_staff') with check (public.current_user_role() is distinct from 'suspended_staff');
notify pgrst,'reload schema';
