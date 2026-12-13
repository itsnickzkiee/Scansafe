"""Disposable PostgreSQL fixture for member-add permission intake; no production calls."""
import json, pathlib
# Reuse only the isolated cluster helpers and startup sequence, not SMS fixture data.
root=pathlib.Path(__file__).resolve().parents[2]
source=(root/'tests/schema-parity-validation/sms-recipient-selection-approval.py').read_text(encoding='utf-8-sig')
exec(source.split(' started=True')[0].split('try:\n run(\'initdb\'')[0])
def actor(uid,role,stmt):return sql("SET fixture.actor='"+uid+"'; SET fixture.role='"+role+"'; "+stmt)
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
 CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('fixture.actor',true),'')::uuid $$;
 CREATE FUNCTION public.current_user_role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT current_setting('fixture.role',true) $$;
 CREATE TABLE public.profiles(id uuid PRIMARY KEY);
 CREATE TABLE public.evacuee_groups(group_id bigint PRIMARY KEY,group_size integer);
 CREATE TABLE public.evacuees(evacuee_id bigint PRIMARY KEY,auth_user_id uuid,group_id bigint,approval_status text,group_size integer,registration_code text);
 CREATE TABLE public.notifications(notification_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,created_by uuid,recipient_id uuid,title text,message text,notification_level text,status text,audience text,category text);
 CREATE TABLE scansafe_private.household_roster_submissions(submission_id bigint PRIMARY KEY,evacuee_id bigint,revision integer);
 CREATE TABLE scansafe_private.household_roster_members(submission_id bigint,full_name text,birth_date date);
 CREATE FUNCTION scansafe_private.read_verified_members(bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('state','verified') $$;
 """)
 sql("INSERT INTO public.profiles VALUES ('"+admin+"'),('"+a+"'),('"+b+"'); INSERT INTO public.evacuee_groups VALUES (1,2),(2,1); INSERT INTO public.evacuees VALUES(1,'"+a+"',1,'approved',2,'FIX-1'),(2,'"+b+"',2,'approved',1,'FIX-2'); INSERT INTO scansafe_private.household_roster_submissions VALUES(1,1,1),(2,2,1); INSERT INTO scansafe_private.household_roster_members VALUES(1,'Existing Person','2000-01-01');")
 file(root/'docs/SCANSAFE_HOUSEHOLD_ADD_MEMBER_REQUEST_CANDIDATE.sql')
 deny('unauthenticated access denied',lambda:sql('SELECT public.get_scansafe_add_member_requests()'))
 ok('private table not granted to authenticated',sql("SELECT NOT has_table_privilege('authenticated','scansafe_private.household_add_requests','SELECT')")=='t')
 own=lambda s:actor(a,'evacuee',s)
 other=lambda s:actor(b,'evacuee',s)
 staff=lambda s:actor(admin,'admin',s)
 req=json.loads(own("SELECT public.request_scansafe_add_member('Synthetic reason')"))['items'][0]
 rid=req['request_id']
 trans=lambda act,ver,note='Review',draft='NULL':f"SELECT public.transition_scansafe_add_member({rid},{ver},'{act}','{note}',{draft})"
 draft="'{\"full_name\":\"New Person\",\"birth_date\":\"2001-01-01\",\"gender\":\"Female\",\"relationship\":\"Sibling\"}'::jsonb"
 ok('request pending and staff notified',req['status']=='pending' and sql("SELECT count(*) FROM public.notifications WHERE audience='staff'")=='1')
 ok('another household sees no request',json.loads(other('SELECT public.get_scansafe_add_member_requests()'))['items']==[])
 deny('duplicate open request denied',lambda:own("SELECT public.request_scansafe_add_member('Again')"))
 deny('owner cannot authorize self',lambda:own(trans('authorize',1)))
 deny('cannot submit before authorization',lambda:own(trans('submit',1,draft=draft)))
 deny('other household cannot cancel',lambda:other(trans('cancel',1)))
 ok('admin authorization unlocks form',json.loads(staff(trans('authorize',1)))['items'][0]['status']=='authorized')
 deny('stale version denied',lambda:own(trans('submit',1,draft=draft)))
 deny('duplicate person denied',lambda:own(trans('submit',2,draft=draft.replace('New Person','Existing Person').replace('2001-01-01','2000-01-01'))))
 ok('draft submitted without applying membership',json.loads(own(trans('submit',2,draft=draft)))['items'][0]['status']=='submitted')
 ok('group size and official roster unchanged',sql('SELECT group_size FROM public.evacuee_groups WHERE group_id=1')=='2' and sql('SELECT count(*) FROM scansafe_private.household_roster_members')=='1')
 deny('final apply not exposed',lambda:staff(trans('apply',3)))
 ok('admin can reject submitted draft',json.loads(staff(trans('reject',3)))['items'][0]['status']=='rejected')
 ok('rejected draft removed',sql('SELECT draft IS NULL FROM scansafe_private.household_add_requests WHERE request_id='+str(rid))=='t')
finally:
 if started:
  run('pg_ctl',['-D',str(tmp/'data'),'-m','fast','-w','stop'])
 shutil.rmtree(tmp,ignore_errors=True)
