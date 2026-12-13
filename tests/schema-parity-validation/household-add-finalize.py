"""Local disposable PostgreSQL 17 fixture; synthetic data only, no production writes."""
import json, pathlib
root=pathlib.Path(__file__).resolve().parents[2]
source=(root/'tests/schema-parity-validation/sms-recipient-selection-approval.py').read_text(encoding='utf-8-sig')
exec(source.split("try:\n run('initdb'")[0])
def actor(uid,role,stmt):return sql("SET fixture.actor='"+uid+"'; SET fixture.role='"+role+"'; SET ROLE authenticated; "+stmt)
def deny(name,fn):
 try:fn()
 except RuntimeError:ok(name,True)
 else:raise AssertionError(name)
def packet(stmt):return json.loads(stmt)['items'][0]
try:
 run('initdb',['-D',str(tmp/'data'),'-U','fixture_owner','--pwfile='+str(pw),'--auth=scram-sha-256','--encoding=UTF8'])
 with (tmp/'startup.log').open('w') as log:
  p=subprocess.run([str(bin/'pg_ctl.exe'),'-D',str(tmp/'data'),'-l',str(tmp/'postgres.log'),'-o',f'-h 127.0.0.1 -p {port}','-w','start'],env=env,stdout=log,stderr=log,timeout=90)
  if p.returncode:raise RuntimeError('Fixture startup failed')
 started=True
 sql("""
 CREATE ROLE anon; CREATE ROLE authenticated;
 CREATE SCHEMA auth; CREATE SCHEMA scansafe_private;
 GRANT USAGE ON SCHEMA auth,scansafe_private TO authenticated;
 CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('fixture.actor',true),'')::uuid $$;
 CREATE FUNCTION public.current_user_role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT current_setting('fixture.role',true) $$;
 CREATE FUNCTION public.is_staff() RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT public.current_user_role() IN ('admin','staff') $$;
 CREATE TABLE public.profiles(id uuid PRIMARY KEY);
 CREATE TABLE public.evacuee_groups(group_id bigint PRIMARY KEY,group_size integer);
 CREATE TABLE public.evacuees(evacuee_id bigint PRIMARY KEY,auth_user_id uuid UNIQUE,group_id bigint,approval_status text,group_size integer,registration_code text,registration_revision integer DEFAULT 1,registration_require_roster boolean DEFAULT true,accessibility_required boolean DEFAULT false,needs_summary text DEFAULT '');
 CREATE TABLE public.barcodes(barcode_id bigint PRIMARY KEY,evacuee_id bigint,status text,barcode_value text);
 CREATE TABLE public.notifications(notification_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,created_by uuid,recipient_id uuid,title text,message text,notification_level text,status text,audience text,category text);
 CREATE TABLE public.accommodation_assignments(group_id bigint);
 CREATE TABLE public.scansafe_operation_stays(group_id bigint);
 CREATE TABLE public.scansafe_stay_history(group_id bigint);
 CREATE TABLE public.need_requests(group_id bigint);
 CREATE TABLE public.scan_logs(barcode_id bigint);
 CREATE TABLE public.evacuee_needs(evacuee_id bigint,need_type text,description text);
 CREATE TABLE scansafe_private.household_split_proposals(group_id bigint);
 CREATE TABLE scansafe_private.manual_allocation_reviews(group_id bigint);
 CREATE TABLE scansafe_private.member_visits(person_id uuid);
 CREATE TABLE scansafe_private.member_arrivals(person_id uuid);
 CREATE TABLE scansafe_private.member_departures(person_id uuid);
 CREATE TABLE scansafe_private.household_correction_requests(evacuee_id bigint,status text);
 CREATE TABLE scansafe_private.household_roster_submissions(submission_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,evacuee_id bigint,group_id bigint,revision integer,declared_size integer,primary_contact text,alternate_contact text,emergency_name text,emergency_contact text,emergency_relationship text,submitted_by uuid,UNIQUE(evacuee_id,revision));
 CREATE TABLE scansafe_private.household_roster_members(member_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,submission_id bigint,ordinal integer,full_name text,birth_date date,gender text,relationship text,assistance_categories text[] DEFAULT '{}',assistance_notes text DEFAULT '',UNIQUE(submission_id,ordinal));
 CREATE TABLE scansafe_private.registration_verifications(verification_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,evacuee_id bigint,reviewer_id uuid,review_token text,roster_revision integer,registration_revision integer,transaction_id bigint,checks jsonb);
 CREATE TABLE scansafe_private.verified_household_members(person_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),evacuee_id bigint,group_id bigint,source_member_id bigint UNIQUE,source_submission_id bigint,verification_id bigint,verified_at timestamptz DEFAULT now());
 CREATE TABLE scansafe_private.roster_reconciliation_events(evacuee_id bigint,group_id bigint,new_revision integer,action text,actor_id uuid,transaction_id bigint);
 CREATE TABLE scansafe_private.household_contact_updates(evacuee_id bigint,group_id bigint,owner_id uuid,revision integer,roster_revision integer,primary_contact text);
 CREATE TABLE scansafe_private.member_sms_contacts(person_id uuid PRIMARY KEY,owner_id uuid,source_member_id bigint,verification_id bigint,number text,consent_at timestamptz);
 CREATE FUNCTION scansafe_private.sms_number(uuid) RETURNS text LANGUAGE sql STABLE AS $$ SELECT '09100000001'::text $$;
 CREATE FUNCTION scansafe_private.registration_review_packet(bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{"roster_ready":true,"id_ready":true,"duplicate_count":0,"review_token":"synthetic"}'::jsonb $$;
 """)
 file(root/'tests/schema-parity-validation/household-add-existing-functions.sql')
 sql("""
 CREATE TRIGGER roster_guard BEFORE INSERT ON scansafe_private.household_roster_submissions FOR EACH ROW EXECUTE FUNCTION scansafe_private.block_verified_roster_revision();
 CREATE TRIGGER contact_guard BEFORE INSERT OR UPDATE ON scansafe_private.household_roster_submissions FOR EACH ROW EXECUTE FUNCTION scansafe_private.roster_contact_guard();
 CREATE TRIGGER contact_carry AFTER INSERT ON scansafe_private.household_roster_submissions FOR EACH ROW EXECUTE FUNCTION scansafe_private.carry_reconciled_contact();
 """)
 sql("INSERT INTO public.profiles VALUES ('"+admin+"'),('"+a+"'),('"+b+"'); INSERT INTO public.evacuee_groups VALUES(1,2),(2,1); INSERT INTO public.evacuees(evacuee_id,auth_user_id,group_id,approval_status,group_size,registration_code) VALUES(1,'"+a+"',1,'approved',2,'FIX-1'),(2,'"+b+"',2,'approved',1,'FIX-2'); INSERT INTO public.barcodes VALUES(1,1,'active','SYN-1'),(2,2,'active','SYN-2');")
 sql("""INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact) VALUES(1,1,1,2,'09100000001'),(2,2,1,1,'09100000002');
 INSERT INTO scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship) VALUES(1,1,'Synthetic Representative','1990-01-01','Female','Representative'),(1,2,'Existing Person','2000-01-01','Female','Sibling'),(2,1,'Other Representative','1991-01-01','Female','Representative');
 INSERT INTO scansafe_private.registration_verifications(evacuee_id,roster_revision,registration_revision) VALUES(1,1,1),(2,1,1);
 INSERT INTO scansafe_private.verified_household_members(evacuee_id,group_id,source_member_id,source_submission_id,verification_id) SELECT CASE WHEN submission_id=1 THEN 1 ELSE 2 END,submission_id,member_id,submission_id,submission_id FROM scansafe_private.household_roster_members;
 INSERT INTO scansafe_private.member_sms_contacts SELECT person_id,(SELECT auth_user_id FROM public.evacuees WHERE evacuee_id=1),source_member_id,verification_id,'09100000003',now() FROM scansafe_private.verified_household_members WHERE source_member_id=2;
 INSERT INTO scansafe_private.household_contact_updates SELECT 1,1,auth_user_id,1,1,'09100000001' FROM public.evacuees WHERE evacuee_id=1;
 """)
 file(root/'docs/SCANSAFE_HOUSEHOLD_ADD_MEMBER_REQUEST_CANDIDATE.sql')
 file(root/'docs/SCANSAFE_HOUSEHOLD_ADD_MEMBER_FINALIZE_CANDIDATE.sql')
 own=lambda s:actor(a,'evacuee',s)
 other=lambda s:actor(b,'evacuee',s)
 staff=lambda s:actor(admin,'admin',s)
 deny('anonymous finalization denied',lambda:sql("SET ROLE anon; SELECT public.apply_scansafe_add_member(1,1,'x','{}')"))
 ok('authenticated direct table access denied',sql("SELECT NOT has_table_privilege('authenticated','scansafe_private.household_add_events','SELECT')")=='t')
 ok('real owner roster reader works',json.loads(own('SELECT public.get_scansafe_add_member_requests()'))['eligible'] is True)
 req=packet(own("SELECT public.request_scansafe_add_member('Synthetic reason')"));rid=req['request_id']
 trans=lambda act,ver,note='Review',draft='NULL':f"SELECT public.transition_scansafe_add_member({rid},{ver},'{act}','{note}',{draft})"
 draft="""'{"full_name":"New Person","birth_date":"2001-01-01","gender":"Female","relationship":"Sibling","assistance_categories":["mobility"]}'::jsonb"""
 checks="""'{"identity":true,"address":true,"household":true,"assistance":true}'::jsonb"""
 apply=lambda ver,review=checks:f"SELECT public.apply_scansafe_add_member({rid},{ver},'Verified synthetic evidence',{review})"
 deny('owner cannot authorize self',lambda:own(trans('authorize',1)))
 ok('admin grants permission',packet(staff(trans('authorize',1)))['status']=='authorized')
 ok('owner submits after authorization',packet(own(trans('submit',2,draft=draft)))['status']=='submitted')
 deny('owner cannot finalize',lambda:own(apply(3)))
 deny('other household cannot finalize',lambda:other(apply(3)))
 deny('incomplete checks denied',lambda:staff(apply(3,"'{}'::jsonb")))
 deny('stale request version denied',lambda:staff(apply(2)))
 sql('INSERT INTO public.accommodation_assignments VALUES(1)')
 ok('assigned household capacity blocker reported','capacity' in staff('SELECT public.get_scansafe_add_member_blocker('+str(rid)+')'))
 deny('existing assignment prevents resize',lambda:staff(apply(3)))
 ok('blocked attempt leaves count and roster unchanged',sql('SELECT group_size FROM public.evacuee_groups WHERE group_id=1')=='2' and sql('SELECT count(*) FROM scansafe_private.household_roster_submissions WHERE evacuee_id=1')=='1')
 sql('DELETE FROM public.accommodation_assignments WHERE group_id=1')
 sql('INSERT INTO public.scan_logs VALUES(1)')
 deny('prior barcode scan prevents resize',lambda:staff(apply(3)))
 sql('DELETE FROM public.scan_logs WHERE barcode_id=1')
 oldids=sql('SELECT string_agg(person_id::text,chr(44) ORDER BY person_id) FROM scansafe_private.verified_household_members WHERE group_id=1')
 deny('direct roster revision blocked',lambda:actor(admin,'admin',"INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact) VALUES(1,1,2,3,'09100000001')"))
 result=packet(staff(apply(3)))
 ok('admin finalizes one new verified member',result['status']=='completed')
 ok('group and evacuee sizes match',sql('SELECT g.group_size=e.group_size AND e.group_size=3 FROM public.evacuees e JOIN public.evacuee_groups g ON g.group_id=e.group_id WHERE e.evacuee_id=1')=='t')
 ok('existing person IDs preserved',all(x in sql('SELECT string_agg(person_id::text,chr(44)) FROM scansafe_private.verified_household_members WHERE group_id=1') for x in oldids.split(',')))
 ok('original roster revision preserved',sql('SELECT count(*) FROM scansafe_private.household_roster_members WHERE submission_id=1')=='2')
 ok('new roster verified and accessibility requirement revalidated',staff("SELECT (scansafe_private.read_verified_members(1)->>'state'='verified') AND (scansafe_private.group_suitability(1)->>'requires_accessibility')::boolean")=='t')
 ok('representative barcode unchanged',sql("SELECT count(*) FROM public.barcodes WHERE evacuee_id=1 AND barcode_id=1 AND status='active' AND barcode_value='SYN-1'")=='1')
 ok('prior consent mapping carried only for existing member',sql("SELECT count(*) FROM scansafe_private.member_sms_contacts c JOIN scansafe_private.verified_household_members v ON v.person_id=c.person_id AND v.source_member_id=c.source_member_id AND v.verification_id=c.verification_id")=='1')
 ok('current contact revision preserved',sql('SELECT max(roster_revision) FROM scansafe_private.household_contact_updates WHERE evacuee_id=1')=='2')
 ok('audit event and no new attendance or assignment',sql('SELECT count(*) FROM scansafe_private.household_add_events')=='1' and sql('SELECT count(*) FROM public.accommodation_assignments')=='0' and sql('SELECT count(*) FROM scansafe_private.member_arrivals')=='0')
 deny('repeat finalization denied',lambda:staff(apply(3)))
 ok('final notification to correct household',sql("SELECT count(*) FROM public.notifications WHERE title='Household membership completed' AND recipient_id='"+a+"'")=='1')
finally:
 if started:run('pg_ctl',['-D',str(tmp/'data'),'-m','fast','-w','stop'])
 shutil.rmtree(tmp,ignore_errors=True)
