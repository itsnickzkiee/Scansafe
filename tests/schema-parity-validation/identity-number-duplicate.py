"""Isolated ID-side metadata and access checks. Synthetic objects only; no camera, actual IDs or provider."""
import pathlib,json
root=pathlib.Path(__file__).resolve().parents[2]
source=(root/'tests/schema-parity-validation/sms-recipient-selection-approval.py').read_text(encoding='utf-8-sig')
exec(source.split("try:\n run('initdb'")[0])
def actor(uid,role,stmt):return sql("SET fixture.actor='"+uid+"'; SET fixture.role='"+role+"'; SET ROLE authenticated; "+stmt)
def deny(name,fn):
 try:fn()
 except RuntimeError:ok(name,True)
 else:raise AssertionError(name)
def quote(s):return "NULL" if s is None else "'"+s.replace("'","''")+"'"
try:
 run('initdb',['-D',str(tmp/'data'),'-U','fixture_owner','--pwfile='+str(pw),'--auth=scram-sha-256','--encoding=UTF8'])
 with (tmp/'startup.log').open('w') as log:
  p=subprocess.run([str(bin/'pg_ctl.exe'),'-D',str(tmp/'data'),'-l',str(tmp/'postgres.log'),'-o',f'-h 127.0.0.1 -p {port}','-w','start'],env=env,stdout=log,stderr=log,timeout=90)
  if p.returncode:raise RuntimeError('Fixture startup failed')
 started=True
 sql("""
 CREATE ROLE anon; CREATE ROLE authenticated;
 CREATE SCHEMA auth; CREATE SCHEMA storage; CREATE SCHEMA scansafe_private;
 GRANT USAGE ON SCHEMA auth,scansafe_private TO authenticated;
 CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('fixture.actor',true),'')::uuid $$;
 CREATE FUNCTION public.current_user_role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT current_setting('fixture.role',true) $$;
 CREATE FUNCTION public.is_staff() RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT public.current_user_role() IN ('admin','staff') $$;
 CREATE TABLE public.profiles(id uuid PRIMARY KEY,role text);
 CREATE TABLE public.evacuee_groups(group_id bigint PRIMARY KEY,group_size integer);
 CREATE TABLE public.evacuees(evacuee_id bigint PRIMARY KEY,auth_user_id uuid,group_id bigint,group_size int,valid_id_type text,valid_id_number text,approval_status text,registration_require_roster boolean DEFAULT true);
 CREATE TABLE public.evacuee_needs(evacuee_id bigint);
 CREATE TABLE public.scansafe_account_media(owner_id uuid,kind text,evacuee_id bigint,object_path text,content_type text,byte_size bigint,uploaded_at timestamptz DEFAULT now(),PRIMARY KEY(owner_id,kind));
 CREATE TABLE storage.objects(bucket_id text,name text PRIMARY KEY,metadata jsonb);
 CREATE TABLE scansafe_private.registration_verifications(verification_id bigint,evacuee_id bigint,reviewed_at timestamptz,registration_revision integer,roster_revision integer);
 CREATE FUNCTION public.log_scansafe_audit(text,text,text,jsonb) RETURNS void LANGUAGE sql AS $$ SELECT NULL::void $$;
 CREATE FUNCTION scansafe_private.read_household(bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('viewer_id',auth.uid(),'status','reported','declared_size',1,'members',jsonb_build_array(jsonb_build_object('name','synthetic'))) $$;
 """)
 sql("INSERT INTO public.profiles VALUES ('"+a+"','evacuee'),('"+b+"','evacuee'),('"+c+"','evacuee'),('"+admin+"','admin'); INSERT INTO public.evacuee_groups VALUES (1,1),(2,1),(3,1); INSERT INTO public.evacuees(evacuee_id,auth_user_id,group_id,group_size,valid_id_type,valid_id_number,approval_status) VALUES(1,'"+c+"',3,1,'National ID','LEGACY','approved')")
 def path(uid,i):return uid+'/valid-id/'+f'00000000-0000-4000-8000-{i:012d}'+'.jpg'
 def obj(p,tag,size=1000):sql("INSERT INTO storage.objects VALUES('scansafe-account-media',"+quote(p)+","+quote(json.dumps(dict(mimetype='image/jpeg',size=size,eTag=tag)))+"::jsonb)")
 legacy=path(c,1);obj(legacy,'legacy')
 sql("INSERT INTO public.scansafe_account_media(owner_id,kind,evacuee_id,object_path,content_type,byte_size) VALUES ('"+c+"','valid-id',1,"+quote(legacy)+",'image/jpeg',1000)")
 file(root/'docs/SCANSAFE_SEPARATE_ID_CAPTURE_CANDIDATE.sql')
 ok('legacy approved registration preserved',sql("SELECT (scansafe_private.id_capture_status(1)->>'id_capture_ready')::boolean")=='t')
 sql("INSERT INTO public.evacuees(evacuee_id,auth_user_id,group_id,group_size,valid_id_type,valid_id_number,approval_status) VALUES(2,'"+a+"',1,1,'National ID','CARD1','pending'),(3,'"+b+"',2,1,'Passport','PASS2','pending')")
 front=path(a,2);back=path(a,3);duplicate=path(a,4);foreign=path(b,5);oversize=path(a,6)
 for p,t,z in [(front,'front',1000),(back,'back',1000),(duplicate,'front',1000),(foreign,'passport',1000),(oversize,'big',2097153)]:obj(p,t,z)
 own=lambda stmt:actor(a,'evacuee',stmt)
 staff=lambda stmt:actor(admin,'admin',stmt)
 other=lambda stmt:actor(b,'evacuee',stmt)
 def save(role,typ,f,b):return json.loads(role("SELECT public.save_scansafe_id_capture("+quote(typ)+","+quote(f)+","+quote(b)+")"))
 deny('anonymous capture RPC denied',lambda:sql("SET ROLE anon; SELECT public.save_scansafe_id_capture('National ID',NULL,NULL)"))
 ok('private capture metadata inaccessible',sql("SELECT NOT has_table_privilege('authenticated','scansafe_private.registration_id_captures','SELECT')")=='t')
 ok('all new registrations require separate evidence',sql("SELECT bool_and(id_capture_required) FROM public.evacuees WHERE evacuee_id IN (2,3)")=='t')
 deny('missing back rejected',lambda:save(own,'National ID',front,None))
 deny('same path rejected',lambda:save(own,'National ID',front,front))
 deny('identical ETag rejected',lambda:save(own,'National ID',front,duplicate))
 deny('other household object rejected',lambda:save(own,'National ID',front,foreign))
 deny('oversize side rejected',lambda:save(own,'National ID',front,oversize))
 deny('unuploaded back rejected',lambda:save(own,'National ID',front,path(a,99)))
 deny('mismatched ID type rejected',lambda:save(own,'Passport',front,None))
 deny('old single-image RPC cannot bypass new gate',lambda:own("SELECT public.save_scansafe_account_media('valid-id',"+quote(front)+")"))
 deny('direct approval fails before capture',lambda:sql("UPDATE public.evacuees SET approval_status='approved' WHERE evacuee_id=2"))
 ok('failed uploads did not create pair metadata',sql('SELECT count(*) FROM scansafe_private.registration_id_captures')=='0')
 result=save(own,'National ID',front,back)
 ok('front and back saved and independently returned',result['valid_id']['path']==front and result['valid_id_back']['path']==back and result['id_capture_ready'])
 ok('staff review has both sides',json.loads(staff('SELECT scansafe_private.registration_review_packet(2)'))['review']['valid_id_back']['path']==back)
 ok('other household cannot view back object',other("SELECT public.scansafe_can_access_account_media("+quote(back)+",'select')")=='f')
 ok('staff can view recorded back object',staff("SELECT public.scansafe_can_access_account_media("+quote(back)+",'select')")=='t')
 ok('owner cannot delete recorded back',own("SELECT public.scansafe_can_access_account_media("+quote(back)+",'delete')")=='f')
 oldtoken=json.loads(staff('SELECT scansafe_private.registration_review_packet(2)'))['review_token']
 replacement=path(a,7);obj(replacement,'back2')
 save(own,'National ID',front,replacement)
 ok('retake invalidates prior review token',json.loads(staff('SELECT scansafe_private.registration_review_packet(2)'))['review_token']!=oldtoken)
 sql("DELETE FROM storage.objects WHERE name="+quote(replacement))
 ok('missing stored back fails readiness',not json.loads(staff('SELECT scansafe_private.registration_review_packet(2)'))['id_ready'])
 deny('missing stored back blocks approval',lambda:sql("UPDATE public.evacuees SET approval_status='approved' WHERE evacuee_id=2"))
 save(own,'National ID',front,back);sql("UPDATE public.evacuees SET approval_status='approved' WHERE evacuee_id=2")
 ok('complete capture permits approval',sql('SELECT approval_status FROM public.evacuees WHERE evacuee_id=2')=='approved')
 deny('approved ID cannot be replaced by owner',lambda:save(own,'National ID',front,back))
 result=save(other,'Passport',foreign,None)
 ok('passport information page only permitted',result['id_capture_ready'] and not result['id_capture_requires_back'] and result['valid_id_back'] is None)
 print('Separate ID capture tests passed, synthetic metadata only.',flush=True)
 sql("""
 ALTER TABLE public.evacuees ADD COLUMN full_name text DEFAULT 'Fixture Person', ADD COLUMN birth_date date, ADD COLUMN age int DEFAULT 35, ADD COLUMN gender text DEFAULT 'Female', ADD COLUMN needs_summary text DEFAULT 'None', ADD COLUMN address text DEFAULT 'Fixture street', ADD COLUMN barangay text DEFAULT 'Abangan Norte', ADD COLUMN city text DEFAULT 'Marilao', ADD COLUMN contact_number text, ADD COLUMN registration_revision int DEFAULT 1;
 ALTER TABLE scansafe_private.registration_verifications ADD COLUMN reviewer_id uuid, ADD COLUMN review_token text, ADD COLUMN transaction_id bigint, ADD COLUMN checks jsonb;
 CREATE TABLE scansafe_private.household_roster_submissions(submission_id bigint,evacuee_id bigint,group_id bigint,declared_size int,revision int);
 CREATE TABLE scansafe_private.household_roster_members(submission_id bigint);
 CREATE FUNCTION public.approve_evacuee_registration(bigint) RETURNS text LANGUAGE sql AS $$ SELECT 'FIXTURE-CODE'::text $$;
 CREATE FUNCTION public.reject_evacuee_registration_v2(bigint,text[],text) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('rejected',true,'evacuee_id',$1) $$;
 """)
 sql("UPDATE public.evacuees SET full_name='Fixture Match',birth_date='1990-01-01' WHERE evacuee_id=3")
 guard_file=tmp/'fixture-registration-guard.sql'
 guard_file.write_text(r"""CREATE OR REPLACE FUNCTION scansafe_private.registration_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k text; t text; r record;
begin
 if tg_op='INSERT' then
  new.registration_require_roster:=true;
  if new.auth_user_id is null then raise exception using errcode='42501',message='Authenticated registration required'; end if;
  if new.approval_status is distinct from 'pending' then raise exception using errcode='22023',message='New registrations require review'; end if;
 else
  new.registration_require_roster:=old.registration_require_roster;
 end if;
 if tg_op='INSERT' or (new.full_name,new.age,new.gender,new.group_size,new.needs_summary,new.address,new.barangay,new.city,new.valid_id_type,new.valid_id_number,new.contact_number) is distinct from (old.full_name,old.age,old.gender,old.group_size,old.needs_summary,old.address,old.barangay,old.city,old.valid_id_type,old.valid_id_number,old.contact_number) then
  if btrim(coalesce(new.full_name,''))='' or length(btrim(new.full_name))>150 or new.full_name !~ '^[[:alpha:]][[:alpha:] .,''’\-]*$' then raise exception using errcode='22023',message='Check full name'; end if;
  if new.age is null or new.age not between 1 and 120 or new.gender is null or new.gender not in ('Male','Female') or new.group_size is null or new.group_size not between 1 and 50 then raise exception using errcode='22023',message='Check age, gender and household size'; end if;
  if btrim(coalesce(new.address,''))='' or length(new.address)>250 or new.barangay is null or new.barangay not in ('Abangan Norte','Abangan Sur') or new.city is distinct from 'Marilao' then raise exception using errcode='22023',message='Select Abangan Norte or Abangan Sur, Marilao, Bulacan'; end if;
  if length(coalesce(new.needs_summary,''))>500 or (nullif(btrim(new.contact_number),'') is not null and new.contact_number !~ '^09[0-9]{9}$') then raise exception using errcode='22023',message='Check contact number and assistance notes'; end if;
  if new.valid_id_type is null or new.valid_id_type not in ('National ID','Barangay ID','Voter''s ID','Driver''s License','School ID','Senior Citizen ID','PWD ID','Passport','Other Government ID') or new.valid_id_number is null or length(btrim(new.valid_id_number)) not between 2 and 40 then raise exception using errcode='22023',message='Check ID type and number'; end if;
  if new.valid_id_type='National ID' then
   if regexp_replace(new.valid_id_number,'[- ]','','g') !~ '^[0-9]{16}$' then raise exception using errcode='22023',message='National ID card number must contain 16 digits'; end if;
  elsif btrim(new.valid_id_number) !~ '^[A-Za-z0-9][A-Za-z0-9 /-]{1,39}$' then raise exception using errcode='22023',message='Check printed ID number'; end if;
  if tg_op='UPDATE' and old.approval_status='approved' and auth.uid() is not null and old.auth_user_id=auth.uid() then raise exception using errcode='42501',message='Approved registration cannot be overwritten'; end if;
  if tg_op='INSERT' or (new.valid_id_type,new.valid_id_number) is distinct from (old.valid_id_type,old.valid_id_number) then
   t:=lower(btrim(new.valid_id_type)); k:=upper(regexp_replace(new.valid_id_number,'[^A-Za-z0-9]','','g'));
   perform pg_advisory_xact_lock(hashtextextended('scansafe-registration-id:'||t||':'||k,0));
   if exists(select 1 from public.evacuees e where e.evacuee_id is distinct from new.evacuee_id and lower(btrim(e.valid_id_type))=t and upper(regexp_replace(coalesce(e.valid_id_number,''),'[^A-Za-z0-9]','','g'))=k) then raise exception using errcode='23505',message='Registration requires ID review. Contact authorized personnel.'; end if;
  end if;
 end if;
 if new.registration_require_roster and new.approval_status='approved' and (tg_op='INSERT' or old.approval_status is distinct from 'approved') then
  select s.submission_id,s.group_id,s.declared_size into r from scansafe_private.household_roster_submissions s where s.evacuee_id=new.evacuee_id order by s.revision desc limit 1;
  if not found or r.group_id is distinct from new.group_id or r.declared_size is distinct from new.group_size or (select count(*) from scansafe_private.household_roster_members m where m.submission_id=r.submission_id)<>new.group_size then raise exception using errcode='22023',message='Complete the household roster before approval'; end if;
  if not exists(select 1 from public.scansafe_account_media m join storage.objects o on o.bucket_id='scansafe-account-media' and o.name=m.object_path where m.evacuee_id=new.evacuee_id and m.owner_id=new.auth_user_id and m.kind='valid-id') then raise exception using errcode='22023',message='Confirm the private ID image before approval'; end if;
 end if;
 return new;
end $function$;
 CREATE TRIGGER aa_scansafe_registration_guard BEFORE INSERT OR UPDATE ON public.evacuees FOR EACH ROW EXECUTE FUNCTION scansafe_private.registration_guard();
 """,encoding='utf-8')
 file(guard_file)
 file(root/'docs'/'SCANSAFE_IDENTITY_NUMBER_DUPLICATE_CANDIDATE.sql')
 valid=lambda typ,num:sql("SELECT scansafe_private.identity_number_valid("+quote(typ)+","+quote(num)+")")
 ok('national PCN digits accepted',valid('National ID','1234567890123456')=='t')
 ok('national PCN four-digit groups accepted',valid('National ID','1234-5678-9012-3456')=='t')
 ok('malformed grouping rejected',valid('National ID','12-34567890123456')=='f')
 ok('unknown ID type rejected',valid('Unknown','ABC123')=='f')
 ok('local printed identifier accepts separators',valid('Barangay ID','ABC-123')=='t')
 ok('local format rejects letters-only and trailing separators',valid('Barangay ID','ABC')=='f' and valid('Barangay ID','ABC123-')=='f')
 ok('new private identity count RPC inaccessible',sql("SELECT NOT has_function_privilege('authenticated','scansafe_private.possible_representative_matches(bigint,text,date)','EXECUTE')")=='t')
 fresh='00000000-0000-4000-8000-000000000099'
 sql("INSERT INTO public.profiles VALUES ('"+fresh+"','evacuee')")
 def insert(n,typ,number,name='Fixture Match',dob='1990-01-01'):
  return sql("INSERT INTO public.evacuees(evacuee_id,auth_user_id,group_id,group_size,valid_id_type,valid_id_number,approval_status,full_name,birth_date) VALUES("+str(n)+",'"+fresh+"',3,1,"+quote(typ)+","+quote(number)+",'pending',"+quote(name)+","+quote(dob)+")")
 deny('malformed number blocked on direct insert',lambda:insert(4,'Barangay ID','ABC--123'))
 deny('normalized duplicate blocked by original server guard',lambda:insert(4,'Passport','pass-2'))
 before=json.loads(staff('SELECT scansafe_private.registration_review_packet(3)'))
 insert(4,'Barangay ID','FIXTURE-004','Fixture   Match')
 after=json.loads(staff('SELECT scansafe_private.registration_review_packet(3)'))
 ok('same normalized name and DOB flagged independently',after['possible_identity_count']==1 and after['duplicate_count']==0)
 ok('new possible match invalidates review token',before['review_token']!=after['review_token'])
 deny('resident cannot read staff identity packet',lambda:other('SELECT scansafe_private.registration_review_packet(3)'))
 checks=dict(identity=True,address=True,household=True,assistance=True)
 def decision(token,checks):
  return json.loads(staff("SELECT scansafe_private.verify_registration_decision(3,"+quote(token)+",'approve',"+quote(json.dumps(checks))+"::jsonb,ARRAY[]::text[],NULL)"))
 deny('old review token cannot approve',lambda:decision(before['review_token'],checks))
 deny('possible match requires documented review',lambda:decision(after['review_token'],checks))
 deny('review checkbox without reason rejected',lambda:decision(after['review_token'],dict(checks,possible_identity_reviewed=True)))
 result=decision(after['review_token'],dict(checks,possible_identity_reviewed=True,possible_identity_reason='Synthetic independent review'))
 ok('reviewed possible match may proceed without automatic merge',result['approved'] and sql("SELECT count(*) FROM scansafe_private.registration_verifications WHERE checks->>'possible_identity_reviewed'='true'")=='1')
 print('Identity number and duplicate checks passed; synthetic records only.',flush=True)

finally:
 if started:
  try:run('pg_ctl',['-D',str(tmp/'data'),'-m','fast','-w','stop'])
  except Exception:pass
 shutil.rmtree(tmp,ignore_errors=True)
