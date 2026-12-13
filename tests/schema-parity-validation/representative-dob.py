"""Isolated database age gate, actual candidate and synthetic registration/roster dependencies."""
import pathlib,json
root=pathlib.Path(__file__).resolve().parents[2]
source=(root/'tests/schema-parity-validation/sms-recipient-selection-approval.py').read_text(encoding='utf-8-sig')
exec(source.split("try:\n run('initdb'")[0])
def actor(uid,role,stmt):return sql("SET fixture.actor='"+uid+"'; SET fixture.role='"+role+"'; SET ROLE authenticated; "+stmt)
def deny(name,fn):
 try:fn()
 except RuntimeError:ok(name,True)
 else:raise AssertionError(name)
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
 CREATE TABLE public.evacuee_groups(group_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,group_size integer);
 CREATE TABLE public.evacuees(evacuee_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,auth_user_id uuid UNIQUE,full_name text,age integer,birth_date date,group_id bigint,group_size integer,approval_status text,review_issues text[],rejected_at timestamptz);
 CREATE TABLE scansafe_private.household_roster_submissions(submission_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,evacuee_id bigint,group_id bigint,revision int,declared_size int,primary_contact text,alternate_contact text,emergency_name text,emergency_contact text,emergency_relationship text,submitted_by uuid);
 CREATE TABLE scansafe_private.household_roster_members(submission_id bigint,ordinal int,full_name text,birth_date date,gender text,relationship text,assistance_categories text[],assistance_notes text);
 CREATE TABLE scansafe_private.fixture_preferences(owner_id uuid,kind text);
 CREATE FUNCTION public.scansafe_complete_my_registration(text,text,integer,text,integer,text,text,text,text,text,text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER AS $$
 DECLARE gid bigint; eid bigint; BEGIN INSERT INTO public.evacuee_groups(group_size) VALUES($5) RETURNING group_id INTO gid; INSERT INTO public.evacuees(auth_user_id,full_name,age,group_id,group_size,approval_status) VALUES(auth.uid(),$1,$3,gid,$5,'pending') RETURNING evacuee_id INTO eid; RETURN jsonb_build_object('status','created','evacuee_id',eid,'registration_code','TEST-'||eid); END $$;
 CREATE FUNCTION public.complete_scansafe_registration_v2(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
 CREATE FUNCTION public.complete_scansafe_registration_v3(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
 CREATE FUNCTION public.complete_scansafe_registration_v4(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean,boolean) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
 CREATE FUNCTION scansafe_private.read_household(bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('evacuee_id',e.evacuee_id,'status','reported','revision',s.revision,'representative',jsonb_build_object('birth_date',e.birth_date),'members',(SELECT jsonb_agg(jsonb_build_object('birth_date',m.birth_date) ORDER BY ordinal) FROM scansafe_private.household_roster_members m WHERE m.submission_id=s.submission_id)) FROM public.evacuees e JOIN scansafe_private.household_roster_submissions s USING(evacuee_id) WHERE e.auth_user_id=auth.uid() ORDER BY revision DESC LIMIT 1 $$;
 CREATE FUNCTION scansafe_private.submit_household(p_expected_revision integer,p_members jsonb,p_contact jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
 CREATE FUNCTION public.submit_scansafe_household(p_expected_revision integer,p_members jsonb,p_contact jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT scansafe_private.submit_household(p_expected_revision,p_members,p_contact) $$;
 CREATE FUNCTION public.set_scansafe_sms_preference(boolean,boolean) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN INSERT INTO scansafe_private.fixture_preferences VALUES(auth.uid(),'broadcast'); RETURN jsonb_build_object('viewer_id',auth.uid(),'enabled',true,'masked_number','*******0001'); END $$;
 CREATE FUNCTION public.set_scansafe_transactional_sms(boolean,boolean) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN INSERT INTO scansafe_private.fixture_preferences VALUES(auth.uid(),'personal'); RETURN jsonb_build_object('viewer_id',auth.uid(),'enabled',true,'masked_number','*******0001','evacuee_id',(SELECT evacuee_id FROM public.evacuees WHERE auth_user_id=auth.uid())); END $$;
 """)
 file(root/'docs/SCANSAFE_REPRESENTATIVE_DOB_CANDIDATE.sql')
 ok('exact 18th birthday accepted',sql("SELECT scansafe_private.representative_age('2008-12-14','2026-12-14')")=='18')
 deny('day before birthday rejected',lambda:sql("SELECT scansafe_private.representative_age('2008-12-15','2026-12-14')"))
 deny('future rejected',lambda:sql("SELECT scansafe_private.representative_age('2027-01-01','2026-12-14')"))
 deny('null rejected',lambda:sql("SELECT scansafe_private.representative_age(NULL,'2026-12-14')"))
 deny('infinite rejected',lambda:sql("SELECT scansafe_private.representative_age('infinity','2026-12-14')"))
 deny('leap day before March rejected',lambda:sql("SELECT scansafe_private.representative_age('2008-02-29','2026-02-28')"))
 ok('leap birthday March 1 accepted',sql("SELECT scansafe_private.representative_age('2008-02-29','2026-03-01')")=='18')
 ok('legacy age-only endpoints revoked',sql("SELECT bool_and(NOT has_function_privilege('authenticated',p.oid,'EXECUTE')) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('scansafe_complete_my_registration','complete_scansafe_registration_v2','complete_scansafe_registration_v3','complete_scansafe_registration_v4')")=='t')
 def reg(uid,dob,memberdob=None,role='evacuee'):
  members=[dict(full_name='Fixture Representative',birth_date=memberdob or dob,gender='Female',relationship='Representative',assistance_categories=[],assistance_notes=''),dict(full_name='Fixture Child',birth_date='2020-01-01',gender='Female',relationship='Child',assistance_categories=[],assistance_notes='')]
  date="NULL" if dob is None else "'"+dob+"'"
  return json.loads(actor(uid,role,"SELECT public.complete_scansafe_registration_v5('Fixture Representative','fixture@example.test',"+date+",'Female',2,'None','Fixture','Abangan Norte','Marilao','Other Government ID','FIXTURE','"+json.dumps(members)+"','{\"primary_contact\":\"09100000001\"}',false,true)"))
 deny('underage representative denied by registration RPC',lambda:reg(a,'2020-01-01'))
 deny('mismatching roster DOB rejected',lambda:reg(a,'2000-01-01','2001-01-01'))
 deny('staff cannot use personal signup',lambda:reg(admin,'2000-01-01',role='admin'))
 ok('failed signup leaves no resident or group',sql('SELECT count(*) FROM public.evacuees')=='0' and sql('SELECT count(*) FROM public.evacuee_groups')=='0')
 d=reg(a,'2000-01-01')
 ok('adult date persisted with computed age',d['birth_date']=='2000-01-01' and d['age']>=18 and sql("SELECT birth_date FROM public.evacuees WHERE auth_user_id='"+a+"'")=='2000-01-01')
 ok('minor allowed as household member',sql("SELECT birth_date FROM scansafe_private.household_roster_members WHERE ordinal=2")=='2020-01-01')
 ok('matching representative roster date',sql("SELECT birth_date FROM scansafe_private.household_roster_members WHERE ordinal=1")=='2000-01-01')
 ok('independent consent retained',sql("SELECT kind FROM scansafe_private.fixture_preferences")=='personal')
 deny('duplicate owner registration denied',lambda:reg(a,'2000-01-01'))
 print('Representative DOB checks passed; synthetic records only.',flush=True)
finally:
 if started:
  try:run('pg_ctl',['-D',str(tmp/'data'),'-m','fast','-w','stop'])
  except Exception:pass
 shutil.rmtree(tmp,ignore_errors=True)
