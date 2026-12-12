-- Read-only catalog inspection. No resident rows or data mutations.
-- Not a migration. Run only against the explicitly selected ScanSafe project.
select n.nspname as schema_name,p.proname as function_name,
 pg_get_function_identity_arguments(p.oid) as arguments,
 has_function_privilege('authenticated',p.oid,'EXECUTE') as authenticated_execute,
 has_function_privilege('anon',p.oid,'EXECUTE') as anon_execute,
 p.prosecdef as security_definer,
 p.prosrc ~* 'insert[[:space:]]+into[[:space:]]+(public\.)?accommodation_assignments' as assignment_insert,
 p.prosrc ~* 'gbeaa' as gbeaa_reference,
 p.prosrc ~* 'record_household_attendance|scansafe_scan_and_assign_canonical|reviewed_manual_assignment|assign_group_to_space|assign_group_gbeaa' as indirect_reference
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname in ('public','scansafe_private') and p.prokind='f'
 and (p.proname ilike '%gbeaa%' or p.prosrc ~* 'gbeaa|insert[[:space:]]+into[[:space:]]+(public\.)?accommodation_assignments|record_household_attendance|scansafe_scan_and_assign_canonical|reviewed_manual_assignment|assign_group_to_space|assign_group_gbeaa')
order by 1,2,3;

select n.nspname as schema_name,c.relname as relation_name,c.relrowsecurity as rls_enabled,
 has_table_privilege('authenticated',c.oid,'INSERT') as authenticated_insert,
 has_table_privilege('authenticated',c.oid,'UPDATE') as authenticated_update,
 has_table_privilege('authenticated',c.oid,'DELETE') as authenticated_delete
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname in ('public','scansafe_private') and c.relkind in ('r','p')
 and (c.relname in ('accommodation_assignments','accommodation_spaces') or c.relname ~ 'split.*(reservation|assignment|proposal)|reservation.*(ledger|allocation)')
order by 1,2;