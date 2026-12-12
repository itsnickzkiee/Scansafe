-- DISPOSABLE SCHEMA-PARITY TEST ONLY. DO NOT APPLY TO LIVE SUPABASE.
-- Reject old automatic allocation and unsupported legacy/manual paths.
-- Existing member attendance with a complete reservation remains unchanged.
begin;
CREATE OR REPLACE FUNCTION public.assign_group_gbeaa(p_group_id bigint)
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION public.scansafe_ops_gbeaa_base(p_group_id bigint)
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION public.gbeaa_recommend_space(p_group_id bigint)
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION public.gbeaa_current_recommendations()
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION public.scansafe_ops_manual_base(p_group_id bigint, p_space_code text)
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION public.scan_and_assign_evacuee(p_barcode_value text)
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION public.confirm_scansafe_readmission(p_barcode_value text)
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION public.scansafe_scan_and_assign_canonical(p_barcode_value text)
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION public.scansafe_readmission_scan_base(p_barcode_value text)
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION public.scansafe_ops_scan_base(p_barcode_value text)
returns jsonb language plpgsql security invoker set search_path='' as $f$
begin
 raise exception using errcode='P5504',message='Legacy allocation unavailable in ILP cutover candidate. Use authorized review.';
end$f$;

CREATE OR REPLACE FUNCTION scansafe_private.household_attendance_packet(p_barcode_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d jsonb; sid bigint; people jsonb; latest public.scansafe_operation_stays%rowtype; roster jsonb; ready boolean;
begin
 d:=scansafe_private.household_scan_packet(p_barcode_value);
 if d->>'mode'='blocked' and d->>'valid'='true' and d->>'operation_id' is not null then
  roster:=scansafe_private.read_verified_members((d->>'evacuee_id')::bigint);
  select * into latest from public.scansafe_operation_stays where group_id=(d->>'group_id')::bigint and status='released' and released_at is not null order by released_at desc,stay_id desc limit 1;
  if roster->>'state'='verified' and latest.stay_id is not null and exists(select 1 from public.evacuees where evacuee_id=(d->>'evacuee_id')::bigint and current_status='released') and not exists(select 1 from public.accommodation_assignments where group_id=latest.group_id and assignment_status='active') and not exists(select 1 from scansafe_private.member_visits v join public.scansafe_operation_stays s on s.stay_id=v.stay_id where s.group_id=latest.group_id and v.departed_at is null) then
   ready:=now()>=latest.released_at+interval '12 hours';
   return d||jsonb_build_object('readmission_ready',ready,'cooldown_until',latest.released_at+interval '12 hours','review_token',md5((d->>'review_token')||latest.stay_id::text||latest.released_at::text||ready::text),'message',case when ready then 'Eligible for confirmed household readmission. No member arrival is inferred.' else 'Automatic readmission cooldown is active. Refer urgent shelter needs to authorized personnel.' end);
  end if;
 end if;
 if d->>'mode' is distinct from 'members' then return d; end if;
 select stay_id into sid from public.scansafe_operation_stays where operation_id=(d->>'operation_id')::bigint and group_id=(d->>'group_id')::bigint;
 select coalesce(jsonb_agg(m.value||jsonb_build_object('departed_at',x.departed_at) order by m.ordinality),'[]'::jsonb) into people
 from jsonb_array_elements(d->'members') with ordinality m(value,ordinality)
 left join scansafe_private.member_departures x on x.stay_id=sid and x.person_id=(m.value->>'person_id')::uuid;
 return d||jsonb_build_object('members',people,'review_token',md5((d->>'review_token')||people::text),
 'space_id',(select a.space_id from public.accommodation_assignments a
 where a.group_id=(d->>'group_id')::bigint and a.operation_id=(d->>'operation_id')::bigint
 and a.assignment_status='active' and a.occupant_count=(d->>'group_size')::integer));
end$function$;
commit;
