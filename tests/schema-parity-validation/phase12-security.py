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

    run(base+["-f",str(HERE/"phase11-security-candidate.sql")],timeout=60)
    signatures=["sync_space_status","generate_barcode_after_approval","handle_new_scansafe_auth_user","notify_scansafe_approval","notify_scansafe_assignment","scansafe_auto_unarchive_conversation","scansafe_record_registration_approval","scansafe_record_registration_submission"]
    for name in signatures:
        for role in ("anon","authenticated"):
            assert scalar("SELECT has_function_privilege('"+role+"','public."+name+"()','EXECUTE')")=="f",(name,role)
    assert scalar("SELECT 'search_path=pg_catalog'=ANY(proconfig) FROM pg_proc WHERE oid='public.sync_space_status()'::regprocedure")=="t"
    record("eight trigger-only routines deny direct client execution; fixed search path",{"trigger_routines":8,"client_roles":2})

    # Same real approval path as whole-lifecycle baseline. Fictional two-adult household.

    run(base+["-f",str(HERE/"phase12-security-candidate.sql")],timeout=60)
    assert scalar("select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prosecdef and has_function_privilege('anon',p.oid,'EXECUTE')")=="2"
    assert scalar("select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','scansafe_private') and not exists(select 1 from unnest(coalesce(p.proconfig,array[]::text[])) cfg where cfg like 'search_path=%')")=="0"
    record("anonymous privileged entry points reduced 19 to 2; all application functions fixed search path",{})
    for signature in ("get_my_admin_thread()","get_recent_report_exports(integer)","get_recent_scan_history(integer)","get_scansafe_evacuee_report_rows()","get_scansafe_report_summary()","get_staff_message_contacts()","get_staff_thread(uuid)","log_scansafe_report_export(text,text)","staff_send_scansafe_message(uuid,text)","verify_qr_code(text)"):
        assert scalar("select has_function_privilege('authenticated','public."+signature+"','EXECUTE') and has_function_privilege('service_role','public."+signature+"','EXECUTE') and not has_function_privilege('anon','public."+signature+"','EXECUTE')")=="t"
    record("ten restricted RPCs retain authenticated and service access",{})
    for call in ("public.get_my_admin_thread()","public.get_recent_report_exports(5)","public.get_recent_scan_history(5)","public.get_scansafe_evacuee_report_rows()","public.get_scansafe_report_summary()","public.get_staff_message_contacts()","public.get_staff_thread('"+ACTOR[2]+"')","public.log_scansafe_report_export('fixture','csv')","public.staff_send_scansafe_message('"+ACTOR[2]+"','Fixture only')","public.verify_qr_code('fixture')"):
        p=query("SET ROLE anon; SELECT "+call,False)
        assert p.returncode and "42501" in p.stderr,p.stderr
    record("all ten anonymous RPC calls actually denied in disposable replica",{})
    assert scalar("select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','scansafe_private') and c.relkind='r' and not c.relrowsecurity")=="0"
    assert scalar("select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='scansafe_private' and c.relkind='r' and (has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE'))")=="0"
    record("RLS and private table grants remain intact",{})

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
    for f in (HERE/"split-native-candidate.sql",HERE.parent/"unified-lifecycle-validation"/"api-adapter.sql",HERE.parent/"unified-lifecycle-validation"/"mixed-compatibility.sql",HERE/"native-read-compatibility.sql",HERE/"native-ui-api.sql",HERE/"native-closure-compatibility.sql",HERE/"native-needs-candidate.sql",HERE/"native-fulfillment-candidate.sql",HERE/"native-household-needs-candidate.sql"):
        out=run(base+["-f",str(f)],timeout=60,check=False)
        if out.returncode:raise RuntimeError(f.name+": "+out.stderr[-3500:])
        print("CANDIDATE_LOADED="+f.name,flush=True)
    barcode=scalar("SELECT barcode_value FROM public.barcodes WHERE evacuee_id=1 AND status='active'")
    proposal=json.loads(staff("SELECT scansafe_private.split_proposal_packet(1)"))
    assert len(proposal["members"])==2 and len(proposal["spaces"])==2,proposal
    people=[m["person_id"] for m in proposal["members"]]
    placements=json.dumps([{"person_id":x,"space_id":i+1} for i,x in enumerate(people)])
    call="SELECT public.stage_reserve_reviewed(1,'"+proposal["review_token"]+"','"+placements+"'::jsonb,'Synthetic reviewed plan',true)"
    rejected(call.replace(proposal["review_token"],"invalid"),"40001",owner=True)
    receipt=rpc(call)
    assert receipt["reservation_id"]==1 and receipt["revision"]==1 and all(m["full_name"] and not m["arrived_before"] for m in receipt["members"]),receipt
    snap=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert snap["consistent"] and snap["split_reserved"]==2 and snap["households"]==1,snap
    record("native reviewed split reserves two rooms under real UUID identities",{"split_slots":2,"households":1})


    need_token="00000000-0000-4000-8000-000000001001"
    need_items=json.dumps([{"category":"other","item_name":"Fixture blanket request","quantity":1,"unit":"piece"}])
    def need_call(person,token=need_token):
        return "SELECT public.submit_scansafe_need_request_v2('"+need_items+"'::jsonb,'Synthetic request','normal','"+token+"'::uuid,'member','"+person+"'::uuid)"
    request=rpc(need_call(people[0]),2)
    assert request["split_reservation_id"]==1 and request["assignment_id"] is None and request["space_id"]==1,request
    again=rpc(need_call(people[0]),2)
    assert again["request_id"]==request["request_id"]
    rejected(need_call("00000000-0000-4000-8000-000000009999","00000000-0000-4000-8000-000000001002"),"42501",actor=2)
    assert scalar("SELECT count(*) FROM public.need_requests")== "1"
    record("split member needs request uses actual placement, retry and foreign recipient checks",{"requests":1,"space_id":1,"split_reservation_id":1})
    rejected("SELECT public.update_scansafe_need_request("+str(request["request_id"])+",'unavailable','Synthetic test resolution',"+str(request["version"])+")","42501")
    record("existing personnel guard prevents unassigned status mutation",{"status":"pending"})

    # Test the real stock receipt and handover RPCs against a separate tracked water request.
    water_items=json.dumps([{"category":"water","item_name":"Fixture Water","quantity":3,"unit":"bottle"}])
    water=rpc("SELECT public.submit_scansafe_need_request_v2('"+water_items+"'::jsonb,'Fixture handover','normal','00000000-0000-4000-8000-000000001003'::uuid,'member','"+people[1]+"'::uuid)",2)
    wid=water["request_id"]; item=water["items"][0]["item_id"]
    assert water["space_id"]==2 and water["assignment_id"] is None
    water=rpc("SELECT public.assign_scansafe_need_staff("+str(wid)+","+str(water["version"])+",'"+ACTOR[1]+"'::uuid,'Fixture assigned personnel')")
    def progress(d,status):
        return rpc("SELECT public.update_scansafe_need_request("+str(wid)+",'"+status+"','Fixture status',"+str(d["version"])+")")
    water=progress(water,"preparing")
    water=progress(water,"ready_for_pickup")
    def handover(d,qty,confirmed=True):
        return "SELECT public.record_scansafe_need_fulfillment("+str(wid)+","+str(d["version"])+","+str(item)+","+str(qty)+",'Fixture confirmed handover',"+str(confirmed).lower()+")"
    rejected(handover(water,1,False),"22023")
    rejected(handover(water,1),"22023")
    assert scalar("SELECT count(*) FROM scansafe_private.need_item_fulfillments")=="0"
    record("handover confirmation and exact stock match required",{"fulfillments":0})
    stock=rpc("SELECT public.create_scansafe_relief_stock(1,'water','Fixture Water','bottle',1)")
    sid=stock["stock_id"]
    stock=rpc("SELECT public.move_scansafe_relief_stock("+str(sid)+",1,2,'receipt','Fixture initial receipt')")
    assert stock["quantity"]==2
    a,b=race(handover(water,1),handover(water,1),1,1)
    assert a["code"]==0,a
    record("concurrent same-request handover prevents duplicate deduction",{"sqlstate":reject(b,["40001"])},lock=True)
    first_delivery=json.loads(staff("SELECT public.scansafe_need_request_json("+str(wid)+")"))
    assert first_delivery["status"]=="ready_for_pickup" and first_delivery["items"][0]["fulfilled_quantity"]==1
    assert float(scalar("SELECT quantity FROM scansafe_private.relief_stock WHERE stock_id="+str(sid)))==1
    rejected(handover(water,1),"40001")
    rejected(handover(first_delivery,2),"22023")
    assert scalar("SELECT count(*) FROM scansafe_private.need_item_fulfillments")=="1" and float(scalar("SELECT quantity FROM scansafe_private.relief_stock WHERE stock_id="+str(sid)))==1
    record("partial handover deducts once; stale and insufficient stock rejected",{"stock":1,"fulfilled":1})
    stock=rpc("SELECT public.move_scansafe_relief_stock("+str(sid)+",3,2,'receipt','Fixture replenishment')")
    assert stock["quantity"]==3
    completed=rpc(handover(first_delivery,2))
    assert completed["status"]=="provided" and completed["items"][0]["fulfilled_quantity"]==3,completed
    assert float(scalar("SELECT quantity FROM scansafe_private.relief_stock WHERE stock_id="+str(sid)))==1
    assert scalar("SELECT count(*) FROM scansafe_private.relief_stock_movements WHERE movement_type='fulfillment'")=="2"
    assert float(scalar("SELECT sum(quantity_delta) FROM scansafe_private.relief_stock_movements WHERE movement_type='fulfillment'"))==-3
    record("complete split request handover reconciles stock movements",{"stock":1,"fulfilled":3,"handover_movements":2})
    # Two distinct requests race for the last unit; the stock row must serialize deductions.
    def competing_need(person,token):
        items=json.dumps([{"category":"water","item_name":"Fixture Water","quantity":1,"unit":"bottle"}])
        d=rpc("SELECT public.submit_scansafe_need_request_v2('"+items+"'::jsonb,'Fixture competing request','normal','"+token+"'::uuid,'member','"+person+"'::uuid)",2)
        rid=d["request_id"]
        d=rpc("SELECT public.assign_scansafe_need_staff("+str(rid)+","+str(d["version"])+",'"+ACTOR[1]+"'::uuid,'Fixture staff')")
        for status in ("preparing","ready_for_pickup"):
            d=rpc("SELECT public.update_scansafe_need_request("+str(rid)+",'"+status+"','Fixture status',"+str(d["version"])+")")
        return d
    x=competing_need(people[0],"00000000-0000-4000-8000-000000001011")
    y=competing_need(people[1],"00000000-0000-4000-8000-000000001012")
    def last_unit(d):
        return "SELECT public.record_scansafe_need_fulfillment("+str(d["request_id"])+","+str(d["version"])+","+str(d["items"][0]["item_id"])+",1,'Fixture last unit',true)"
    a,b=race(last_unit(x),last_unit(y),1,1)
    assert a["code"]==0,a
    reject(b,["22023","40001"])
    assert float(scalar("SELECT quantity FROM scansafe_private.relief_stock WHERE stock_id="+str(sid)))==0
    assert scalar("SELECT count(*) FROM scansafe_private.need_item_fulfillments WHERE request_id in ("+str(x["request_id"])+","+str(y["request_id"])+")")=="1"
    # Resolve remaining request explicitly to avoid altering operation closure fixture.
    remaining=json.loads(staff("SELECT public.scansafe_need_request_json("+str(y["request_id"])+")"))
    rpc("SELECT public.update_scansafe_need_request("+str(y["request_id"])+",'unavailable','Fixture last unit exhausted',"+str(remaining["version"])+")")
    record("distinct assistance requests compete for final stock unit",{"stock":0,"fulfillments":1},lock=True)



    household_items=json.dumps([{"category":"other","item_name":"Fixture shared kit","quantity":1,"unit":"kit"}])
    household_sql="SELECT public.submit_scansafe_need_request_v2('"+household_items+"'::jsonb,'Fixture shared assistance','normal','00000000-0000-4000-8000-000000001004'::uuid,'household',null)"
    household=rpc(household_sql,2)
    assert household["recipient_scope"]=="household" and household["recipient_person_id"] is None and household["split_reservation_id"]==1
    assert str(household["space_id"])==staff("SELECT p.space_id FROM split_stage.placements p WHERE p.reservation_id=1 AND p.person_id=split_stage.need_representative(1)")
    assert rpc(household_sql,2)["request_id"]==household["request_id"]
    hid=household["request_id"]; hi=household["items"][0]["item_id"]
    household=rpc("SELECT public.assign_scansafe_need_staff("+str(hid)+","+str(household["version"])+",'"+ACTOR[1]+"'::uuid,'Fixture personnel')")
    for status in ("preparing","ready_for_pickup"):
        household=rpc("SELECT public.update_scansafe_need_request("+str(hid)+",'"+status+"','Fixture status',"+str(household["version"])+")")
    record("household-wide split assistance uses verified representative coordination room",{"scope":"household","space_id":household["space_id"]})

    preview=rpc("SELECT public.preview_close_scansafe_operation(1)")
    assert preview["summary"]["groups"]==1 and preview["summary"]["people"]==2 and preview["summary"]["discrepancies"]==0,preview
    def close_sql(p):
        return "SELECT public.close_scansafe_operation(1,'"+p["revision"]+"','CLOSE','Synthetic closure validation',false)"
    rejected(close_sql(preview),"22023")
    assert scalar("SELECT status FROM public.scansafe_operations WHERE operation_id=1")=="active"
    record("actual closure preview includes split household; premature closure rejected",{"groups":1,"people":2,"discrepancies":0})


    # Create a second fictional household using the same reviewed approval path.
    other="00000000-0000-4000-8000-000000000003"
    query("INSERT INTO auth.users(id,email) VALUES('"+other+"','other-fixture@example.invalid'); INSERT INTO public.profiles(id,full_name,role) VALUES('"+other+"','Fixture Other','evacuee')")
    query("SET fixture.actor='"+other+"'; INSERT INTO public.evacuee_groups(group_name,group_size) VALUES('Fixture household two',2); INSERT INTO public.evacuees(auth_user_id,group_id,full_name,age,gender,group_size,address,barangay,city,valid_id_type,valid_id_number,contact_number,email) VALUES('"+other+"',2,'Fixture Other',36,'Female',2,'Fixture address','Abangan Norte','Marilao','Barangay ID','FIXTURE-2','09000000002','other-fixture@example.invalid')")
    query("INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact,submitted_by) VALUES(2,2,1,2,'09000000002','"+other+"'); INSERT INTO scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship) VALUES(2,1,'Fixture Other','1990-01-01','Female','Representative'),(2,2,'Fixture Relative','1991-01-01','Male','Spouse'); INSERT INTO storage.objects(bucket_id,name,owner) VALUES('scansafe-account-media','fixture/other.png','"+other+"'); INSERT INTO public.scansafe_account_media(owner_id,kind,evacuee_id,object_path,content_type,byte_size) VALUES('"+other+"','valid-id',2,'fixture/other.png','image/png',1)")
    other_review=rpc("SELECT public.get_scansafe_registration_verification(2)")
    other_approved=rpc("SELECT public.decide_scansafe_registration_v3(2,'"+other_review["review_token"]+"','approve','{\"identity\":true,\"address\":true,\"household\":true,\"assistance\":true}'::jsonb,ARRAY[]::text[],'')")
    assert other_approved["approved"]
    query("UPDATE public.accommodation_spaces SET capacity=3 WHERE space_id=1")
    other_assignment=rpc("SELECT public.assign_group_gbeaa(2)")
    assert other_assignment["assigned"],other_assignment
    shared=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert shared["consistent"] and shared["split_reserved"]==2 and shared["whole_reserved"]==2 and shared["households"]==2 and shared["spaces"][0]["reserved_slots"]==3,shared
    record("ordinary household shares space with split placement",{"whole_slots":2,"split_slots":2,"shared_room_slots":3})
    other_depart=rpc("SELECT public.get_scansafe_release_review(2)")
    other_released=rpc("SELECT public.release_scansafe_reviewed(2,"+str(other_depart["assignment_id"])+","+str(other_depart["operation_id"])+",'Synthetic departure')")
    assert other_released["released"]
    shared=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert shared["consistent"] and shared["split_reserved"]==2 and shared["whole_reserved"]==0 and shared["spaces"][0]["reserved_slots"]==1,shared
    record("ordinary release retains split slots in shared room",{"split_slots":2,"shared_room_slots":1})

    legacy=rpc("SELECT public.lookup_scansafe_household_attendance('"+barcode+"')")
    assert legacy["mode"]=="blocked",legacy
    record("legacy scanner fails closed for managed split household",{"mode":"blocked"})
    scan=rpc("SELECT public.stage_lookup_managed_barcode('"+barcode+"')")
    assert scan["revision"]==1 and len(scan["members"])==2
    def attendance(packet,selected,action):
        return "SELECT public.stage_record_managed_attendance('"+barcode+"',1,"+str(packet["revision"])+",ARRAY["+",".join("'"+x+"'::uuid" for x in selected)+"],'"+action+"','Synthetic test event')"
    first=rpc(attendance(scan,people[:1],"arrival"))
    assert first["confirmed"] and first["recorded_count"]==1
    assert scalar("SELECT count(*) FROM scansafe_private.member_visits WHERE split_reservation_id=1 AND assignment_id IS NULL AND departed_at IS NULL")=="1"
    rejected(attendance(scan,people[1:],"arrival"),"40001")
    summary=rpc("SELECT public.get_scansafe_attendance_capacity()")
    assert summary["reserved_capacity"]==2 and summary["confirmed_present"]==1 and summary["unknown_reserved_slots"]==0 and all(not x["reservation_mismatch"] for x in summary["spaces"]),summary
    record("existing attendance capacity RPC reflects split reservations and native presence",{"reserved":2,"present":1,"unknown":0})
    record("native visit trigger records selected arrival; stale review rejected",{"native_open_visits":1})
    second=rpc(attendance(first,people[1:],"arrival"))
    assert second["confirmed"] and scalar("SELECT count(*) FROM scansafe_private.member_visits WHERE departed_at IS NULL")=="2"
    assert scalar("SELECT count(*) FROM public.scansafe_operation_stays WHERE checked_in_at IS NOT NULL")=="1"
    record("native check-in guard confirms only after both arrivals",{"native_open_visits":2})
    rejected("SELECT split_stage.release(1,3,'Synthetic departure')","22023",owner=True)
    owner=rpc("SELECT public.stage_get_my_managed_reservation()",2)
    assert owner["reservation"]["group_id"]==1 and len(owner["reservation"]["members"])==2
    rejected("SELECT public.stage_get_managed_report()","42501",actor=2)
    record("owner-only portal and staff report permissions",{"owner_members":2})
    departed=rpc(attendance(second,people[:1],"departure"))
    reentered=rpc(attendance(departed,people[:1],"reentry"))
    assert reentered["revision"]==5 and scalar("SELECT count(*) FROM scansafe_private.member_visits")=="3"
    record("native departure and reentry retain all visits",{"native_visits":3,"present":2})
    query("UPDATE public.accommodation_spaces SET status='available' WHERE space_id=3")
    a,b=race("SELECT public.stage_reunify_reviewed(1,5,3,2,0,'Synthetic reviewed reunion',true)","SELECT public.stage_reunify_reviewed(1,5,3,2,0,'Synthetic reviewed reunion',true)",1,1)
    assert a["code"]==0,a
    record("native concurrent reunion duplicate rejected",{"sqlstate":reject(b,["40001"])},lock=True)
    reunited=rpc("SELECT public.stage_lookup_managed_barcode('"+barcode+"')")
    assert reunited["status"]=="reunified" and all(m["space_id"]==3 and m["present"] for m in reunited["members"]),reunited
    snap=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert snap["consistent"] and snap["whole_reserved"]==2 and snap["split_reserved"]==0
    summary=rpc("SELECT public.get_scansafe_attendance_capacity()")
    assert summary["reserved_capacity"]==2 and summary["confirmed_present"]==2 and all(not x["reservation_mismatch"] for x in summary["spaces"]),summary
    legacy=rpc("SELECT public.lookup_scansafe_household_attendance('"+barcode+"')")
    assert legacy["mode"]=="blocked",legacy
    record("existing capacity RPC and legacy scanner remain consistent after reunion",{"reserved":2,"present":2,"legacy_mode":"blocked"})
    record("reunion preserves native open visits and moves canonical reservation",{"whole_slots":2,"present":2})

    rejected("SELECT public.record_scansafe_need_fulfillment("+str(hid)+","+str(household["version"])+","+str(hi)+",1,'Fixture old location',true)","40001")
    assert scalar("SELECT count(*) FROM scansafe_private.need_item_fulfillments WHERE request_id="+str(hid))=="0"
    reviewed=rpc("SELECT public.update_scansafe_need_request("+str(hid)+",'unavailable','Original placement changed; coordinate replacement with household',"+str(household["version"])+")")
    assert reviewed["status"]=="unavailable"
    record("stale household assistance blocked after reunion and explicitly resolved",{"status":"unavailable","handover_count":0})

    final=rpc(attendance(reunited,people,"departure"))
    assert final["revision"]==7
    receipt=rpc("SELECT public.stage_release_reviewed(1,7,'Synthetic final release')")
    assert receipt["released"] and receipt["revision"]==8 and receipt["reserved_slots"]==0,receipt
    snap=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert snap["consistent"] and snap["reserved_slots"]==0 and scalar("SELECT count(*) FROM scansafe_private.member_visits")=="3" and scalar("SELECT count(*) FROM scansafe_private.member_visits WHERE departed_at IS NULL")=="0"
    record("native history retained after final release",{"historical_visits":3,"reserved_slots":0,"present":0})



    cooldown=rpc("SELECT public.lookup_scansafe_household_attendance('"+barcode+"')")
    assert cooldown.get("readmission_ready") is False,cooldown
    rejected("SELECT public.readmit_scansafe_verified_household('"+barcode+"','"+cooldown["review_token"]+"')","Readmission not eligible")
    record("actual verified readmission rejects request during cooldown",{"readmission_ready":False,"historical_visits":3})


    # Historical timestamps in this disposable synthetic fixture only.
    query("UPDATE scansafe_private.member_visits SET admission_started_at=admission_started_at-interval '13 hours',arrived_at=arrived_at-interval '13 hours',departed_at=departed_at-interval '13 hours' WHERE split_reservation_id=1")
    query("UPDATE public.scansafe_operation_stays SET admitted_at=admitted_at-interval '13 hours',checked_in_at=checked_in_at-interval '13 hours',released_at=released_at-interval '13 hours' WHERE group_id=1")
    eligible=rpc("SELECT public.lookup_scansafe_household_attendance('"+barcode+"')")
    assert eligible["readmission_ready"] is True,eligible
    reopened=rpc("SELECT public.readmit_scansafe_verified_household('"+barcode+"','"+eligible["review_token"]+"')")
    assert reopened["readmission_confirmed"] and scalar("SELECT count(*) FROM scansafe_private.member_visits WHERE split_reservation_id=1")=="3",reopened
    assert scalar("SELECT count(*) FROM scansafe_private.member_arrivals WHERE stay_id=(SELECT stay_id FROM public.scansafe_operation_stays WHERE group_id=1)")=="0"
    record("eligible verified readmission preserves visits and resets current attendance",{"historical_visits":3,"current_arrivals":0})
    new_assignment=rpc("SELECT public.assign_group_gbeaa(1)")
    assert new_assignment["assigned"],new_assignment
    reopened_snapshot=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert reopened_snapshot["consistent"] and reopened_snapshot["whole_reserved"]==2 and reopened_snapshot["split_reserved"]==0,reopened_snapshot
    review=rpc("SELECT public.get_scansafe_release_review(1)")
    final_released=rpc("SELECT public.release_scansafe_reviewed(1,"+str(review["assignment_id"])+","+str(review["operation_id"])+",'Fixture departure after readmission')")
    assert final_released["released"],final_released
    record("readmitted household receives original whole GBEAA reservation and releases normally",{"whole_slots_before_release":2,"split_slots":0})

    rejected(close_sql(preview),"40001")
    record("old closure revision rejected after lifecycle changes",{"sqlstate":"40001"})
    current_preview=rpc("SELECT public.preview_close_scansafe_operation(1)")
    assert current_preview["summary"]["groups"]==0 and current_preview["summary"]["people"]==0,current_preview
    closed=rpc(close_sql(current_preview).replace(",false)",",true)"))
    assert closed["status"]=="closed" and scalar("SELECT count(*) FROM public.need_requests WHERE status='cancelled'")=="1",closed
    snap=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert snap["consistent"] and snap["reserved_slots"]==0 and snap["active_operation_count"]==0,snap
    record("actual operation closes after managed release",{"status":"closed","reserved_slots":0})

    (HERE/"phase12-security-results.json").write_text(json.dumps({"scope":"application schema-only catalog replica with local auth/storage stubs; no cloud services or real data","results":results},indent=2)+"\n",encoding="utf-8")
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
