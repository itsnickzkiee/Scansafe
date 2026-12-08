-- Phase 5B: explicit support routing and administrator-designated contact.
create table scansafe_private.support_duty(
 duty_id bigint generated always as identity primary key,
 staff_id uuid not null, starts_at timestamptz not null default now(), ends_at timestamptz not null,
 assigned_by uuid not null, reason text not null check(length(btrim(reason)) between 1 and 300),
 check(ends_at>starts_at and ends_at<=starts_at+interval '12 hours')
);
create table scansafe_private.support_message_receipts(
 sender_id uuid not null, client_token uuid not null, receiver_id uuid not null,
 message_id bigint not null unique references public.messages(message_id),
 primary key(sender_id,client_token)
);
alter table scansafe_private.support_duty enable row level security;
alter table scansafe_private.support_message_receipts enable row level security;
revoke all on scansafe_private.support_duty,scansafe_private.support_message_receipts from public,anon,authenticated;
create function scansafe_private.support_contact_packet() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_role text:=public.current_user_role(); latest scansafe_private.support_duty%rowtype; contact jsonb; duty jsonb;
begin
 if auth.uid() is null or v_role is null or v_role not in ('admin','staff','evacuee') then raise exception using errcode='42501',message='ScanSafe account required';end if;
 select * into latest from scansafe_private.support_duty order by duty_id desc limit 1;
 if latest.ends_at>now() then
 select jsonb_build_object('user_id',p.id,'full_name',p.full_name,'ends_at',latest.ends_at,'duty_id',latest.duty_id) into duty from public.profiles p where p.id=latest.staff_id and p.role in ('admin','staff');
 end if;
 if v_role='evacuee' then contact:=coalesce(duty,public.get_my_scansafe_message_contact());end if;
 return jsonb_build_object('viewer_id',auth.uid(),'can_manage',v_role='admin','contact',contact,'designated',duty,'last_duty_id',latest.duty_id,'personnel',case when v_role='admin' then (select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.full_name,'role',p.role) order by p.full_name,p.id),'[]'::jsonb) from public.profiles p where p.role in ('admin','staff')) else '[]'::jsonb end);
end$$;
create function scansafe_private.designate_support(p_staff_id uuid,p_hours integer,p_reason text,p_expected_duty bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_id bigint; prior bigint; t text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_hours is null or p_hours not between 1 and 12 or length(t) not between 1 and 300 then raise exception 'Enter valid duty duration and reason';end if;
 perform pg_advisory_xact_lock(1363433501::bigint);
 select duty_id into prior from scansafe_private.support_duty order by duty_id desc limit 1;
 if prior is distinct from p_expected_duty then raise exception using errcode='40001',message='Support designation changed; refresh';end if;
 if not exists(select 1 from public.profiles where id=p_staff_id and role in ('admin','staff')) then raise exception 'Select current staff account';end if;
 insert into scansafe_private.support_duty(staff_id,ends_at,assigned_by,reason) values(p_staff_id,now()+make_interval(hours=>p_hours),auth.uid(),t) returning duty_id into v_id;
 perform public.log_scansafe_audit('support_contact_designated','support',v_id::text,jsonb_build_object('staff_id',p_staff_id,'hours',p_hours));
 return scansafe_private.support_contact_packet();
end$$;
create function scansafe_private.send_support_message(p_receiver uuid,p_message text,p_token uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare m text:=btrim(coalesce(p_message,'')); r public.messages%rowtype; v_contact jsonb; v_id bigint;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 if p_receiver is null or p_token is null or length(m) not between 1 and 2000 then raise exception using errcode='22023',message='Invalid message or recipient';end if;
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||p_token::text,0));
 select q.* into r from scansafe_private.support_message_receipts x join public.messages q on q.message_id=x.message_id where x.sender_id=auth.uid() and x.client_token=p_token;
 if found then
  if r.receiver_id is distinct from p_receiver or r.message_text is distinct from m then raise exception using errcode='22023',message='Retry token belongs to another message';end if;
 else
  v_contact:=scansafe_private.support_contact_packet()->'contact';
  if v_contact->>'user_id' is distinct from p_receiver::text then raise exception using errcode='40001',message='Support contact changed; refresh before sending';end if;
  if not exists(select 1 from public.profiles where id=p_receiver and role in ('admin','staff')) then raise exception 'Support account unavailable';end if;
  insert into public.messages(sender_id,receiver_id,message_text,sent_at) values(auth.uid(),p_receiver,m,now()) returning * into r;
  insert into scansafe_private.support_message_receipts(sender_id,client_token,receiver_id,message_id) values(auth.uid(),p_token,p_receiver,r.message_id);
 end if;
 return jsonb_build_object('owner_id',auth.uid(),'message_id',r.message_id,'receiver_id',r.receiver_id,'sent_at',r.sent_at);
end$$;
-- Legacy send path also uses current displayed support contact and validates length.
create or replace function public.send_message_to_scansafe_admin(p_message text) returns bigint language plpgsql security definer set search_path='' as $$
declare d jsonb; c jsonb;
begin
 c:=scansafe_private.support_contact_packet()->'contact';
 d:=scansafe_private.send_support_message((c->>'user_id')::uuid,p_message,gen_random_uuid());
 return (d->>'message_id')::bigint;
end$$;
create function public.get_scansafe_support_contact() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.support_contact_packet()$$;
create function public.designate_scansafe_support_contact(p_staff_id uuid,p_hours integer,p_reason text,p_expected_duty bigint) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.designate_support(p_staff_id,p_hours,p_reason,p_expected_duty)$$;
create function public.send_scansafe_support_message(p_receiver uuid,p_message text,p_token uuid) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.send_support_message(p_receiver,p_message,p_token)$$;
do $$declare f regprocedure;begin
 foreach f in array array['scansafe_private.support_contact_packet()','scansafe_private.designate_support(uuid,integer,text,bigint)','scansafe_private.send_support_message(uuid,text,uuid)','public.get_scansafe_support_contact()','public.designate_scansafe_support_contact(uuid,integer,text,bigint)','public.send_scansafe_support_message(uuid,text,uuid)','public.send_message_to_scansafe_admin(text)']::regprocedure[] loop
 execute format('revoke all on function %s from public,anon,authenticated',f);
 execute format('grant execute on function %s to authenticated',f);
 end loop;
end$$;
notify pgrst,'reload schema';
