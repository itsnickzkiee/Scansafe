"""Run selected ScanSafe allocation functions against a disposable local PostgreSQL cluster.

The fixture includes verbatim deployed function definitions, minimal synthetic tables,
and stubbed identity/roster/audit helpers. Not a complete Supabase/RLS integration test.
Never connects to an existing database, and never reads application environment files.
"""
import argparse, json, os, pathlib, secrets, shutil, socket, subprocess, tempfile, time

HERE = pathlib.Path(__file__).resolve().parent
ACTOR = {1: "00000000-0000-4000-8000-000000000001",
         2: "00000000-0000-4000-8000-000000000002"}
parser = argparse.ArgumentParser()
parser.add_argument("--pg-bin", default=r"C:\Program Files\PostgreSQL\17\bin")
args = parser.parse_args()
BIN = pathlib.Path(args.pg_bin)
def exe(name):
    path = BIN / (name + (".exe" if os.name == "nt" else ""))
    if not path.is_file():
        raise RuntimeError("Missing PostgreSQL executable: " + str(path))
    return str(path)
env = {k:v for k,v in os.environ.items() if not k.upper().startswith("PG")}
def run(cmd, timeout=90, check=True):
    p = subprocess.run(cmd, env=env, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)
    if check and p.returncode:
        raise RuntimeError(str(cmd[0]) + ": " + p.stderr[-2000:] + p.stdout[-1000:])
    return p

root = pathlib.Path(tempfile.mkdtemp(prefix="scansafe-isolated-pg-"))
data = root / "data"
pwfile = root / "fixture-password.txt"
password = secrets.token_hex(32)
pwfile.write_text(password+"\n", encoding="ascii")
env["PGPASSWORD"] = password
env["PGCLIENTENCODING"] = "UTF8"
with socket.socket() as s:
    s.bind(("127.0.0.1",0))
    port = s.getsockname()[1]
base = [exe("psql"), "-X", "-h", "127.0.0.1", "-p", str(port), "-U", "fixture_owner", "-d", "postgres",
        "-Atq", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=verbose"]
started = False
results = []
def query(sql, check=True):
    return run(base+["-c",sql], timeout=20, check=check)
def scalar(sql):
    return query(sql).stdout.strip()
def session(name,actor,sql,hold=False):
    e = dict(env, PGAPPNAME=name)
    pre = "SET statement_timeout='15s'; SET lock_timeout='10s'; SET fixture.actor='"+ACTOR[actor]+"'; "
    command = pre + "BEGIN; "+sql+"; " + ("SELECT pg_sleep(3); " if hold else "") + "COMMIT;"
    return subprocess.Popen(base+["-c",command], env=e, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8", errors="replace")
def await_state(name, condition, child):
    deadline = time.monotonic()+6
    while time.monotonic()<deadline:
        if child.poll() is not None:
            out,err=child.communicate()
            raise AssertionError(name+" exited early: "+err+" "+out)
        if scalar("SELECT count(*) FROM pg_stat_activity WHERE application_name='"+name+"' AND "+condition)=="1":
            return
        time.sleep(.06)
    raise AssertionError("Did not observe expected database wait: "+name+" "+condition)
def finish(p):
    out,err=p.communicate(timeout=20)
    return {"code":p.returncode,"out":out.strip(),"err":err.strip()}
def race(first,second,first_actor=1,second_actor=2):
    a=session("scansafe-fixture-A",first_actor,first,True)
    b=None
    try:
        await_state("scansafe-fixture-A","wait_event='PgSleep'",a)
        b=session("scansafe-fixture-B",second_actor,second)
        await_state("scansafe-fixture-B","wait_event_type='Lock'",b)
        return finish(a),finish(b)
    finally:
        for child in (a,b):
            if child and child.poll() is None:
                child.kill()
                child.communicate(timeout=5)
def reset(capacities=(5,),sizes=(4,4)):
    query("""TRUNCATE scansafe_private.manual_allocation_reviews, public.fixture_audit, public.notifications,
    public.accommodation_assignments, public.scansafe_operation_stays, public.barcodes, public.evacuees,
    public.evacuee_groups, public.accommodation_spaces, public.shelters, public.scansafe_operations RESTART IDENTITY;
    INSERT INTO public.shelters VALUES(1,'Synthetic shelter','active');
    INSERT INTO public.scansafe_operations VALUES(1,'active');""")
    query("INSERT INTO public.accommodation_spaces VALUES "+",".join(
        f"({i},1,'S{i}','Fixture space {i}',{c},0,'available',true,'hallway',true)" for i,c in enumerate(capacities,1)))
    query("INSERT INTO public.evacuee_groups(group_id,group_size) VALUES "+",".join(f"({i},{n})" for i,n in enumerate(sizes,1)))
    query("INSERT INTO public.evacuees(evacuee_id,group_id,full_name,approval_status,current_status) VALUES "+",".join(f"({i},{i},'Fixture household {i}','approved','registered')" for i in range(1,len(sizes)+1)))
    query("INSERT INTO public.barcodes VALUES "+",".join(f"({i},'active')" for i in range(1,len(sizes)+1)))
def verify(assigned,reserved,manual=0):
    actual=json.loads(scalar("""SELECT jsonb_build_object(
    'active',(SELECT count(*) FROM public.accommodation_assignments WHERE assignment_status='active'),
    'reserved',(SELECT coalesce(sum(current_occupancy),0) FROM public.accommodation_spaces),
    'mismatch',(SELECT count(*) FROM public.accommodation_spaces s WHERE s.current_occupancy IS DISTINCT FROM
     (SELECT coalesce(sum(a.occupant_count),0) FROM public.accommodation_assignments a WHERE a.space_id=s.space_id AND a.assignment_status='active') OR s.current_occupancy>s.capacity OR (s.status='inactive' AND s.current_occupancy<>0)),
    'duplicates',(SELECT count(*) FROM (SELECT group_id FROM public.accommodation_assignments WHERE assignment_status='active' GROUP BY group_id HAVING count(*)>1) d),
    'manual',(SELECT count(*) FROM scansafe_private.manual_allocation_reviews),
    'overrides',(SELECT count(*) FROM public.accommodation_assignments WHERE override_flag))"""))
    expected={"active":assigned,"reserved":reserved,"mismatch":0,"duplicates":0,"manual":manual,"overrides":manual}
    assert actual==expected,(actual,expected)
    return actual
def record(name,state,rejection=None,lock=False):
    result={"case":name,"passed":True,"observed_lock_wait":lock,"state":state}
    if rejection: result["rejection"]=rejection
    results.append(result)
    print(json.dumps(result),flush=True)
def auto(group):return f"SELECT public.assign_group_gbeaa({group})"
def manual(group,expected=0):return f"SELECT public.assign_scansafe_reviewed_manual({group},1,1,5,{expected},'Synthetic reviewed override',true)"
def reject(r,codes):
    assert r["code"]!=0,r
    assert any(code in r["err"] for code in codes),r
    return next(code for code in codes if code in r["err"])

def catalog():
    return json.loads(scalar("""select jsonb_build_object(
    'tables',(select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','scansafe_private') and c.relkind='r'),
    'views',(select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','scansafe_private') and c.relkind='v'),
    'functions',(select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','scansafe_private') and p.prokind='f'),
    'triggers',(select count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','scansafe_private') and not t.tgisinternal),
    'policies',(select count(*) from pg_policies where schemaname in ('public','scansafe_private')),
    'constraints',(select count(*) from pg_constraint k join pg_class c on c.oid=k.conrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','scansafe_private') and k.contype in ('p','u','c','f','x')),
    'sequences',(select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','scansafe_private') and c.relkind='S'),
    'rls_tables',(select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','scansafe_private') and c.relkind='r' and c.relrowsecurity),
    'recommendation_hash',md5(pg_get_functiondef('public.gbeaa_recommend_space(bigint)'::regprocedure)),
    'base_hash',md5(pg_get_functiondef('public.scansafe_ops_gbeaa_base(bigint)'::regprocedure)))"""))
try:
    run([exe("initdb"),"-D",str(data),"-U","fixture_owner","-A","scram-sha-256","--pwfile="+str(pwfile),"--no-locale","-E","UTF8"],timeout=100)
    pwfile.unlink()
    with (root/"launcher.log").open("wb") as log:
        p=subprocess.run([exe("pg_ctl"),"-D",str(data),"-l",str(root/"postgres.log"),"-o",f"-h 127.0.0.1 -p {port}","-w","start"],env=env,stdout=log,stderr=log,timeout=90)
    started=(data/"postmaster.pid").exists()
    if p.returncode:raise RuntimeError((root/"launcher.log").read_text(errors="replace"))
    files=[HERE/"00-bootstrap.sql",HERE/"01-sequences.sql",HERE/"02-tables.sql"]+sorted(HERE.glob("06-functions-*.sql"))+[HERE/x for x in ("03-constraints.sql","04-indexes.sql","05-views.sql","07-policies.sql","08-triggers.sql","09-schema-grants.sql","10-relation-grants.sql","11-function-grants.sql")]
    for f in files:
        out=run(base+["-c","SET check_function_bodies=false; SET search_path=public,extensions,pg_catalog","-f",str(f)],timeout=60,check=False)
        if out.returncode: raise RuntimeError(f.name+": "+out.stderr[-3500:])
        print("RESTORED="+f.name,flush=True)
    c=catalog()
    print("CATALOG="+json.dumps(c),flush=True)
    expected={"tables":55,"views":1,"functions":274,"triggers":35,"policies":47,"constraints":290,"sequences":40,"rls_tables":55}
    for key,val in expected.items():assert c[key]==val,(key,c[key],val)
    record("application schema object-count parity",c)
    # Roles and real deployed staff lookup, not a stubbed is_staff().
    query("INSERT INTO auth.users(id,email) VALUES ('"+ACTOR[1]+"','synthetic-admin@example.invalid'),('"+ACTOR[2]+"','synthetic-resident@example.invalid'); INSERT INTO public.profiles(id,full_name,role) VALUES ('"+ACTOR[1]+"','Synthetic staff','admin'),('"+ACTOR[2]+"','Synthetic resident','evacuee')")
    for actor,expected_role in ((1,"t"),(2,"f")):
        actual=scalar("SET ROLE authenticated; SET fixture.actor='"+ACTOR[actor]+"'; SELECT public.is_staff()")
        assert actual==expected_role,(actual,expected_role)
        record("deployed staff authorization actor "+str(actor),{"staff":actual=="t"})
    packet=json.loads(scalar("SET ROLE authenticated; SET fixture.actor='"+ACTOR[1]+"'; SELECT public.get_scansafe_reservation_snapshot()"))
    assert packet["consistent"] is True and packet["reserved_slots"]==0 and packet["split_writes_enabled"] is False,packet
    record("deployed empty reservation reconciliation RPC",{"consistent":True,"reserved_slots":0})
    for role,actor in (("anon",ACTOR[1]),("authenticated",ACTOR[2])):
        r=query("SET ROLE "+role+"; SET fixture.actor='"+actor+"'; SELECT public.get_scansafe_reservation_snapshot()",False)
        assert r.returncode and "42501" in r.stderr,r.stderr
        record("deployed reservation RPC denies "+role+" nonstaff fixture",{"sqlstate":"42501"})

    # Same real approval path as whole-lifecycle baseline. Fictional two-adult household.
    def as_actor(sql,actor=1,role="authenticated",check=True):
        return query("SET ROLE "+role+"; SET fixture.actor='"+ACTOR[actor]+"'; "+sql,check)
    def rpc(sql,actor=1):
        return json.loads(as_actor(sql,actor).stdout.strip())
    def staff(sql):
        return scalar("SET fixture.actor='"+ACTOR[1]+"'; "+sql)
    def rejected(sql,code,actor=1,owner=False):
        r=query("SET fixture.actor='"+ACTOR[actor]+"'; "+sql,False) if owner else as_actor(sql,actor,check=False)
        assert r.returncode and code in r.stderr,r.stderr
    query("SET fixture.actor='"+ACTOR[2]+"'; INSERT INTO public.evacuee_groups(group_name,group_size) VALUES('Synthetic household',2); INSERT INTO public.evacuees(auth_user_id,group_id,full_name,age,gender,group_size,address,barangay,city,valid_id_type,valid_id_number,contact_number,email) VALUES('"+ACTOR[2]+"',1,'Synthetic Resident',35,'Female',2,'Fictional test address','Abangan Norte','Marilao','Barangay ID','FIXTURE ONLY','09000000000','synthetic-resident@example.invalid')")
    query("INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact,submitted_by) VALUES(1,1,1,2,'09000000000','"+ACTOR[2]+"'); INSERT INTO scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship) VALUES(1,1,'Synthetic Resident','1991-01-01','Female','Representative'),(1,2,'Synthetic Relative','1990-01-01','Male','Spouse'); INSERT INTO storage.objects(bucket_id,name,owner) VALUES('scansafe-account-media','fixture/valid-id.png','"+ACTOR[2]+"'); INSERT INTO public.scansafe_account_media(owner_id,kind,evacuee_id,object_path,content_type,byte_size) VALUES('"+ACTOR[2]+"','valid-id',1,'fixture/valid-id.png','image/png',1)")
    query("SET fixture.actor='"+ACTOR[1]+"'; INSERT INTO public.scansafe_operations(name,opened_by) VALUES('Synthetic operation','"+ACTOR[1]+"'); INSERT INTO public.shelters(shelter_name,location,total_capacity) VALUES('Synthetic shelter','Fixture only',4); INSERT INTO public.accommodation_spaces(shelter_id,space_code,space_name,space_type,capacity,accessible,status) VALUES(1,'S1','Synthetic room one','hallway',1,true,'available'),(1,'S2','Synthetic room two','hallway',1,true,'available'),(1,'S3','Synthetic reunion room','hallway',2,true,'inactive')")
    approval=rpc("SELECT public.get_scansafe_registration_verification(1)")
    assert approval["roster_ready"] and approval["id_ready"]
    approved=rpc("SELECT public.decide_scansafe_registration_v3(1,'"+approval["review_token"]+"','approve','{\"identity\":true,\"address\":true,\"household\":true,\"assistance\":true}'::jsonb,ARRAY[]::text[],'')")
    assert approved["approved"] and scalar("SELECT count(*) FROM scansafe_private.verified_household_members")=="2"
    record("native verified roster from actual approval",{"verified_members":2})

    run(base+["-f",str(HERE/"phase13-mobile-scanner-candidate.sql")],timeout=60)
    query("INSERT INTO public.scansafe_operations(status) VALUES('active')") if scalar("SELECT count(*) FROM public.scansafe_operations WHERE status='active'")=="0" else None
    def scanner(action,session=None,token=None,code=None,req=None,actor=1):
        args=[action,session,token,code,req]
        q="SELECT public.scansafe_mobile_scanner("+",".join("null" if x is None else "'"+x.replace("'","''")+"'" for x in args)+")"
        return rpc(q,actor)
    rejected("SELECT public.scansafe_mobile_scanner('create')","42501",actor=2)
    p=scanner('create'); assert p['status']=='waiting',p
    assert len(p['code'])==12
    assert scanner('desktop',p['session_id'])['status']=='waiting'
    assert scanner('pair',code='AAAAAAAAAAAA')['status']=='invalid_code'
    m=scanner('pair',code=p['code']);assert m['status']=='connected',m
    assert scanner('pair',code=p['code'])['status']=='invalid_code'
    assert scanner('mobile',p['session_id'],token='10000000-0000-4000-8000-000000000009')['status']=='disconnected'
    before=scalar("SELECT count(*) FROM public.scan_logs")
    r=scanner('capture',p['session_id'],m['token'],'INVALID-FIXTURE','10000000-0000-4000-8000-000000000001');assert r['status']=='captured' and not r['valid'],r
    assert scanner('capture',p['session_id'],m['token'],'INVALID-FIXTURE','10000000-0000-4000-8000-000000000002')['status']=='duplicate'
    h=scanner('mobile',p['session_id'],m['token']);assert len(h['rows'])==1 and 'barcode' not in h['rows'][0]
    h=scanner('desktop',p['session_id']);assert h['rows'][0]['barcode']=='INVALID-FIXTURE'
    assert scalar("SELECT count(*) FROM public.scan_logs")==before
    assert scanner('disconnect',p['session_id'])['status']=='disconnected'
    assert scanner('mobile',p['session_id'],m['token'])['status']=='disconnected'
    assert scanner('pair',code=p['code'])['status']=='invalid_code'
    record("mobile scanner one-time pairing, token isolation, duplicate suppression, history and disconnect; no attendance writes",{})
    ACTOR[3]="00000000-0000-4000-8000-000000000003"
    query("INSERT INTO auth.users(id,email) VALUES ('"+ACTOR[3]+"','synthetic-staff@example.invalid'); INSERT INTO public.profiles(id,full_name,role) VALUES ('"+ACTOR[3]+"','Synthetic staff two','staff')")
    p=scanner('create'); assert p['status']=='waiting'
    assert scanner('current')['session_id']==p['session_id']
    assert scanner('pair',code=p['code'],actor=3)['status']=='invalid_code'
    assert scanner('desktop',p['session_id'],actor=3)['status']=='disconnected'
    assert scanner('disconnect',p['session_id'],actor=3)['status']=='disconnected'
    m=scanner('pair',code=p['code']);assert m['status']=='connected'
    barcode=scalar("SELECT barcode_value FROM public.barcodes WHERE evacuee_id=1 LIMIT 1")
    assert barcode
    before=scalar("SELECT count(*) FROM public.scan_logs")
    r=scanner('capture',p['session_id'],m['token'],barcode,'10000000-0000-4000-8000-000000000003')
    assert r['status']=='captured' and r['valid'] and r['name']=='Synthetic Resident',r
    assert scanner('mobile',p['session_id'],m['token'])['rows'][0]['name']=='Synthetic Resident'
    assert scalar("SELECT count(*) FROM public.scan_logs")==before
    query("UPDATE scansafe_private.mobile_scanner_sessions SET expires_at=now()-interval '1 second' WHERE id='"+p['session_id']+"'")
    assert scanner('current')['status']=='disconnected'
    assert scalar("SELECT count(*) FROM scansafe_private.mobile_scanner_captures WHERE session_id='"+p['session_id']+"'")=="0"
    assert scanner('mobile',p['session_id'],m['token'])['status']=='disconnected'
    assert query("SET ROLE anon; SELECT public.scansafe_mobile_scanner('create')",False).returncode
    record("cross-account denial, real verified fixture name, current-session recovery, expiry cleanup and anon denial",{})



    run(base+["-f",str(HERE/"phase10f-notification-candidate.sql")],timeout=60)
    token="fixture-device-token-00000000001"
    pref="SELECT public.stage_set_scansafe_push_preference('"+token+"',true,true)"
    rejected(pref,"42501",actor=1)
    d=rpc(pref,2)
    assert d["enabled"] and "device_token" not in d and d["viewer_id"]==ACTOR[2],d
    record("push opt-in bound to owner; token never returned",{"enabled":True})
    def notice(title,audience="specific",recipient=None):
        who="'"+recipient+"'::uuid" if recipient else "null"
        return scalar("INSERT INTO public.notifications(created_by,recipient_id,title,message,notification_level,audience,category) VALUES('"+ACTOR[1]+"',"+who+",'"+title+"','Fixture only','info','"+audience+"','system') RETURNING notification_id")
    n=notice("Fixture specific notice",recipient=ACTOR[2])
    p=int(scalar("SELECT push_id FROM scansafe_private.push_outbox WHERE notification_id="+n))
    assert scalar("SELECT count(*) FROM scansafe_private.push_outbox")=="1"
    notice("Fixture staff notice","staff")
    assert scalar("SELECT count(*) FROM scansafe_private.push_outbox")=="1"
    rejected("SELECT public.stage_get_scansafe_push_dashboard()","42501",actor=2)
    rejected("SELECT public.claim_scansafe_push("+str(p)+",'"+ACTOR[1]+"')","42501")
    dash=rpc("SELECT public.stage_get_scansafe_push_dashboard()")
    assert len(dash["jobs"])==1 and "device_token" not in dash["jobs"][0]
    record("push queue respects audience and service-only claim",{"queued":1})
    claim=json.loads(scalar("SET ROLE service_role; SELECT public.claim_scansafe_push("+str(p)+",'"+ACTOR[1]+"')"))
    assert claim["status"]=="processing" and claim["device_token"]==token
    result=json.loads(scalar("SET ROLE service_role; SELECT public.finish_scansafe_push("+str(p)+",'"+claim["claim_token"]+"','provider_accepted','projects/fixture-project/messages/fixture-receipt')"))
    assert result["status"]=="provider_accepted"
    r=query("SET ROLE service_role; SELECT public.claim_scansafe_push("+str(p)+",'"+ACTOR[1]+"')",False)
    assert r.returncode and "40001" in r.stderr,r.stderr
    record("FCM accepted receipt is recorded once; no second claim",{"status":"provider_accepted"})
    n=notice("Fixture opt-out notice","evacuees")
    p2=int(scalar("SELECT push_id FROM scansafe_private.push_outbox WHERE notification_id="+n))
    assert rpc("SELECT public.stage_set_scansafe_push_preference(null,false,false)",2)["enabled"] is False
    assert scalar("SELECT status FROM scansafe_private.push_outbox WHERE push_id="+str(p2))=="cancelled"
    notice("Fixture after opt-out","all")
    assert scalar("SELECT count(*) FROM scansafe_private.push_outbox")=="2"
    record("opt-out cancels pending push jobs and prevents new ones",{"queued":0,"cancelled":1})
    sms_pref=rpc("SELECT public.set_scansafe_sms_preference(true,true)",2)
    assert sms_pref["enabled"],sms_pref
    n=notice("Registration Approved",recipient=ACTOR[2])
    sms=int(scalar("SELECT sms_id FROM scansafe_private.sms_outbox WHERE notification_id="+n))
    claim=json.loads(scalar("SET ROLE service_role; SELECT public.claim_scansafe_textbee("+str(sms)+",'"+ACTOR[1]+"')"))
    assert claim["status"]=="processing" and claim["number"]=="09000000000",claim
    result=json.loads(scalar("SET ROLE service_role; SELECT public.finish_scansafe_textbee("+str(sms)+",'"+claim["claim_token"]+"','provider_queued','0123456789abcdef01234567')"))
    assert result["status"]=="provider_queued"
    assert scalar("SELECT delivery_provider FROM scansafe_private.sms_outbox WHERE sms_id="+str(sms))=="textbee"
    record("existing consent and SMS claim reused for TextBee batch receipt",{"status":"provider_queued"})


    run(base+["-f",str(HERE/"phase12-sms-automation-candidate.sql")],timeout=60)
    # Start with fresh pending fixture. Original approval and legacy TextBee receipt were verified above.
    query("UPDATE public.evacuees SET approval_status='pending',registered_at=now() WHERE auth_user_id='"+ACTOR[2]+"'")
    rpc("SELECT public.set_scansafe_sms_preference(false,false)",2)
    rpc("SELECT public.set_scansafe_sms_preference(true,true)",2)
    welcome=scalar("SELECT sms_id FROM scansafe_private.sms_outbox WHERE kind='registration'")
    assert welcome.isdigit(),welcome
    assert scalar("SELECT count(*) FROM scansafe_private.sms_registration_receipts")=="1"
    rejected("SELECT public.stage_claim_next_scansafe_textbee('"+ACTOR[1]+"')","42501",actor=2)
    rejected("SELECT public.stage_claim_next_scansafe_textbee('"+ACTOR[1]+"')","42501",actor=1)
    record("recent pending registration opt-in creates one welcome job; clients cannot claim",{})
    # Existing urgent publication recipients enqueue only consented evacuee accounts.
    urgent=scalar("INSERT INTO public.notifications(title,message,notification_level,audience,category) VALUES('Fixture alert','Synthetic only','urgent','evacuees','emergency') RETURNING notification_id")
    query("INSERT INTO scansafe_private.announcement_publications(notification_id,requires_ack) VALUES("+urgent+",true); INSERT INTO scansafe_private.announcement_recipients(notification_id,user_id) VALUES("+urgent+",'"+ACTOR[2]+"')")
    claim=json.loads(scalar("SET ROLE service_role; SELECT public.stage_claim_next_scansafe_textbee('"+ACTOR[1]+"')"))
    assert claim["sms_id"]!=int(welcome) and claim["status"]=="processing" and "urgent shelter advisory" in claim["message"],claim
    result=json.loads(scalar("SET ROLE service_role; SELECT public.finish_scansafe_textbee("+str(claim["sms_id"])+",'"+claim["claim_token"]+"','provider_queued','0123456789abcdef01234567')"))
    assert result["status"]=="provider_queued"
    record("urgent announcement takes precedence over registration; provider acceptance recorded",{})
    claim=json.loads(scalar("SET ROLE service_role; SELECT public.stage_claim_next_scansafe_textbee('"+ACTOR[1]+"')"))
    assert claim["sms_id"]==int(welcome) and "registration was received" in claim["message"],claim
    result=json.loads(scalar("SET ROLE service_role; SELECT public.finish_scansafe_textbee("+welcome+",'"+claim["claim_token"]+"','uncertain',null)"))
    assert result["status"]=="uncertain"
    assert json.loads(scalar("SET ROLE service_role; SELECT public.stage_claim_next_scansafe_textbee('"+ACTOR[1]+"')"))["status"]=="empty"
    record("ambiguous delivery never reclaimed or resent",{})
    rpc("SELECT public.set_scansafe_sms_preference(false,false)",2)
    rpc("SELECT public.set_scansafe_sms_preference(true,true)",2)
    assert scalar("SELECT count(*) FROM scansafe_private.sms_outbox WHERE kind='registration'")=="1"
    record("repeated opt-in does not duplicate registration confirmation",{})
    query("UPDATE public.evacuees SET approval_status='rejected' WHERE auth_user_id='"+ACTOR[2]+"'")
    corr=notice("Registration Needs Correction",recipient=ACTOR[2])
    assert scalar("SELECT kind FROM scansafe_private.sms_outbox WHERE notification_id="+corr)=="correction"
    query("UPDATE public.evacuees SET approval_status='pending' WHERE auth_user_id='"+ACTOR[2]+"'")
    claim=json.loads(scalar("SET ROLE service_role; SELECT public.stage_claim_next_scansafe_textbee('"+ACTOR[1]+"')"))
    assert claim["status"]=="cancelled",claim
    record("outdated correction cancelled before provider contact",{})



    run(base+["-f",str(HERE/"phase12-sms-preview-only-candidate.sql")],timeout=60)
    preview="SELECT public.stage_preview_scansafe_sms_broadcast('registered')"
    before=scalar("SELECT count(*) FROM public.notifications")+"/"+scalar("SELECT count(*) FROM scansafe_private.sms_outbox")
    assert rpc(preview)["eligible_numbers"]==1
    assert rpc("SELECT public.stage_preview_scansafe_sms_broadcast('approved')")["eligible_numbers"]==0
    rejected(preview,"42501",actor=2)
    assert query("SET ROLE anon; "+preview,False).returncode
    rejected("SELECT public.stage_preview_scansafe_sms_broadcast('invalid')","22023")
    assert scalar("SELECT to_regprocedure('public.stage_publish_scansafe_sms_broadcast(uuid,text,text,text,text,text,text,integer)') is null")=="t"
    assert before==scalar("SELECT count(*) FROM public.notifications")+"/"+scalar("SELECT count(*) FROM scansafe_private.sms_outbox")
    record("preview-only counts eligible distinct numbers; denied unauthorized calls; no notifications or jobs created",{})
    run(base+["-f",str(HERE/"phase12-sms-broadcast-candidate.sql")],timeout=60)
    preview="SELECT public.stage_preview_scansafe_sms_broadcast('registered')"
    rejected(preview,"42501",actor=2)
    assert rpc(preview)["eligible_numbers"]==1
    assert rpc("SELECT public.stage_preview_scansafe_sms_broadcast('approved')")["eligible_numbers"]==0
    record("administrator-only preview; approval scope and count",{})
    def publish(token,level="info",scope="registered",sms="'Fixture water distribution at the hall.'",count=1):
        return "SELECT public.stage_publish_scansafe_sms_broadcast('"+token+"','Fixture announcement','Fixture instructions','"+level+"','announcement','"+scope+"',"+sms+","+str(count)+")"
    token="10000000-0000-4000-8000-000000000001"
    rejected(publish(token),"42501",actor=2)
    rejected(publish(token,count=2),"40001")
    assert scalar("SELECT count(*) FROM scansafe_private.sms_broadcasts")=="0"
    r=rpc(publish(token))
    assert r["queued_count"]==1 and rpc(publish(token))==r
    rejected(publish(token,sms="'Changed text'"),"22023")
    record("count change rolls back publication; exact retry idempotent",{})
    d=json.loads(scalar("SET ROLE service_role; SELECT public.stage_claim_next_scansafe_textbee('"+ACTOR[1]+"')"))
    assert d["message"]=="ScanSafe: Fixture water distribution at the hall.",d
    query("SET ROLE service_role; SELECT public.finish_scansafe_textbee("+str(d["sms_id"])+",'"+d["claim_token"]+"','provider_queued','0123456789abcdef01234567')")
    record("actual reviewed SMS content from server-owned publication",{})
    rejected(publish("10000000-0000-4000-8000-000000000002",level="urgent",sms="null",count=0),"22023")
    r=rpc(publish("10000000-0000-4000-8000-000000000003",level="urgent"))
    assert r["queued_count"]==1
    assert scalar("SELECT count(*) FROM scansafe_private.sms_outbox WHERE notification_id="+str(r["notification_id"]))=="1"
    d=json.loads(scalar("SET ROLE service_role; SELECT public.stage_claim_next_scansafe_textbee('"+ACTOR[1]+"')"))
    assert d["message"]=="ScanSafe: Fixture water distribution at the hall.",d
    query("SET ROLE service_role; SELECT public.finish_scansafe_textbee("+str(d["sms_id"])+",'"+d["claim_token"]+"','provider_queued','0123456789abcdef01234567')")
    record("urgent publication uses original acknowledgment and no duplicate queue",{})
    r=rpc(publish("10000000-0000-4000-8000-000000000004",sms="null",count=0))
    assert r["queued_count"]==0
    assert scalar("SELECT count(*) FROM scansafe_private.sms_outbox WHERE notification_id="+str(r["notification_id"]))=="0"
    record("general announcement supports in-app only",{})
    r=rpc(publish("10000000-0000-4000-8000-000000000005"))
    rpc("SELECT public.set_scansafe_sms_preference(false,false)",2)
    assert scalar("SELECT status FROM scansafe_private.sms_outbox WHERE notification_id="+str(r["notification_id"]))=="cancelled"
    record("withdrawn consent cancels queued broadcast",{})


    (HERE/"phase13-mobile-scanner-results.json").write_text(json.dumps({"scope":"application schema-only catalog replica with local auth/storage stubs; no cloud services or real data","results":results},indent=2)+"\n",encoding="utf-8")
    print("PASSED="+str(len(results)),flush=True)
finally:
    stopped=True
    if started:
        p=run([exe("pg_ctl"),"-D",str(data),"-w","-m","fast","stop"],timeout=60,check=False)
        stopped=p.returncode==0
    if stopped:
        shutil.rmtree(root,ignore_errors=True)
        print("TEMP_CLUSTER_STOPPED_AND_CLEANED="+str(not root.exists()),flush=True)
    else:print("WARNING: temporary cluster cleanup requires manual review: "+str(root),flush=True)
