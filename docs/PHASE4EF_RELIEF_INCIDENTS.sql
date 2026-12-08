-- Phase 4E/4F: shelter stock ledger and staff-only operational incident/referral log.
create table scansafe_private.relief_stock(
 stock_id bigint generated always as identity primary key,
 shelter_id bigint not null references public.shelters(shelter_id),
 category text not null check(category in ('food','water','hygiene','bedding','baby')),
 item_name text not null check(length(btrim(item_name)) between 1 and 100),
 item_key text not null, unit text not null check(length(btrim(unit)) between 1 and 30), unit_key text not null,
 quantity numeric not null default 0 check(quantity>=0 and quantity=round(quantity,2)),
 low_threshold numeric not null check(low_threshold>=0 and low_threshold<=1000000),
 version integer not null default 1,
 unique(shelter_id,category,item_key,unit_key)
);
create table scansafe_private.relief_stock_movements(
 movement_id bigint generated always as identity primary key,
 stock_id bigint not null references scansafe_private.relief_stock(stock_id),
 movement_type text not null check(movement_type in ('receipt','adjustment','fulfillment')),
 quantity_delta numeric not null check(quantity_delta<>0),
 balance_after numeric not null check(balance_after>=0),
 reason text not null check(length(btrim(reason)) between 1 and 500),
 fulfillment_id bigint unique references scansafe_private.need_item_fulfillments(fulfillment_id),
 actor_id uuid not null, actor_name text not null, created_at timestamptz not null default now()
);
create table scansafe_private.shelter_incidents(
 incident_id bigint generated always as identity primary key,
 operation_id bigint not null references public.scansafe_operations(operation_id),
 shelter_id bigint not null references public.shelters(shelter_id),
 category text not null check(category in ('medical_referral','facility','sanitation','safety','other')),
 summary text not null check(length(btrim(summary)) between 1 and 500),
 status text not null default 'reported' check(status in ('reported','referred','resolved')),
 referral_destination text, resolution_note text,
 created_by uuid not null, creator_name text not null, created_at timestamptz not null default now(),
 version integer not null default 1
);
create table scansafe_private.shelter_incident_events(
 event_id bigint generated always as identity primary key,
 incident_id bigint not null references scansafe_private.shelter_incidents(incident_id),
 status text not null check(status in ('reported','referred','resolved')),
 note text not null check(length(btrim(note)) between 1 and 500),
 actor_id uuid not null, actor_name text not null, created_at timestamptz not null default now(),
 unique(incident_id,status)
);
alter table scansafe_private.relief_stock enable row level security;
alter table scansafe_private.relief_stock_movements enable row level security;
alter table scansafe_private.shelter_incidents enable row level security;
alter table scansafe_private.shelter_incident_events enable row level security;
revoke all on scansafe_private.relief_stock,scansafe_private.relief_stock_movements,scansafe_private.shelter_incidents,scansafe_private.shelter_incident_events from public,anon,authenticated;
create index relief_movement_stock_idx on scansafe_private.relief_stock_movements(stock_id,movement_id desc);
create function scansafe_private.relief_operations_packet() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'can_manage_stock',public.current_user_role()='admin',
 'operation_id',(select operation_id from public.scansafe_operations where status='active'),
 'shelters',(select coalesce(jsonb_agg(jsonb_build_object('id',shelter_id,'name',shelter_name) order by shelter_id),'[]'::jsonb) from public.shelters),
 'stock',(select coalesce(jsonb_agg(to_jsonb(s) order by shelter_id,category,item_name),'[]'::jsonb) from scansafe_private.relief_stock s),
 'movements',(select coalesce(jsonb_agg(to_jsonb(m)-'actor_id' order by movement_id desc),'[]'::jsonb) from (select * from scansafe_private.relief_stock_movements order by movement_id desc limit 100) m),
 'incidents',(select coalesce(jsonb_agg((to_jsonb(i)-'created_by')||jsonb_build_object('events',(select coalesce(jsonb_agg(to_jsonb(e)-'actor_id' order by event_id),'[]'::jsonb) from scansafe_private.shelter_incident_events e where e.incident_id=i.incident_id)) order by i.incident_id desc),'[]'::jsonb) from (select * from scansafe_private.shelter_incidents order by incident_id desc limit 200) i));
end$$;
create function scansafe_private.create_relief_stock(p_shelter bigint,p_category text,p_item text,p_unit text,p_low numeric) returns jsonb language plpgsql security definer set search_path='' as $$
declare id bigint; name text:=regexp_replace(btrim(coalesce(p_item,'')),'[[:space:]]+',' ','g'); u text:=regexp_replace(btrim(coalesce(p_unit,'')),'[[:space:]]+',' ','g');
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_category is null or p_category not in ('food','water','hygiene','bedding','baby') or length(name) not between 1 and 100 or length(u) not between 1 and 30 or p_low is null or p_low<0 or p_low>1000000 or p_low<>round(p_low,2) then raise exception 'Invalid catalog item';end if;
 insert into scansafe_private.relief_stock(shelter_id,category,item_name,item_key,unit,unit_key,low_threshold) values(p_shelter,p_category,name,lower(name),u,lower(u),p_low) returning stock_id into id;
 perform public.log_scansafe_audit('relief_stock_created','stock',id::text,jsonb_build_object('shelter_id',p_shelter));
 return jsonb_build_object('viewer_id',auth.uid(),'stock_id',id,'quantity',0);
end$$;
create function scansafe_private.move_relief_stock(p_stock bigint,p_version integer,p_delta numeric,p_type text,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare s scansafe_private.relief_stock%rowtype; v_actor text; v_reason text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_type is null or p_type not in ('receipt','adjustment') or p_delta is null or p_delta=0 or abs(p_delta)>1000000 or p_delta<>round(p_delta,2) or (p_type='receipt' and p_delta<0) or length(v_reason) not between 1 and 500 then raise exception 'Valid quantity and reason required';end if;
 select * into s from scansafe_private.relief_stock where stock_id=p_stock for update;
 if not found or s.version is distinct from p_version then raise exception using errcode='40001',message='Stock changed; refresh';end if;
 if s.quantity+p_delta<0 then raise exception 'Insufficient stock';end if;
 select full_name into v_actor from public.profiles where id=auth.uid();
 update scansafe_private.relief_stock set quantity=quantity+p_delta,version=version+1 where stock_id=p_stock;
 insert into scansafe_private.relief_stock_movements(stock_id,movement_type,quantity_delta,balance_after,reason,actor_id,actor_name) values(p_stock,p_type,p_delta,s.quantity+p_delta,v_reason,auth.uid(),coalesce(v_actor,'Administrator'));
 perform public.log_scansafe_audit('relief_stock_moved','stock',p_stock::text,jsonb_build_object('type',p_type,'delta',p_delta));
 return jsonb_build_object('viewer_id',auth.uid(),'stock_id',p_stock,'quantity',s.quantity+p_delta,'version',s.version+1);
end$$;
-- Atomic deduction for catalog-managed categories only. Exact category/name/unit; no fuzzy matching.
create function scansafe_private.deduct_relief_on_handover() returns trigger language plpgsql security definer set search_path='' as $$
declare i public.need_request_items%rowtype; s scansafe_private.relief_stock%rowtype; sid bigint;
begin
 select * into i from public.need_request_items where item_id=new.item_id and request_id=new.request_id;
 if not found then raise exception 'Request item not found';end if;
 if i.category not in ('food','water','hygiene','bedding','baby') then return new;end if;
 select a_space.shelter_id into sid from public.need_requests r join public.accommodation_assignments a on a.group_id=r.group_id and a.operation_id=r.operation_id and a.assignment_status='active' join public.accommodation_spaces a_space on a_space.space_id=a.space_id where r.request_id=new.request_id for share of a;
 if sid is null then raise exception 'Current shelter assignment required';end if;
 select * into s from scansafe_private.relief_stock where shelter_id=sid and category=i.category and item_key=lower(regexp_replace(btrim(i.item_name),'[[:space:]]+',' ','g')) and unit_key=lower(regexp_replace(btrim(i.unit),'[[:space:]]+',' ','g')) for update;
 if not found then raise exception using errcode='22023',message='No exact relief catalog match. Ask administrator to register and receive the actual stock before recording handover';end if;
 if s.quantity<new.quantity then raise exception using errcode='22023',message='Insufficient relief stock; record actual incoming stock before handover confirmation';end if;
 update scansafe_private.relief_stock set quantity=quantity-new.quantity,version=version+1 where stock_id=s.stock_id;
 insert into scansafe_private.relief_stock_movements(stock_id,movement_type,quantity_delta,balance_after,reason,fulfillment_id,actor_id,actor_name)
 values(s.stock_id,'fulfillment',-new.quantity,s.quantity-new.quantity,'Confirmed request item handover',new.fulfillment_id,new.confirmed_by,new.actor_name);
 return new;
end$$;
revoke all on function scansafe_private.deduct_relief_on_handover() from public,anon,authenticated;
create trigger scansafe_deduct_relief_on_handover after insert on scansafe_private.need_item_fulfillments for each row execute function scansafe_private.deduct_relief_on_handover();
create function scansafe_private.create_shelter_incident(p_shelter bigint,p_category text,p_summary text) returns jsonb language plpgsql security definer set search_path='' as $$
declare op bigint; id bigint; v_actor text; note text:=btrim(coalesce(p_summary,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff required';end if;
 if p_category is null or p_category not in ('medical_referral','facility','sanitation','safety','other') or length(note) not between 1 and 500 then raise exception 'Select category and provide operational summary';end if;
 op:=public.scansafe_operations_current();select full_name into v_actor from public.profiles where id=auth.uid();
 insert into scansafe_private.shelter_incidents(operation_id,shelter_id,category,summary,created_by,creator_name) values(op,p_shelter,p_category,note,auth.uid(),coalesce(v_actor,'Shelter staff')) returning incident_id into id;
 insert into scansafe_private.shelter_incident_events(incident_id,status,note,actor_id,actor_name) values(id,'reported',note,auth.uid(),coalesce(v_actor,'Shelter staff'));
 perform public.log_scansafe_audit('shelter_incident_reported','incident',id::text,jsonb_build_object('category',p_category,'shelter_id',p_shelter));
 return jsonb_build_object('viewer_id',auth.uid(),'incident_id',id,'status','reported','version',1);
end$$;
create function scansafe_private.advance_shelter_incident(p_incident bigint,p_version integer,p_status text,p_note text,p_destination text) returns jsonb language plpgsql security definer set search_path='' as $$
declare i scansafe_private.shelter_incidents%rowtype; op bigint; v_actor text; note text:=btrim(coalesce(p_note,'')); dest text:=btrim(coalesce(p_destination,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff required';end if;
 op:=public.scansafe_operations_current();
 select * into i from scansafe_private.shelter_incidents where incident_id=p_incident for update;
 if not found or i.version is distinct from p_version then raise exception using errcode='40001',message='Incident changed; refresh';end if;
 if i.operation_id<>op or length(note) not between 1 and 500 or not ((i.status='reported' and p_status='referred') or (i.status in ('reported','referred') and p_status='resolved' and (i.category<>'medical_referral' or i.status='referred'))) then raise exception 'Invalid incident transition or note';end if;
 if p_status='referred' and length(dest) not between 1 and 150 then raise exception 'Enter confirmed referral recipient or service';end if;
 select full_name into v_actor from public.profiles where id=auth.uid();
 update scansafe_private.shelter_incidents set status=p_status,version=version+1,referral_destination=case when p_status='referred' then dest else referral_destination end,resolution_note=case when p_status='resolved' then note else resolution_note end where incident_id=p_incident;
 insert into scansafe_private.shelter_incident_events(incident_id,status,note,actor_id,actor_name) values(p_incident,p_status,note,auth.uid(),coalesce(v_actor,'Shelter staff'));
 perform public.log_scansafe_audit('shelter_incident_updated','incident',p_incident::text,jsonb_build_object('status',p_status));
 return jsonb_build_object('viewer_id',auth.uid(),'incident_id',p_incident,'status',p_status,'version',i.version+1);
end$$;
-- Public invoker wrappers, explicit authenticated grant only.
create function public.get_scansafe_relief_operations() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.relief_operations_packet()$$;
create function public.create_scansafe_relief_stock(p_shelter bigint,p_category text,p_item text,p_unit text,p_low numeric) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.create_relief_stock(p_shelter,p_category,p_item,p_unit,p_low)$$;
create function public.move_scansafe_relief_stock(p_stock bigint,p_version integer,p_delta numeric,p_type text,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.move_relief_stock(p_stock,p_version,p_delta,p_type,p_reason)$$;
create function public.create_scansafe_shelter_incident(p_shelter bigint,p_category text,p_summary text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.create_shelter_incident(p_shelter,p_category,p_summary)$$;
create function public.advance_scansafe_shelter_incident(p_incident bigint,p_version integer,p_status text,p_note text,p_destination text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.advance_shelter_incident(p_incident,p_version,p_status,p_note,p_destination)$$;
do $$declare f regprocedure;begin
 foreach f in array array['scansafe_private.relief_operations_packet()','scansafe_private.create_relief_stock(bigint,text,text,text,numeric)','scansafe_private.move_relief_stock(bigint,integer,numeric,text,text)','scansafe_private.create_shelter_incident(bigint,text,text)','scansafe_private.advance_shelter_incident(bigint,integer,text,text,text)','public.get_scansafe_relief_operations()','public.create_scansafe_relief_stock(bigint,text,text,text,numeric)','public.move_scansafe_relief_stock(bigint,integer,numeric,text,text)','public.create_scansafe_shelter_incident(bigint,text,text)','public.advance_scansafe_shelter_incident(bigint,integer,text,text,text)']::regprocedure[] loop
 execute format('revoke all on function %s from public,anon,authenticated',f);
 execute format('grant execute on function %s to authenticated',f);
 end loop;
end$$;
notify pgrst,'reload schema';
