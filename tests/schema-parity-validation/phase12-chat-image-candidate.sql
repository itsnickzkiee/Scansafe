-- Candidate only. Verify on isolated staging Storage before production migration.
begin;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('scansafe-chat-media','scansafe-chat-media',false,5242880,array['image/jpeg','image/png','image/webp']);
create table scansafe_private.chat_attachments(
 message_id bigint primary key references public.messages(message_id) on delete restrict,
 object_path text unique not null,
 mime text not null check(mime in ('image/jpeg','image/png','image/webp')),
 byte_size bigint not null check(byte_size between 1 and 5242880)
);
alter table scansafe_private.chat_attachments enable row level security;
revoke all on scansafe_private.chat_attachments from public,anon,authenticated;
create function scansafe_private.chat_participant(p_id bigint) returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and public.current_user_role() in ('evacuee','admin','staff') and exists(select 1 from public.messages m where m.message_id=p_id and auth.uid() in (m.sender_id,m.receiver_id))
$$;
create function scansafe_private.chat_object_readable(p_path text) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from scansafe_private.chat_attachments a where a.object_path=p_path and scansafe_private.chat_participant(a.message_id))
$$;
create function scansafe_private.chat_object_uploadable(p_path text) returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and public.current_user_role()='evacuee' and p_path ~ ('^'||auth.uid()::text||'/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$')
$$;
create policy scansafe_chat_insert on storage.objects for insert to authenticated with check(bucket_id='scansafe-chat-media' and scansafe_private.chat_object_uploadable(name));
create policy scansafe_chat_insert_guard on storage.objects as restrictive for insert to authenticated with check(bucket_id<>'scansafe-chat-media' or scansafe_private.chat_object_uploadable(name));
create policy scansafe_chat_select on storage.objects for select to authenticated using(bucket_id='scansafe-chat-media' and scansafe_private.chat_object_readable(name));
create policy scansafe_chat_select_guard on storage.objects as restrictive for select to authenticated using(bucket_id<>'scansafe-chat-media' or scansafe_private.chat_object_readable(name));
create policy scansafe_chat_no_update on storage.objects as restrictive for update to authenticated using(bucket_id<>'scansafe-chat-media') with check(bucket_id<>'scansafe-chat-media');
create policy scansafe_chat_no_delete on storage.objects as restrictive for delete to authenticated using(bucket_id<>'scansafe-chat-media');
create policy scansafe_chat_no_anon on storage.objects as restrictive for all to anon using(bucket_id<>'scansafe-chat-media') with check(bucket_id<>'scansafe-chat-media');
create function scansafe_private.read_chat_attachments(p_ids bigint[]) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or public.current_user_role() not in ('evacuee','admin','staff') or public.current_user_role() is null then raise exception using errcode='42501',message='Account required';end if;
 if coalesce(cardinality(p_ids),0)>100 then raise exception using errcode='22023',message='Too many messages';end if;
 return jsonb_build_object('owner_id',auth.uid(),'items',coalesce((select jsonb_agg(to_jsonb(a)) from scansafe_private.chat_attachments a where a.message_id=any(p_ids) and scansafe_private.chat_participant(a.message_id)),'[]'::jsonb));
end$$;
create function public.get_scansafe_chat_attachments(p_ids bigint[]) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.read_chat_attachments(p_ids)$$;
create function scansafe_private.send_support_image(p_owner uuid,p_receiver uuid,p_caption text,p_token uuid,p_mime text,p_size bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare path text; ext text; meta jsonb; receipt jsonb; existing bigint; a scansafe_private.chat_attachments%rowtype; body text:=coalesce(nullif(btrim(p_caption),''),'[Image]');
begin
 if auth.uid() is null or auth.uid() is distinct from p_owner or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 ext:=case p_mime when 'image/jpeg' then 'jpg' when 'image/png' then 'png' when 'image/webp' then 'webp' end;
 if p_token is null or p_receiver is null or ext is null or p_size is null or p_size not between 1 and 5242880 or length(body)>2000 then raise exception using errcode='22023',message='Invalid attachment';end if;
 path:=auth.uid()::text||'/'||p_token::text||'.'||ext;
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||p_token::text,0));
 select message_id into existing from scansafe_private.support_message_receipts where sender_id=auth.uid() and client_token=p_token;
 if found then
  select * into a from scansafe_private.chat_attachments where message_id=existing;
  if not found or a.object_path is distinct from path or a.mime is distinct from p_mime or a.byte_size is distinct from p_size then raise exception using errcode='22023',message='Retry attachment changed';end if;
 else
  select metadata into meta from storage.objects where bucket_id='scansafe-chat-media' and name=path and owner_id=auth.uid()::text;
  if not found or meta->>'mimetype' is distinct from p_mime or meta->>'size' is distinct from p_size::text then raise exception using errcode='22023',message='Uploaded object not confirmed';end if;
 end if;
 receipt:=scansafe_private.send_support_message(p_receiver,body,p_token);
 if existing is null then insert into scansafe_private.chat_attachments values((receipt->>'message_id')::bigint,path,p_mime,p_size);end if;
 return receipt||jsonb_build_object('object_path',path);
end$$;
create function public.send_scansafe_support_image(p_owner uuid,p_receiver uuid,p_caption text,p_token uuid,p_mime text,p_size bigint) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.send_support_image(p_owner,p_receiver,p_caption,p_token,p_mime,p_size)$$;
revoke all on function scansafe_private.chat_participant(bigint),scansafe_private.chat_object_readable(text),scansafe_private.chat_object_uploadable(text),scansafe_private.read_chat_attachments(bigint[]),public.get_scansafe_chat_attachments(bigint[]),scansafe_private.send_support_image(uuid,uuid,text,uuid,text,bigint),public.send_scansafe_support_image(uuid,uuid,text,uuid,text,bigint) from public,anon,authenticated;
grant execute on function scansafe_private.chat_object_readable(text),scansafe_private.chat_object_uploadable(text),scansafe_private.read_chat_attachments(bigint[]),public.get_scansafe_chat_attachments(bigint[]),scansafe_private.send_support_image(uuid,uuid,text,uuid,text,bigint),public.send_scansafe_support_image(uuid,uuid,text,uuid,text,bigint) to authenticated;
commit;
