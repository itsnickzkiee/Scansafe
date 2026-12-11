-- TEST ONLY. The fixture.actor GUC and fixture_owner are NOT production identity or ownership.
begin;
create role fixture_ilp_service nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
grant usage on schema scansafe_private to fixture_ilp_service;
create function scansafe_private.fixture_service_snapshot(p_actor uuid,p_barcode text,p_review text,p_people uuid[])
returns jsonb language plpgsql security definer set search_path='' as $f$
begin
 perform pg_catalog.set_config('fixture.actor',p_actor::text,true);
 return scansafe_private.ilp_arrival_snapshot(p_barcode,p_review,p_people);
end$f$;
create function scansafe_private.fixture_service_commit(p_actor uuid,p_barcode text,p_review text,p_people uuid[],p_revision text,p_space bigint,p_version text)
returns jsonb language plpgsql security definer set search_path='' as $f$
begin
 perform pg_catalog.set_config('fixture.actor',p_actor::text,true);
 return scansafe_private.ilp_commit_arrival(p_barcode,p_review,p_people,p_revision,p_space,p_version);
end$f$;
revoke all on function scansafe_private.fixture_service_snapshot(uuid,text,text,uuid[]) from public,anon,authenticated,service_role;
revoke all on function scansafe_private.fixture_service_commit(uuid,text,text,uuid[],text,bigint,text) from public,anon,authenticated,service_role;
grant execute on function scansafe_private.fixture_service_snapshot(uuid,text,text,uuid[]) to fixture_ilp_service;
grant execute on function scansafe_private.fixture_service_commit(uuid,text,text,uuid[],text,bigint,text) to fixture_ilp_service;
commit;