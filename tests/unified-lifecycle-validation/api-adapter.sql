
-- Staging-only public API facade; explicit staff and owner checks inside private functions.
create function split_stage.api_lookup(p_barcode text) returns jsonb language sql stable security definer set search_path='' as $$select split_stage.lookup_barcode(p_barcode)$$;
create function split_stage.api_attendance(p_barcode text,p_reservation bigint,p_revision integer,p_people uuid[],p_action text,p_reason text) returns jsonb language sql security definer set search_path='' as $$select split_stage.record_barcode(p_barcode,p_reservation,p_revision,p_people,p_action,p_reason)$$;
create function split_stage.api_report() returns jsonb language sql stable security definer set search_path='' as $$select jsonb_build_object('viewer_id',auth.uid(),'spaces',split_stage.report())$$;
create function split_stage.api_owner() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rid bigint; matches integer;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='Sign in required';end if;
 select count(distinct r.reservation_id),min(r.reservation_id) into matches,rid from split_stage.reservations r join public.evacuees e on e.group_id=r.group_id join public.scansafe_operations o using(operation_id) where e.auth_user_id=auth.uid() and e.approval_status='approved' and r.status<>'released' and o.status='active';
 if matches>1 then raise exception using errcode='22023',message='Account linkage requires reconciliation';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'reservation',case when matches=1 then split_stage.packet(rid,true) else null end);
end$$;
create function public.stage_lookup_managed_barcode(p_barcode text) returns jsonb language sql stable security invoker set search_path='' as $$select split_stage.api_lookup(p_barcode)$$;
create function public.stage_record_managed_attendance(p_barcode text,p_reservation bigint,p_revision integer,p_people uuid[],p_action text,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select split_stage.api_attendance(p_barcode,p_reservation,p_revision,p_people,p_action,p_reason)$$;
create function public.stage_get_managed_report() returns jsonb language sql stable security invoker set search_path='' as $$select split_stage.api_report()$$;
create function public.stage_get_my_managed_reservation() returns jsonb language sql stable security invoker set search_path='' as $$select split_stage.api_owner()$$;
revoke all on function split_stage.api_lookup(text),split_stage.api_attendance(text,bigint,integer,uuid[],text,text),split_stage.api_report(),split_stage.api_owner(),public.stage_lookup_managed_barcode(text),public.stage_record_managed_attendance(text,bigint,integer,uuid[],text,text),public.stage_get_managed_report(),public.stage_get_my_managed_reservation() from public,anon,authenticated;
grant usage on schema split_stage to authenticated;
grant execute on function split_stage.api_lookup(text),split_stage.api_attendance(text,bigint,integer,uuid[],text,text),split_stage.api_report(),split_stage.api_owner(),public.stage_lookup_managed_barcode(text),public.stage_record_managed_attendance(text,bigint,integer,uuid[],text,text),public.stage_get_managed_report(),public.stage_get_my_managed_reservation() to authenticated;
