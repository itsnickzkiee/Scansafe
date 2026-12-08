-- Use the latest matching reported roster contact if present; refuse conflicting or malformed numbers.
create or replace function scansafe_private.sms_number(p_owner uuid) returns text language sql stable security definer set search_path='' as $$
 with own as (
 select e.evacuee_id,e.group_id,nullif(btrim(e.contact_number),'') contact
 from public.evacuees e join public.profiles p on p.id=e.auth_user_id and p.role='evacuee'
 where e.auth_user_id=p_owner
 ), candidate as (
 select o.contact,nullif(btrim(r.primary_contact),'') roster_contact
 from own o left join lateral (
 select primary_contact from scansafe_private.household_roster_submissions r where r.evacuee_id=o.evacuee_id and r.group_id=o.group_id order by r.revision desc limit 1
 ) r on true
 ), normalized as (
 select case when contact ~ '^09[0-9]{9}$' then contact when contact ~ '^[+]?[6]39[0-9]{9}$' then '0'||right(contact,10) when contact ~ '^9[0-9]{9}$' then '0'||contact end local_number,
 case when roster_contact ~ '^09[0-9]{9}$' then roster_contact when roster_contact ~ '^[+]?[6]39[0-9]{9}$' then '0'||right(roster_contact,10) when roster_contact ~ '^9[0-9]{9}$' then '0'||roster_contact end roster_number,contact,roster_contact from candidate
 )
 select case when count(*)=1 then max(case when (contact is null or local_number is not null) and (roster_contact is null or roster_number is not null) and (local_number is null or roster_number is null or local_number=roster_number) then coalesce(roster_number,local_number) end) end from normalized
$$;
revoke all on function scansafe_private.sms_number(uuid) from public,anon,authenticated;
notify pgrst,'reload schema';
