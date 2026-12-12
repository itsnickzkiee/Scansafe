-- Candidate only; do not grant service access until coordinated release.
begin;
create function scansafe_private.ilp_service_reservation_snapshot(p_actor uuid,p_session uuid,p_group bigint,p_op bigint,p_reviewed bigint)
returns jsonb language plpgsql security definer set search_path='' as $f$
begin
 perform scansafe_private.ilp_service_authorize(p_actor,p_session);
 return scansafe_private.ilp_reservation_snapshot(p_group,p_op,p_reviewed);
end$f$;
create function scansafe_private.ilp_service_reservation_commit(p_actor uuid,p_session uuid,p_group bigint,p_op bigint,p_reviewed bigint,p_revision text,p_space bigint,p_version text)
returns jsonb language plpgsql security definer set search_path='' as $f$
begin
 perform scansafe_private.ilp_service_authorize(p_actor,p_session);
 return scansafe_private.ilp_commit_reservation(p_group,p_op,p_reviewed,p_revision,p_space,p_version);
end$f$;
revoke all on function scansafe_private.ilp_service_reservation_snapshot(uuid,uuid,bigint,bigint,bigint) from public,anon,authenticated,service_role,scansafe_ilp_service;
revoke all on function scansafe_private.ilp_service_reservation_commit(uuid,uuid,bigint,bigint,bigint,text,bigint,text) from public,anon,authenticated,service_role,scansafe_ilp_service;
-- Grant the exact two new bridge functions only during verified coordinated activation.
commit;