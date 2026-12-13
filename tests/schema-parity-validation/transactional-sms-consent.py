"""Isolated transactional consent checks; no real records or SMS provider requests."""
import pathlib,json
root=pathlib.Path(__file__).resolve().parents[2]
source=(root/'tests/schema-parity-validation/sms-recipient-selection-approval.py').read_text(encoding='utf-8-sig')
exec(source.split("try:\n run('initdb'")[0])
def actor(uid,role,stmt):return sql("SET fixture.actor='"+uid+"'; SET fixture.role='"+role+"'; SET ROLE authenticated; "+stmt)
def deny(name,fn):
 try:fn()
 except RuntimeError:ok(name,True)
 else:raise AssertionError(name)
def packet(stmt):return json.loads(stmt)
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
 CREATE TABLE public.profiles(id uuid PRIMARY KEY);
 CREATE TABLE public.evacuees(evacuee_id bigint PRIMARY KEY,auth_user_id uuid UNIQUE,contact_number text);
 CREATE TABLE public.notifications(notification_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,created_by uuid,recipient_id uuid,title text,message text,notification_level text,status text,audience text,category text);
 CREATE TABLE scansafe_private.sms_preferences(owner_id uuid PRIMARY KEY,enabled boolean);
 CREATE TABLE scansafe_private.fixture_sync(audience text,owner_id uuid,topic text);
 CREATE FUNCTION scansafe_private.sms_number(uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER AS $$ SELECT CASE WHEN contact_number ~ '^09[0-9]{9}$' THEN contact_number END FROM public.evacuees WHERE auth_user_id=$1 $$;
 CREATE FUNCTION scansafe_private.emit_sync_signal(text,uuid,text) RETURNS void LANGUAGE sql AS $$ INSERT INTO scansafe_private.fixture_sync VALUES($1,$2,$3) $$;
 """)
 sql("INSERT INTO public.profiles VALUES ('"+admin+"'),('"+a+"'),('"+b+"'),('"+c+"'); INSERT INTO public.evacuees VALUES(1,'"+a+"','09100000001'),(2,'"+b+"','09100000002'),(3,'"+c+"',NULL); INSERT INTO scansafe_private.sms_preferences VALUES('"+a+"',true),('"+b+"',false);")
 file(root/'docs/SCANSAFE_TRANSACTIONAL_SMS_CONSENT_CANDIDATE.sql')
 own=lambda s:actor(a,'evacuee',s)
 other=lambda s:actor(b,'evacuee',s)
 staff=lambda s:actor(admin,'admin',s)
 get=lambda i:packet(staff(f'SELECT public.get_scansafe_transactional_sms({i},NULL)'))
 req=lambda i:packet(staff(f'SELECT public.request_scansafe_transactional_sms({i})'))
 answer=lambda role,n,ac,co:packet(role(f'SELECT public.respond_scansafe_transactional_sms({n},{ac},{co})'))
 deny('anonymous access denied',lambda:sql('SET ROLE anon; SELECT public.get_scansafe_transactional_sms(NULL,NULL)'))
 ok('legacy broadcast enabled does not imply personal consent',get(1)['enabled'] is False)
 ok('private table inaccessible',sql("SELECT NOT has_table_privilege('authenticated','scansafe_private.transactional_sms_preferences','SELECT')")=='t')
 deny('resident cannot request for another household',lambda:own('SELECT public.request_scansafe_transactional_sms(2)'))
 deny('no eligible number cannot request',lambda:req(3))
 r=req(1);n=r['notification_id']
 ok('request pending with personal consent still disabled',r['request_status']=='pending' and not r['enabled'])
 ok('notification targets owner only',sql("SELECT count(*) FROM public.notifications WHERE notification_id="+str(n)+" AND recipient_id='"+a+"' AND audience='specific'")=='1')
 deny('duplicate pending request denied',lambda:req(1))
 deny('other owner cannot inspect request',lambda:other(f'SELECT public.get_scansafe_transactional_sms(NULL,{n})'))
 deny('other owner cannot accept',lambda:answer(other,n,'true','true'))
 deny('admin cannot accept on behalf of owner',lambda:answer(staff,n,'true','true'))
 deny('accept requires explicit checkbox confirmation',lambda:answer(own,n,'true','false'))
 deny('pending request must be answered directly',lambda:own('SELECT public.set_scansafe_transactional_sms(true,true)'))
 ok('owner accepts and enables transactional consent',answer(own,n,'true','true')['enabled'])
 ok('admin reads updated status',get(1)['enabled'])
 ok('requester receives response notification',sql("SELECT count(*) FROM public.notifications WHERE recipient_id='"+admin+"' AND title='Transactional SMS Consent Accepted'")=='1')
 deny('response cannot be replayed',lambda:answer(own,n,'true','true'))
 ok('audit records request and accept',sql("SELECT count(*) FROM scansafe_private.transactional_sms_consent_audit WHERE owner_id='"+a+"'")=='2')
 ok('admin preference signal emitted',sql("SELECT count(*) FROM scansafe_private.fixture_sync WHERE audience='admin' AND topic='preferences'")=='2')
 ok('revocation disables only personal SMS',not packet(own('SELECT public.set_scansafe_transactional_sms(false,false)'))['enabled'] and sql("SELECT enabled FROM scansafe_private.sms_preferences WHERE owner_id='"+a+"'")=='t')
 r2=req(2);n2=r2['notification_id']
 ok('decline records response without enabling',answer(other,n2,'false','false')['request_status']=='declined' and not get(2)['enabled'])
 deny('decline cooldown prevents repeated requests',lambda:req(2))
 ok('legacy broadcast opt-out remains unchanged',sql("SELECT enabled FROM scansafe_private.sms_preferences WHERE owner_id='"+b+"'")=='f')
 r3=req(1);n3=r3['notification_id']
 sql("UPDATE public.evacuees SET contact_number='09100000003' WHERE evacuee_id=1")
 ok('number change invalidates pending request',get(1)['request_status']=='expired')
 deny('stale request cannot consent to a changed number',lambda:answer(own,n3,'true','true'))
 r4=req(1);n4=r4['notification_id']
 sql("UPDATE scansafe_private.transactional_sms_consent_requests SET expires_at=now()-interval '1 minute' WHERE notification_id="+str(n4))
 deny('expired request cannot be accepted',lambda:answer(own,n4,'true','true'))
 ok('owner may independently opt in after expiry',packet(own('SELECT public.set_scansafe_transactional_sms(true,true)'))['enabled'])
 sql("UPDATE public.evacuees SET contact_number='09100000004' WHERE evacuee_id=1")
 ok('number change invalidates existing consent',not get(1)['enabled'])
 print('All consent checks passed; no SMS sending or broadcast mutations.',flush=True)
finally:
 if started:
  try:run('pg_ctl',['-D',str(tmp/'data'),'-m','fast','-w','stop'])
  except Exception:pass
 shutil.rmtree(tmp,ignore_errors=True)
