"""Isolated PostgreSQL test; all records synthetic and no network/provider calls."""
import json, os, pathlib, secrets, shutil, socket, subprocess, tempfile
root=pathlib.Path(__file__).resolve().parents[2]
bin=pathlib.Path(r'C:\Program Files\PostgreSQL\17\bin')
tmp=pathlib.Path(tempfile.mkdtemp(prefix='scansafe-sms-selection-'))
env={k:v for k,v in os.environ.items() if not k.upper().startswith('PG')}
env['PGPASSWORD']=secrets.token_hex(24);env['PGCLIENTENCODING']='UTF8'
pw=tmp/'pw';pw.write_text(env['PGPASSWORD']+'\n',encoding='ascii')
with socket.socket() as s:s.bind(('127.0.0.1',0));port=s.getsockname()[1]
def run(name,args):
 p=subprocess.run([str(bin/(name+'.exe')),*args],env=env,capture_output=True,text=True,encoding='utf-8',errors='replace',timeout=60)
 if p.returncode:raise RuntimeError(p.stderr[-4000:]+p.stdout[-2000:])
 return p.stdout.strip()
base=['-X','-h','127.0.0.1','-p',str(port),'-U','fixture_owner','-d','postgres','-Atq','-v','ON_ERROR_STOP=1']
def sql(s):return run('psql',base+['-c',s])
def file(p):return run('psql',base+['-f',str(p)])
def ok(name,value):
 assert value,name
 print('PASS '+name,flush=True)
admin='00000000-0000-4000-8000-000000000001'
a='00000000-0000-4000-8000-000000000011'
b='00000000-0000-4000-8000-000000000012'
c='00000000-0000-4000-8000-000000000013'
def adm(s):return sql("SET fixture.actor='"+admin+"'; SET fixture.role='admin'; "+s)
def worker(s):return sql("SET fixture.role='service_role'; "+s)
started=False
try:
 run('initdb',['-D',str(tmp/'data'),'-U','fixture_owner','--pwfile='+str(pw),'--auth=scram-sha-256','--encoding=UTF8'])
 with (tmp/'startup.log').open('w') as log:
  p=subprocess.run([str(bin/'pg_ctl.exe'),'-D',str(tmp/'data'),'-l',str(tmp/'postgres.log'),'-o',f'-h 127.0.0.1 -p {port}','-w','start'],env=env,stdout=log,stderr=log,timeout=90)
  if p.returncode:raise RuntimeError('Fixture PostgreSQL startup failed')
 started=True
 sql("""
 CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role; CREATE ROLE scansafe_ilp_service;
 CREATE SCHEMA auth; CREATE SCHEMA scansafe_private;
 CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('fixture.actor',true),'')::uuid $$;
 CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('role',current_setting('fixture.role',true)) $$;
 CREATE FUNCTION public.current_user_role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT current_setting('fixture.role',true) $$;
 CREATE TABLE public.evacuees(evacuee_id bigint PRIMARY KEY,auth_user_id uuid,full_name text,approval_status text);
 CREATE TABLE public.barcodes(barcode_id bigint PRIMARY KEY,evacuee_id bigint,status text);
 CREATE TABLE public.notifications(notification_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,recipient_id uuid,title text,message text,notification_level text,category text,audience text,status text);
 CREATE TABLE public.need_requests(request_id bigint,owner_id uuid,status text);
 CREATE TABLE scansafe_private.announcement_publications(notification_id bigint PRIMARY KEY);
 CREATE TABLE scansafe_private.fixture_candidates(number text,owner_id uuid,person_id uuid,consent_at timestamptz default now());
 CREATE TABLE scansafe_private.fixture_legacy( notification_id bigint,kind text);
 CREATE FUNCTION scansafe_private.household_sms_candidates(p_scope text) RETURNS TABLE(number text,owner_id uuid,person_id uuid,consent_at timestamptz) LANGUAGE sql STABLE AS $$
 SELECT c.number,c.owner_id,c.person_id,c.consent_at FROM scansafe_private.fixture_candidates c JOIN public.evacuees e ON e.auth_user_id=c.owner_id WHERE p_scope='registered' OR (p_scope='approved' AND e.approval_status='approved') $$;
 CREATE FUNCTION public.send_scansafe_announcement(t text,b text,a text,l text,c text) RETURNS bigint LANGUAGE plpgsql AS $$ DECLARE id bigint; BEGIN INSERT INTO public.notifications(title,message,audience,notification_level,category,status) VALUES(t,b,a,l,c,'active') RETURNING notification_id INTO id; INSERT INTO scansafe_private.announcement_publications VALUES(id); RETURN id; END $$;
 CREATE FUNCTION scansafe_private.enqueue_sms(p_notification bigint,p_owner uuid,p_kind text) RETURNS void LANGUAGE sql AS $$ INSERT INTO scansafe_private.fixture_legacy VALUES(p_notification,p_kind) $$;
 """)
 for n in ['SCANSAFE_ANNOUNCEMENT_SMS_QUEUE.sql','SCANSAFE_ANNOUNCEMENT_SMS_REVIEW_GATE.sql','SCANSAFE_ANNOUNCEMENT_SMS_WORKER.sql','SCANSAFE_ANNOUNCEMENT_SMS_WORKER_ACCESS.sql']:
  file(root/'docs'/n)
 sql("INSERT INTO public.evacuees VALUES(1,'"+a+"','Synthetic A','approved'),(2,'"+b+"','Synthetic B','approved'),(3,'"+c+"','Synthetic C','pending'); INSERT INTO scansafe_private.fixture_candidates(number,owner_id) VALUES('09100000001','"+a+"'),('09100000002','"+b+"'),('09100000003','"+c+"'); UPDATE scansafe_private.announcement_sms_control SET enabled=true,enabled_at=now()-interval '1 minute';")
 file(root/'docs'/'SCANSAFE_SMS_RECIPIENT_SELECTION_APPROVAL_CANDIDATE.sql')
 sql("CREATE TRIGGER scansafe_sms_specific_notice AFTER INSERT ON public.notifications FOR EACH ROW EXECUTE FUNCTION scansafe_private.sms_specific_notice()")
 ok('no backfill',sql('SELECT count(*) FROM scansafe_private.announcement_sms_jobs')=='0')
 options=json.loads(adm('SELECT public.list_scansafe_sms_recipients()'))
 ok('only approved recipients listed, no raw number',len(options['rows'])==2 and all(set(x)=={'evacuee_id','full_name','eligible_numbers'} for x in options['rows']))
 for name,statement in [('anonymous list denied','SELECT public.list_scansafe_sms_recipients()'),('pending selection denied',"SET fixture.actor='"+admin+"'; SET fixture.role='admin'; SELECT public.review_scansafe_selected_sms(ARRAY[3]::bigint[])")]:
  try:sql(statement)
  except RuntimeError:ok(name,True)
  else:raise AssertionError(name)
 ticket=json.loads(adm('SELECT public.review_scansafe_selected_sms(ARRAY[1]::bigint[])'))
 ok('selected review count',ticket['eligible_numbers']==1 and ticket['scope']=='selected')
 receipt=json.loads(adm("SELECT public.publish_scansafe_announcement_sms('"+ticket['review_token']+"','Synthetic notice','Synthetic body','info','announcement','Synthetic instruction',1)"))
 ok('one selected number only',sql("SELECT count(*) FROM scansafe_private.announcement_sms_jobs WHERE number='09100000001'")=='1' and sql("SELECT count(*) FROM scansafe_private.announcement_sms_jobs")=='1')
 replay=json.loads(adm("SELECT public.publish_scansafe_announcement_sms('"+ticket['review_token']+"','Synthetic notice','Synthetic body','info','announcement','Synthetic instruction',1)"))
 ok('same publication idempotent',replay['replayed'] and replay['notification_id']==receipt['notification_id'])
 claimed=json.loads(worker('SELECT public.claim_scansafe_announcement_sms()'))
 ok('selected announcement claim accepted',claimed['status']=='processing' and claimed['number']=='09100000001')
 worker("SELECT public.finish_scansafe_announcement_sms("+str(claimed['job_id'])+",'"+claimed['claim_token']+"','provider_queued','0123456789abcdef01234567')")
 sql("UPDATE scansafe_private.announcement_sms_jobs SET claimed_at=now()-interval '2 minutes';")
 sql("BEGIN; UPDATE public.evacuees SET approval_status='approved' WHERE evacuee_id=3; INSERT INTO public.notifications(recipient_id,title,category,audience,status) VALUES('"+c+"','Registration Approved','system','specific','active'); INSERT INTO public.barcodes VALUES(30,3,'active'); COMMIT;")
 ok('new approval enqueued after active barcode and no legacy duplicate',sql("SELECT count(*) FROM scansafe_private.announcement_sms_jobs WHERE approval_barcode_id=30 AND status='queued'")=='1' and sql("SELECT count(*) FROM scansafe_private.fixture_legacy WHERE kind='approval'")=='0')
 sql("INSERT INTO public.notifications(recipient_id,title,category,audience,status) VALUES('"+c+"','Registration Approved','system','specific','active')")
 ok('same barcode cannot enqueue twice',sql("SELECT count(*) FROM scansafe_private.announcement_sms_jobs WHERE approval_barcode_id=30")=='1')
 claimed=json.loads(worker('SELECT public.claim_scansafe_announcement_sms()'))
 ok('approval claim accepted without announcement publication',claimed['status']=='processing' and claimed['number']=='09100000003' and 'barcode' in claimed['message'])
 worker("SELECT public.finish_scansafe_announcement_sms("+str(claimed['job_id'])+",'"+claimed['claim_token']+"','provider_queued','0123456789abcdef01234568')")
 sql("UPDATE scansafe_private.announcement_sms_jobs SET claimed_at=now()-interval '2 minutes';")
 sql("INSERT INTO public.notifications(recipient_id,title,category,audience,status) VALUES('"+b+"','Registration Approved','system','specific','active')")
 ok('no active barcode means no approval job',sql("SELECT count(*) FROM scansafe_private.announcement_sms_jobs WHERE approval_owner_id='"+b+"'")=='0')
 ticket=json.loads(adm('SELECT public.review_scansafe_selected_sms(ARRAY[2]::bigint[])'))
 sql("DELETE FROM scansafe_private.fixture_candidates WHERE owner_id='"+b+"'")
 try:adm("SELECT public.publish_scansafe_announcement_sms('"+ticket['review_token']+"','Synthetic notice','Synthetic body','info','announcement','Synthetic instruction',1)")
 except RuntimeError:ok('recipient change blocks publication',True)
 else:raise AssertionError('recipient change not blocked')
 print('All isolated checks passed; no provider requests made.',flush=True)
 # Additional registration-specific tests. Underlying v2 registration and SMS
 # preference endpoints use synthetic contract fixtures; real migration wrapper
 # and real approval enqueue trigger run together without any provider calls.
 sql("""
 GRANT USAGE ON SCHEMA auth,scansafe_private TO authenticated;
 ALTER TABLE public.evacuees ADD COLUMN contact_number text;
 CREATE TABLE scansafe_private.sms_preferences(owner_id uuid PRIMARY KEY,number text,enabled boolean,updated_at timestamptz DEFAULT now());
 REVOKE ALL ON scansafe_private.sms_preferences FROM PUBLIC,anon,authenticated;
 CREATE FUNCTION scansafe_private.sms_number(uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$ SELECT CASE WHEN contact_number ~ '^09[0-9]{9}$' THEN contact_number END FROM public.evacuees WHERE auth_user_id=$1 $$;
 CREATE FUNCTION public.complete_scansafe_registration_v2(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
 DECLARE i bigint;
 BEGIN
 IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION 'Evacuee required'; END IF;
 IF EXISTS(SELECT 1 FROM public.evacuees WHERE auth_user_id=auth.uid()) THEN RAISE EXCEPTION 'Existing registration'; END IF;
 SELECT coalesce(max(evacuee_id),0)+1 INTO i FROM public.evacuees;
 INSERT INTO public.evacuees(evacuee_id,auth_user_id,full_name,approval_status,contact_number) VALUES(i,auth.uid(),$1,'pending',$13->>'primary_contact');
 RETURN jsonb_build_object('status','created','evacuee_id',i,'registration_code','TEST-'||i,'roster_revision',1,'requires_id_upload',true);
 END $$;
 CREATE FUNCTION public.set_scansafe_sms_preference(p_enabled boolean,p_confirmed boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
 DECLARE n text;
 BEGIN
 IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION 'Evacuee required';END IF;
 n:=scansafe_private.sms_number(auth.uid());
 IF p_enabled AND (n IS NULL OR p_confirmed IS DISTINCT FROM true) THEN RAISE EXCEPTION 'Confirm number';END IF;
 INSERT INTO scansafe_private.sms_preferences(owner_id,number,enabled) VALUES(auth.uid(),n,p_enabled) ON CONFLICT(owner_id) DO UPDATE SET enabled=excluded.enabled;
 RETURN jsonb_build_object('viewer_id',auth.uid(),'eligible',n IS NOT NULL,'enabled',p_enabled,'masked_number','*******'||right(n,4));
 END $$;
 CREATE OR REPLACE FUNCTION scansafe_private.household_sms_candidates(p_scope text) RETURNS TABLE(number text,owner_id uuid,person_id uuid,consent_at timestamptz) LANGUAGE sql STABLE AS $$
 SELECT c.number,c.owner_id,c.person_id,c.consent_at FROM scansafe_private.fixture_candidates c JOIN public.evacuees e ON e.auth_user_id=c.owner_id WHERE p_scope='registered' OR (p_scope='approved' AND e.approval_status='approved')
 UNION ALL
 SELECT p.number,p.owner_id,NULL::uuid,p.updated_at FROM scansafe_private.sms_preferences p JOIN public.evacuees e ON e.auth_user_id=p.owner_id WHERE p.enabled AND p.number=scansafe_private.sms_number(p.owner_id) AND (p_scope='registered' OR (p_scope='approved' AND e.approval_status='approved'));
 $$;
 """)
 file(root/'docs'/'SCANSAFE_REGISTRATION_SMS_OPT_IN_CANDIDATE.sql')
 d='00000000-0000-4000-8000-000000000014'
 e='00000000-0000-4000-8000-000000000015'
 f='00000000-0000-4000-8000-000000000016'
 def actor(uid,role,stmt):return sql("SET fixture.actor='"+uid+"'; SET fixture.role='"+role+"'; SET ROLE authenticated; "+stmt)
 def deny(name,fn):
  try:fn()
  except RuntimeError:ok(name,True)
  else:raise AssertionError(name)
 def reg(uid,opt,number):
  return json.loads(actor(uid,'evacuee',"SELECT public.complete_scansafe_registration_v3('Synthetic','fixture@example.test',30,'Female',1,'None','Fixture','Abangan Norte','Marilao','Other Government ID','FIXTURE','[]','{\"primary_contact\":\""+number+"\"}',"+opt+")"))
 ok('anonymous registration and review RPC grants denied',sql("SELECT NOT has_function_privilege('anon','public.complete_scansafe_registration_v3(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean)','EXECUTE') AND NOT has_function_privilege('anon','public.get_scansafe_registration_sms_review(bigint)','EXECUTE')")=='t')
 rd=reg(d,'true','09100000004');re=reg(e,'false','09100000005')
 ok('explicit opt-in saved at registration',rd['sms_enabled'] is True and sql("SELECT count(*) FROM scansafe_private.sms_preferences WHERE owner_id='"+d+"' AND enabled")=='1')
 ok('unchecked opt-in does not subscribe',re['sms_enabled'] is False and sql("SELECT count(*) FROM scansafe_private.sms_preferences WHERE owner_id='"+e+"'")=='0')
 deny('invalid opt-in number rolls back registration',lambda:reg(f,'true','invalid'))
 ok('no partial registration left after opt-in failure',sql("SELECT count(*) FROM public.evacuees WHERE auth_user_id='"+f+"'")=='0')
 deny('null SMS choice denied',lambda:reg(f,'NULL','09100000006'))
 review=lambda i:json.loads(actor(admin,'admin','SELECT public.get_scansafe_registration_sms_review('+str(i)+')'))
 ok('administrator sees only status not number',review(rd['evacuee_id'])['enabled'] is True and set(review(rd['evacuee_id']))=={'viewer_id','evacuee_id','eligible','enabled'})
 ok('administrator sees disabled state',review(re['evacuee_id'])['enabled'] is False)
 deny('evacuee cannot read another registration SMS review',lambda:actor(d,'evacuee','SELECT public.get_scansafe_registration_sms_review('+str(re['evacuee_id'])+')'))
 deny('staff cannot use administrator SMS review',lambda:actor(admin,'staff','SELECT public.get_scansafe_registration_sms_review('+str(rd['evacuee_id'])+')'))
 ok('raw preference table remains inaccessible',sql("SELECT NOT has_table_privilege('authenticated','scansafe_private.sms_preferences','SELECT')")=='t')
 def approve(uid,i):
  sql("BEGIN; UPDATE public.evacuees SET approval_status='approved' WHERE evacuee_id="+str(i)+"; INSERT INTO public.notifications(recipient_id,title,category,audience,status) VALUES('"+uid+"','Registration Approved','system','specific','active'); INSERT INTO public.barcodes VALUES("+str(100+i)+","+str(i)+",'active'); COMMIT;")
 approve(d,rd['evacuee_id']);approve(e,re['evacuee_id'])
 ok('opted-in new approval creates exactly one TextBee job',sql("SELECT count(*) FROM scansafe_private.announcement_sms_jobs WHERE approval_owner_id='"+d+"' AND status='queued'")=='1')
 ok('no approval SMS for declined consent',sql("SELECT count(*) FROM scansafe_private.announcement_sms_jobs WHERE approval_owner_id='"+e+"'")=='0')
 actor(e,'evacuee','SELECT public.set_scansafe_sms_preference(true,true)')
 ok('later consent does not replay prior approval',sql("SELECT count(*) FROM scansafe_private.announcement_sms_jobs WHERE approval_owner_id='"+e+"'")=='0')
 print('Registration SMS tests passed; no provider requests made.',flush=True)

finally:
 if started:
  try:run('pg_ctl',['-D',str(tmp/'data'),'-m','fast','-w','stop'])
  except Exception:pass
 shutil.rmtree(tmp,ignore_errors=True)
