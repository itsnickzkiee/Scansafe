-- Pairing/transport only. No attendance or allocation writes.
begin;
create table scansafe_private.mobile_scanner_sessions(
 id uuid primary key default gen_random_uuid(), owner_id uuid not null references auth.users(id) on delete cascade,
 code_hash text not null unique, operation_id bigint not null references public.scansafe_operations(operation_id),
 created_at timestamptz not null default now(), pair_expires timestamptz not null default now()+interval '5 minutes',
 paired_at timestamptz, device_token uuid unique, expires_at timestamptz not null default now()+interval '8 hours',
 revoked_at timestamptz
);
create unique index mobile_scanner_one_active on scansafe_private.mobile_scanner_sessions(owner_id) where revoked_at is null;
create table scansafe_private.mobile_scanner_attempts(owner_id uuid primary key references auth.users(id) on delete cascade,window_start timestamptz not null, attempts integer not null);
create table scansafe_private.mobile_scanner_captures(
 id uuid primary key default gen_random_uuid(), session_id uuid not null references scansafe_private.mobile_scanner_sessions(id) on delete cascade,
 request_id uuid not null, barcode text not null, full_name text, valid boolean not null,
 captured_at timestamptz not null default now(), reviewed_at timestamptz,
 unique(session_id,request_id),unique(session_id,barcode)
);
alter table scansafe_private.mobile_scanner_sessions enable row level security;
alter table scansafe_private.mobile_scanner_attempts enable row level security;
alter table scansafe_private.mobile_scanner_captures enable row level security;
revoke all on scansafe_private.mobile_scanner_sessions,scansafe_private.mobile_scanner_attempts,scansafe_private.mobile_scanner_captures from public,anon,authenticated;
create function public.scansafe_mobile_scanner(p_action text,p_session uuid default null,p_token uuid default null,p_code text default null,p_request uuid default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=auth.uid(); op bigint; s scansafe_private.mobile_scanner_sessions%rowtype; c scansafe_private.mobile_scanner_captures%rowtype; code text; packet jsonb; attempts int; n int; rows jsonb;
begin
 if a is null or coalesce(public.current_user_role(),'') not in ('admin','staff') then raise exception using errcode='42501',message='Authorized staff required'; end if;
 -- Serialize all session transitions and submissions for the authenticated owner.
 perform pg_advisory_xact_lock(hashtextextended('mobile-scanner:'||a::text,0));
 select min(operation_id) into op from public.scansafe_operations where status='active' having count(*)=1;
 -- Expire stale sessions and purge their short-lived captures on the next authorized request.
 update scansafe_private.mobile_scanner_sessions set revoked_at=now(),device_token=null where owner_id=a and revoked_at is null and (expires_at<=now() or (paired_at is null and pair_expires<=now()) or operation_id is distinct from op);
 delete from scansafe_private.mobile_scanner_captures where session_id in (select id from scansafe_private.mobile_scanner_sessions where owner_id=a and revoked_at is not null);
 if p_action='disconnect' then
   update scansafe_private.mobile_scanner_sessions set revoked_at=now(),device_token=null where id=p_session and owner_id=a and revoked_at is null;
   delete from scansafe_private.mobile_scanner_captures where session_id in (select id from scansafe_private.mobile_scanner_sessions where id=p_session and owner_id=a and revoked_at is not null);
   return jsonb_build_object('status','disconnected');
 end if;
 if op is null then return jsonb_build_object('status','no_operation'); end if;
 if p_action='current' then
   select * into s from scansafe_private.mobile_scanner_sessions where owner_id=a and operation_id=op and revoked_at is null;
   if not found then return jsonb_build_object('status','disconnected');end if;
   return jsonb_build_object('status',case when s.paired_at is null then 'waiting' else 'connected' end,'session_id',s.id,'pair_expires',s.pair_expires,'expires_at',s.expires_at);
 end if;
 if p_action='create' then
   -- One open session, previous code and token immediately invalidated. No code reuse.
   select count(*) into n from scansafe_private.mobile_scanner_sessions where owner_id=a and created_at>now()-interval '1 minute';
   if n>=5 then return jsonb_build_object('status','rate_limited');end if;
   update scansafe_private.mobile_scanner_sessions set revoked_at=now(),device_token=null where owner_id=a and revoked_at is null;
   delete from scansafe_private.mobile_scanner_captures where session_id in (select id from scansafe_private.mobile_scanner_sessions where owner_id=a and revoked_at is not null);
   loop
     code:=upper(substr(replace(gen_random_uuid()::text,'-',''),1,12));
     insert into scansafe_private.mobile_scanner_sessions(owner_id,code_hash,operation_id) values(a,encode(sha256(convert_to(code,'UTF8')),'hex'),op) on conflict(code_hash) do nothing returning * into s;
     exit when found;
   end loop;
   return jsonb_build_object('status','waiting','session_id',s.id,'code',code,'pair_expires',s.pair_expires,'expires_at',s.expires_at);
 elsif p_action='pair' then
   insert into scansafe_private.mobile_scanner_attempts(owner_id,window_start,attempts) values(a,now(),1)
   on conflict(owner_id) do update set attempts=case when scansafe_private.mobile_scanner_attempts.window_start<=now()-interval '1 minute' then 1 else scansafe_private.mobile_scanner_attempts.attempts+1 end,window_start=case when scansafe_private.mobile_scanner_attempts.window_start<=now()-interval '1 minute' then now() else scansafe_private.mobile_scanner_attempts.window_start end returning mobile_scanner_attempts.attempts into attempts;
   if attempts>5 then return jsonb_build_object('status','rate_limited');end if;
   code:=upper(trim(coalesce(p_code,'')));
   if code !~ '^[A-F0-9]{12}$' then return jsonb_build_object('status','invalid_code');end if;
   update scansafe_private.mobile_scanner_sessions set paired_at=now(),device_token=gen_random_uuid()
   where owner_id=a and operation_id=op and revoked_at is null and paired_at is null and pair_expires>now() and expires_at>now() and code_hash=encode(sha256(convert_to(code,'UTF8')),'hex') returning * into s;
   if not found then return jsonb_build_object('status','invalid_code');end if;
   return jsonb_build_object('status','connected','session_id',s.id,'token',s.device_token,'expires_at',s.expires_at);
 end if;
 select * into s from scansafe_private.mobile_scanner_sessions where id=p_session and owner_id=a and operation_id=op and revoked_at is null and expires_at>now();
 if not found then return jsonb_build_object('status','disconnected');end if;
 if p_action='desktop' then
   if s.paired_at is null then return jsonb_build_object('status',case when s.pair_expires>now() then 'waiting' else 'expired' end,'rows','[]'::jsonb);end if;
   select coalesce(jsonb_agg(jsonb_build_object('id',id,'barcode',barcode,'name',full_name,'valid',valid,'captured_at',captured_at,'reviewed_at',reviewed_at) order by captured_at desc),'[]'::jsonb) into rows from scansafe_private.mobile_scanner_captures where session_id=s.id;
   return jsonb_build_object('status','connected','rows',rows);
 end if;
 if s.paired_at is null or p_token is null or s.device_token is distinct from p_token then return jsonb_build_object('status','disconnected');end if;
 if p_action='capture' then
   code:=trim(coalesce(p_code,''));
   if p_request is null or length(code) not between 1 and 200 or code ~ '[[:cntrl:]]' then return jsonb_build_object('status','invalid_barcode');end if;
   select * into c from scansafe_private.mobile_scanner_captures where session_id=s.id and (request_id=p_request or barcode=code) order by captured_at limit 1;
   if found then return jsonb_build_object('status','duplicate','id',c.id,'name',c.full_name,'valid',c.valid,'captured_at',c.captured_at);end if;
   select count(*) into n from scansafe_private.mobile_scanner_captures where session_id=s.id;
   if n>=100 then return jsonb_build_object('status','session_full');end if;
   -- Existing read-only household verification; never invoke attendance writes.
   packet:=public.lookup_scansafe_household_attendance(code);
   insert into scansafe_private.mobile_scanner_captures(session_id,request_id,barcode,full_name,valid)
   values(s.id,p_request,code,case when packet->>'valid'='true' then left(packet->>'full_name',200) end,coalesce(packet->>'valid'='true',false)) returning * into c;
   return jsonb_build_object('status','captured','id',c.id,'name',c.full_name,'valid',c.valid,'captured_at',c.captured_at);
 elsif p_action='mobile' then
   select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',full_name,'valid',valid,'captured_at',captured_at,'reviewed_at',reviewed_at) order by captured_at desc),'[]'::jsonb) into rows from scansafe_private.mobile_scanner_captures where session_id=s.id;
   return jsonb_build_object('status','connected','rows',rows);
 end if;
 raise exception using errcode='22023',message='Invalid scanner action';
end$$;
revoke all on function public.scansafe_mobile_scanner(text,uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.scansafe_mobile_scanner(text,uuid,uuid,text,uuid) to authenticated;
commit;
