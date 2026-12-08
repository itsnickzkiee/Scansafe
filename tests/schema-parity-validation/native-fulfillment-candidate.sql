-- Isolated candidate, not a live migration. Historical split requests must not follow a new stay.
create function split_stage.need_handover_space(p_request bigint) returns bigint
language plpgsql security invoker set search_path='' as $$
declare r public.need_requests%rowtype; h split_stage.reservations%rowtype; room bigint;
begin
 select * into strict r from public.need_requests where request_id=p_request;
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff required';end if;
 perform 1 from public.evacuee_groups where group_id=r.group_id for update;
 select * into h from split_stage.reservations where reservation_id=r.split_reservation_id and group_id=r.group_id and operation_id=r.operation_id for update;
 if not found or h.status<>'split' or not exists(select 1 from public.scansafe_operation_stays st where st.group_id=r.group_id and st.operation_id=r.operation_id and st.status='assigned' and st.released_at is null and r.created_at>=st.admitted_at) or not exists(select 1 from public.scansafe_operations where operation_id=r.operation_id and status='active') then raise exception using errcode='40001',message='Split request placement or stay changed; reconcile with staff before handover';end if;
 select p.space_id into room from split_stage.placements p join public.accommodation_spaces s using(space_id) join public.shelters sh using(shelter_id) where p.reservation_id=h.reservation_id and p.person_id=r.recipient_person_id and s.status<>'inactive' and sh.status='active';
 if room is null or room is distinct from r.space_id then raise exception using errcode='40001',message='Request location changed; reconcile before handover';end if;
 return room;
end$$;
revoke all on function split_stage.need_handover_space(bigint) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION scansafe_private.record_need_fulfillment(p_request_id bigint, p_expected_version integer, p_item_id bigint, p_quantity numeric, p_note text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.need_requests%rowtype; i public.need_request_items%rowtype; op bigint; delivered numeric; v_actor text; v_note text:=btrim(coalesce(p_note,'')); v_method text;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_confirmed is distinct from true or p_quantity is null or p_quantity<=0 or p_quantity>10000 or p_quantity<>round(p_quantity,2) or length(v_note) not between 1 and 500 then raise exception using errcode='22023',message='Confirm actual handover and enter a valid quantity and note';end if;
 op:=public.scansafe_operations_current();
 select * into r from public.need_requests where request_id=p_request_id for update;
 if not found then raise exception 'Request not found';end if;
 if r.version is distinct from p_expected_version then raise exception using errcode='40001',message='Request changed; refresh before recording fulfillment';end if;
 if not r.fulfillment_tracking or r.operation_id is distinct from op or r.status not in ('ready_for_pickup','for_delivery') then raise exception 'Request must be tracked and ready for pickup or delivery';end if;
 if r.assigned_staff_id is null or (auth.uid()<>r.assigned_staff_id and public.current_user_role()<>'admin') or not exists(select 1 from public.profiles where id=r.assigned_staff_id and role in ('admin','staff')) then raise exception using errcode='42501',message='Assigned personnel or administrator required';end if;
 if r.split_reservation_id is not null then perform split_stage.need_handover_space(r.request_id); elsif not exists(select 1 from public.accommodation_assignments a where a.group_id=r.group_id and a.operation_id=op and a.assignment_status='active') then raise exception 'No active household assignment; verify with shelter staff';end if;
 select * into i from public.need_request_items where item_id=p_item_id and request_id=r.request_id;
 if not found then raise exception 'Requested item not found';end if;
 select coalesce(sum(quantity),0) into delivered from scansafe_private.need_item_fulfillments where request_id=r.request_id and item_id=i.item_id;
 if delivered+p_quantity>i.quantity then raise exception using errcode='22023',message='Quantity exceeds remaining requested amount';end if;
 select coalesce(nullif(full_name,''),'Shelter staff') into v_actor from public.profiles where id=auth.uid();
 v_method:=case when r.status='ready_for_pickup' then 'pickup' else 'delivery' end;
 insert into scansafe_private.need_item_fulfillments(request_id,item_id,quantity,method,confirmed_by,actor_name,note,request_version)
 values(r.request_id,i.item_id,p_quantity,v_method,auth.uid(),coalesce(v_actor,'Shelter staff'),v_note,r.version+1);
 perform public.log_scansafe_audit('need_item_fulfilled','need_request',r.request_id::text,jsonb_build_object('item_id',i.item_id,'quantity',p_quantity,'method',v_method,'version',r.version+1));
 if not exists(select 1 from public.need_request_items x where x.request_id=r.request_id and x.quantity<>coalesce((select sum(f.quantity) from scansafe_private.need_item_fulfillments f where f.request_id=r.request_id and f.item_id=x.item_id),0)) then
  return public.scansafe_ops_update_need_base(r.request_id,'provided',r.response,r.version);
 end if;
 update public.need_requests set version=version+1,updated_at=now() where request_id=r.request_id;
 insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
 values(auth.uid(),r.owner_id,'Needs request #'||r.request_id||' partially fulfilled','Staff recorded a partial handover. Check your request for quantities remaining.','info','active','specific','system');
 return public.scansafe_need_request_json(r.request_id);
end$function$;
CREATE OR REPLACE FUNCTION scansafe_private.deduct_relief_on_handover()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare i public.need_request_items%rowtype; s scansafe_private.relief_stock%rowtype; sid bigint;
begin
 select * into i from public.need_request_items where item_id=new.item_id and request_id=new.request_id;
 if not found then raise exception 'Request item not found';end if;
 if i.category not in ('food','water','hygiene','bedding','baby') then return new;end if;
 if exists(select 1 from public.need_requests where request_id=new.request_id and split_reservation_id is not null) then select shelter_id into sid from public.accommodation_spaces where space_id=split_stage.need_handover_space(new.request_id); else select a_space.shelter_id into sid from public.need_requests r join public.accommodation_assignments a on a.group_id=r.group_id and a.operation_id=r.operation_id and a.assignment_status='active' join public.accommodation_spaces a_space on a_space.space_id=a.space_id where r.request_id=new.request_id for share of a; end if;
 if sid is null then raise exception 'Current shelter assignment required';end if;
 select * into s from scansafe_private.relief_stock where shelter_id=sid and category=i.category and item_key=lower(regexp_replace(btrim(i.item_name),'[[:space:]]+',' ','g')) and unit_key=lower(regexp_replace(btrim(i.unit),'[[:space:]]+',' ','g')) for update;
 if not found then raise exception using errcode='22023',message='No exact relief catalog match. Ask administrator to register and receive the actual stock before recording handover';end if;
 if s.quantity<new.quantity then raise exception using errcode='22023',message='Insufficient relief stock; record actual incoming stock before handover confirmation';end if;
 update scansafe_private.relief_stock set quantity=quantity-new.quantity,version=version+1 where stock_id=s.stock_id;
 insert into scansafe_private.relief_stock_movements(stock_id,movement_type,quantity_delta,balance_after,reason,fulfillment_id,actor_id,actor_name)
 values(s.stock_id,'fulfillment',-new.quantity,s.quantity-new.quantity,'Confirmed request item handover',new.fulfillment_id,new.confirmed_by,new.actor_name);
 return new;
end$function$;