-- Staging candidate after all SMS event candidates. Existing RPC remains compatible.
begin;
create or replace function scansafe_private.sms_dashboard() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare counts jsonb; rows jsonb; total bigint; last_textbee timestamptz; last_semaphore timestamptz;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 with effective as (
 select case when status='queued' and expires_at<=now() then 'expired' when status='processing' and claimed_at<now()-interval '2 minutes' then 'uncertain' else status end status
 from scansafe_private.sms_outbox
 ), grouped as (select status,count(*) n from effective group by status)
 select coalesce(jsonb_object_agg(status,n),'{}'::jsonb),coalesce(sum(n),0) into counts,total from grouped;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.sms_id desc),'[]'::jsonb) into rows from (
 select s.sms_id,s.kind,case when s.status='queued' and s.expires_at<=now() then 'expired' when s.status='processing' and s.claimed_at<now()-interval '2 minutes' then 'uncertain' else s.status end status,
 s.created_at,s.expires_at,s.updated_at,s.notification_id,s.provider_id,
 case when s.claimed_at is not null then s.delivery_provider else null end as delivery_provider
 from scansafe_private.sms_outbox s order by s.sms_id desc limit 100) q;
 select max(updated_at) filter(where delivery_provider='textbee' and provider_id is not null),
 max(updated_at) filter(where delivery_provider='semaphore' and provider_id is not null)
 into last_textbee,last_semaphore from scansafe_private.sms_outbox;
 return jsonb_build_object('viewer_id',auth.uid(),'jobs',rows,'summary',jsonb_build_object('total',total,'counts',counts,'as_of',now(),'textbee_receipt_record_updated_at',last_textbee,'semaphore_receipt_record_updated_at',last_semaphore));
end$$;
commit;
