"""Run selected ScanSafe allocation functions against a disposable local PostgreSQL cluster.

The fixture includes verbatim deployed function definitions, minimal synthetic tables,
and stubbed identity/roster/audit helpers. Not a complete Supabase/RLS integration test.
Never connects to an existing database, and never reads application environment files.
"""
import argparse, json, os, pathlib, secrets, shutil, socket, subprocess, tempfile, time, sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parents[1]/'optimizer'))
from ilp import solve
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

    # All fixture rows are fictional and confined to this disposable cluster.
    def as_actor(sql,actor=1,role="authenticated",check=True):
        return query("SET ROLE "+role+"; SET fixture.actor='"+ACTOR[actor]+"'; "+sql,check)
    def rpc(sql,actor=1):
        return json.loads(as_actor(sql,actor).stdout.strip())
    def reject_sql(sql,code,actor=1):
        r=as_actor(sql,actor,check=False)
        assert r.returncode and code in r.stderr,r.stderr
    query("SET fixture.actor='"+ACTOR[2]+"'; INSERT INTO public.evacuee_groups(group_name,group_size) VALUES('Synthetic household',2); INSERT INTO public.evacuees(auth_user_id,group_id,full_name,age,gender,group_size,address,barangay,city,valid_id_type,valid_id_number,contact_number,email) VALUES('"+ACTOR[2]+"',1,'Synthetic Resident',35,'Female',2,'Fictional test address','Abangan Norte','Marilao','Barangay ID','FIXTURE ONLY','09000000000','synthetic-resident@example.invalid')")
    query("INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact,submitted_by) VALUES(1,1,1,2,'09000000000','"+ACTOR[2]+"'); INSERT INTO scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship) VALUES(1,1,'Synthetic Resident','1991-01-01','Female','Representative'),(1,2,'Synthetic Relative','1990-01-01','Male','Spouse'); INSERT INTO storage.objects(bucket_id,name,owner) VALUES('scansafe-account-media','fixture/valid-id.png','"+ACTOR[2]+"'); INSERT INTO public.scansafe_account_media(owner_id,kind,evacuee_id,object_path,content_type,byte_size) VALUES('"+ACTOR[2]+"','valid-id',1,'fixture/valid-id.png','image/png',1)")
    query("SET fixture.actor='"+ACTOR[1]+"'; INSERT INTO public.scansafe_operations(name,opened_by) VALUES('Synthetic operation','"+ACTOR[1]+"'); INSERT INTO public.shelters(shelter_name,location,total_capacity) VALUES('Synthetic shelter','Fixture only',5); INSERT INTO public.accommodation_spaces(shelter_id,space_code,space_name,space_type,capacity,accessible) VALUES(1,'S1','Synthetic room','hallway',5,true)")
    approval=rpc("SELECT public.get_scansafe_registration_verification(1)")
    assert approval["roster_ready"] and approval["id_ready"],approval
    approved=rpc("SELECT public.decide_scansafe_registration_v3(1,'"+approval["review_token"]+"','approve','{\"identity\":true,\"address\":true,\"household\":true,\"assistance\":true}'::jsonb,ARRAY[]::text[],'')")
    assert approved["approved"] is True and scalar("SELECT count(*) FROM scansafe_private.verified_household_members")=="2",approved
    record("actual registration review issues two verified identities",{"verified_members":2,"approved":True})
    barcode=scalar("SELECT barcode_value FROM public.barcodes WHERE evacuee_id=1 AND status='active'")
    assert barcode and scalar("SELECT count(*) FROM public.barcodes WHERE evacuee_id=1 AND status='active'")=="1"
    # Apply candidate only to disposable reconstructed schema.
    run(base+["-f",str(HERE/"phase14d-ilp-candidate.sql")],timeout=60)
    scan=rpc("SELECT public.lookup_scansafe_household_attendance('"+barcode+"')")
    assert scan["mode"]=="members" and scan["reserved_capacity"]==0
    people=[m["person_id"] for m in scan["members"]]
    def attendance(packet,selected,action):
        return "SELECT public.record_scansafe_household_attendance('"+barcode+"','"+packet["review_token"]+"',ARRAY["+",".join("'"+x+"'::uuid" for x in selected)+"],'"+action+"','Synthetic test event')"
    def args_for(packet,selected):
        return "'"+barcode+"','"+packet["review_token"]+"',ARRAY["+",".join("'"+x+"'::uuid" for x in selected)+"]"
    def trusted(sql,actor=1,check=True):
        return query("SET fixture.actor='"+ACTOR[actor]+"'; "+sql,check)
    def call_snapshot(packet,selected):
        return "SELECT scansafe_private.ilp_arrival_snapshot("+args_for(packet,selected)+")"
    def commit(packet,selected,revision,space):
        return "SELECT scansafe_private.ilp_commit_arrival("+args_for(packet,selected)+",'"+revision+"',"+str(space)+",'14C.2')"
    sql=call_snapshot(scan,people[:1])
    for role,actor in (("anon",1),("authenticated",1),("authenticated",2),("service_role",1)):
        r=as_actor(sql,actor,role,False)
        assert r.returncode and "42501" in r.stderr,r.stderr
    record("private optimizer snapshot denied to all API roles",{"denied":4})
    r=trusted(sql,2,False)
    assert r.returncode and "42501" in r.stderr,r.stderr
    record("trusted invoker still requires staff identity",{"sqlstate":"42501"})
    snap=json.loads(trusted(sql).stdout)
    assert snap["households"]==[{"id":"1","size":2,"arrivals":1,"accessible":False,"eligible":True,"reserved":0}],snap
    plan=solve(snap,3000)
    assert plan["status"]=="OPTIMAL" and plan["placements"]==[{"household":"1","space":"1"}],plan
    record("actual ILP solves minimal authoritative snapshot",{"reserved_demand":2,"actual_arrivals":1,"space":1})
    r=trusted(commit(scan,people[:1],snap["revision"],999),check=False)
    assert r.returncode and "22023" in r.stderr,r.stderr
    assert scalar("SELECT count(*) FROM public.accommodation_assignments")== "0"
    record("tampered destination rejected",{"sqlstate":"22023"})
    query("UPDATE public.accommodation_spaces SET capacity=6 WHERE space_id=1")
    r=trusted(commit(scan,people[:1],snap["revision"],1),check=False)
    assert r.returncode and "40001" in r.stderr,r.stderr
    assert scalar("SELECT count(*) FROM public.accommodation_assignments")== "0"
    record("changed capacity invalidates optimizer revision",{"sqlstate":"40001"})
    snap=json.loads(trusted(sql).stdout);plan=solve(snap,3000)
    assert plan["status"]=="OPTIMAL"
    # Additional real database security checks before any successful assignment.
    ACTOR[3]="00000000-0000-4000-8000-000000000003"
    ACTOR[4]="00000000-0000-4000-8000-000000000004"
    query("INSERT INTO auth.users(id,email) VALUES ('"+ACTOR[3]+"','synthetic-admin2@example.invalid'),('"+ACTOR[4]+"','synthetic-resident2@example.invalid'); INSERT INTO public.profiles(id,full_name,role) VALUES ('"+ACTOR[3]+"','Synthetic staff 2','admin'),('"+ACTOR[4]+"','Synthetic resident 2','evacuee')")
    def assert_reject(sql,code,actor=1):
        r=trusted(sql,actor,False)
        assert r.returncode and code in r.stderr,r.stderr
    def counts():
        return json.loads(scalar("""SELECT jsonb_build_object('assignments',(select count(*) from public.accommodation_assignments),'reserved',(select coalesce(sum(current_occupancy),0) from public.accommodation_spaces),'stays',(select count(*) from public.scansafe_operation_stays),'visits',(select count(*) from scansafe_private.member_visits),'audit',(select count(*) from public.audit_events),'notifications',(select count(*) from public.notifications),'outbox',(select count(*) from scansafe_private.sms_outbox))"""))
    commit_sql=commit(scan,people[:1],plan["revision"],1)
    for role,actor in (("anon",1),("authenticated",1),("authenticated",2),("service_role",1)):
        r=as_actor(commit_sql,actor,role,False)
        assert r.returncode and "42501" in r.stderr,r.stderr
    assert_reject(commit_sql,"42501",2)
    record("commit denied to API roles and nonstaff trusted actor",{"denied":5})
    assert_reject(commit_sql,"40001",3)
    assert_reject(commit_sql.replace("'14C.2'","'unknown-version'"),"22023")
    assert_reject(call_snapshot(scan,[people[0],people[0]]),"22023")
    assert_reject(call_snapshot(scan,["00000000-0000-4000-8000-000000000099"]),"22023")
    assert_reject(commit(scan,people,plan["revision"],1),"40001")
    record("actor, selected members and solver version bound to plan",{"rejections":5})
    # A suitable but insufficient room returns an explicit unassigned result.
    query("UPDATE public.accommodation_spaces SET capacity=1 WHERE space_id=1")
    no_snap=json.loads(trusted(sql).stdout); no_plan=solve(no_snap,3000)
    assert no_plan["status"]=="OPTIMAL" and no_plan["placements"][0]["space"] is None,no_plan
    before=counts()
    no_result=json.loads(trusted(commit(scan,people[:1],no_plan["revision"],"NULL")).stdout)
    assert no_result["assigned"] is False and no_result["confirmed"] is False and counts()==before,no_result
    record("no whole-space result creates neither reservation nor attendance",{"unchanged":True})
    query("UPDATE public.accommodation_spaces SET capacity=2,accessible=false WHERE space_id=1; UPDATE public.evacuees SET accessibility_required=true WHERE evacuee_id=1")
    access_snap=json.loads(trusted(sql).stdout); access_plan=solve(access_snap,3000)
    assert access_snap["households"][0]["accessible"] is True and access_plan["status"]=="OPTIMAL" and access_plan["placements"][0]["space"] is None,access_plan
    before=counts()
    assert_reject(commit(scan,people[:1],access_plan["revision"],1),"22023")
    assert counts()==before
    record("inaccessible destination rejected for verified accessibility needs",{"sqlstate":"22023","unchanged":True})
    query("UPDATE public.accommodation_spaces SET accessible=true WHERE space_id=1")
    # Force a failure after assignment, audit and notification writes but before attendance.
    snap=json.loads(trusted(sql).stdout);plan=solve(snap,3000)
    assert plan["status"]=="OPTIMAL" and plan["placements"][0]["space"]=="1",plan
    before=counts()
    query("""CREATE FUNCTION scansafe_private.fixture_ilp_fail_arrival() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION USING ERRCODE='P5599',MESSAGE='Synthetic attendance failure'; END $$; CREATE TRIGGER fixture_ilp_fail BEFORE INSERT ON scansafe_private.member_arrivals FOR EACH ROW EXECUTE FUNCTION scansafe_private.fixture_ilp_fail_arrival()""")
    assert_reject(commit(scan,people[:1],plan["revision"],1),"P5599")
    assert counts()==before,(counts(),before)
    query("DROP TRIGGER fixture_ilp_fail ON scansafe_private.member_arrivals; DROP FUNCTION scansafe_private.fixture_ilp_fail_arrival()")
    record("injected attendance failure rolls back reservation, stay, audit and notifications",{"unchanged":True,"sqlstate":"P5599"})
    # Register a distinct synthetic household through the original verified approval path.
    query("SET fixture.actor='"+ACTOR[4]+"'; INSERT INTO public.evacuee_groups(group_name,group_size) VALUES('Synthetic household 2',2); INSERT INTO public.evacuees(auth_user_id,group_id,full_name,age,gender,group_size,address,barangay,city,valid_id_type,valid_id_number,contact_number,email) VALUES('"+ACTOR[4]+"',2,'Synthetic Resident Two',36,'Female',2,'Fictional test address two','Abangan Norte','Marilao','Barangay ID','FIXTURE SECOND','09000000001','synthetic-resident2@example.invalid')")
    query("INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact,submitted_by) VALUES(2,2,1,2,'09000000001','"+ACTOR[4]+"'); INSERT INTO scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship) VALUES(2,1,'Synthetic Resident Two','1990-01-01','Female','Representative'),(2,2,'Synthetic Relative Two','1989-01-01','Male','Spouse'); INSERT INTO storage.objects(bucket_id,name,owner) VALUES('scansafe-account-media','fixture/valid-id2.png','"+ACTOR[4]+"'); INSERT INTO public.scansafe_account_media(owner_id,kind,evacuee_id,object_path,content_type,byte_size) VALUES('"+ACTOR[4]+"','valid-id',2,'fixture/valid-id2.png','image/png',1)")
    ap=rpc("SELECT public.get_scansafe_registration_verification(2)")
    assert ap["roster_ready"] and ap["id_ready"],ap
    ap=rpc("SELECT public.decide_scansafe_registration_v3(2,'"+ap["review_token"]+"','approve','{\"identity\":true,\"address\":true,\"household\":true,\"assistance\":true}'::jsonb,ARRAY[]::text[],'')")
    assert ap["approved"] is True,ap
    code2=scalar("SELECT barcode_value FROM public.barcodes WHERE evacuee_id=2 AND status='active'")
    def second_sql(fn,packet,selected,extra=""):
        return "SELECT scansafe_private."+fn+"('"+code2+"','"+packet["review_token"]+"',ARRAY["+",".join("'"+x+"'::uuid" for x in selected)+"]"+extra+")"
    def second_scan(actor):
        return rpc("SELECT public.lookup_scansafe_household_attendance('"+code2+"')",actor)
    def second_plan(packet,selected,actor):
        snapshot=json.loads(trusted(second_sql("ilp_arrival_snapshot",packet,selected),actor).stdout)
        result=solve(snapshot,3000)
        assert result["status"]=="OPTIMAL",result
        return result
    def second_commit(packet,selected,result):
        dest=result["placements"][0]["space"] or "NULL"
        return second_sql("ilp_commit_arrival",packet,selected,",'"+result["revision"]+"',"+dest+",'14C.2'")
    sc2=second_scan(3);p2=[m["person_id"] for m in sc2["members"]]
    plan2=second_plan(sc2,p2[:1],3)
    snap=json.loads(trusted(sql).stdout);plan=solve(snap,3000)
    assert plan["status"]==plan2["status"]=="OPTIMAL" and plan["placements"][0]["space"]==plan2["placements"][0]["space"]=="1"
    a,b=race(commit(scan,people[:1],plan["revision"],1),second_commit(sc2,p2[:1],plan2),1,3)
    assert a["code"]==0,a
    assert b["code"]!=0 and "40001" in b["err"],b
    first=json.loads(a["out"].splitlines()[0])
    assert first["confirmed"] and first["recorded_count"]==1 and first["algorithm"]=="ILP",first
    assert scalar("SELECT count(*) FROM public.accommodation_assignments WHERE assignment_status='active'")=="1"
    record("distinct households race for last space; one commit and one stale rejection",{"reserved_slots":2,"active_assignments":1},lock=True)
    sc2=second_scan(3);plan2=second_plan(sc2,p2[:1],3)
    assert plan2["placements"][0]["space"] is None,plan2
    before=counts()
    no_result=json.loads(trusted(second_commit(sc2,p2[:1],plan2),3).stdout)
    assert no_result["assigned"] is False and counts()==before
    record("losing household replan safely reports no capacity",{"unchanged":True})
    state=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert state["consistent"] and state["reserved_slots"]==2 and state["households"]==1,state
    assert scalar("SELECT count(*) FROM scansafe_private.member_visits WHERE departed_at IS NULL")=="1"
    record("atomic ILP reservation and actual first member arrival",{"present":1,"reserved_slots":2,"consistent":True})
    r=trusted(commit(scan,people[:1],plan["revision"],1),check=False)
    assert r.returncode and "40001" in r.stderr,r.stderr
    assert scalar("SELECT count(*) FROM public.accommodation_assignments WHERE assignment_status='active'")=="1"
    record("duplicate ILP commit blocked",{"sqlstate":"40001"})
    reject_sql(attendance(scan,people[1:],"arrival"),"40001")
    record("actual scanner rejects stale attendance review",{"sqlstate":"40001"})
    both=rpc(attendance(first,people[1:],"arrival"))
    assert both["confirmed"] and scalar("SELECT count(*) FROM scansafe_private.member_visits WHERE departed_at IS NULL")=="2"
    review=rpc("SELECT public.get_scansafe_release_review(1)")
    release_sql="SELECT public.release_scansafe_reviewed(1,"+str(review["assignment_id"])+","+str(review["operation_id"])+",'Synthetic final departure')"
    reject_sql(release_sql,"22023")
    record("actual release blocks present household members",{"present":2,"reserved_slots":2})
    final=rpc(attendance(both,people,"departure"))
    assert final["confirmed"] and scalar("SELECT count(*) FROM scansafe_private.member_visits WHERE departed_at IS NULL")=="0"
    review=rpc("SELECT public.get_scansafe_release_review(1)")
    released=rpc("SELECT public.release_scansafe_reviewed(1,"+str(review["assignment_id"])+","+str(review["operation_id"])+",'Synthetic final departure')")
    assert released["released"] is True,released
    snap=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert snap["consistent"] and snap["reserved_slots"]==0 and scalar("SELECT count(*) FROM scansafe_private.member_visits")=="2",snap
    record("actual verified household departure and final release preserve visit history",{"reserved_slots":0,"historical_visits":2,"consistent":True})

    # After release, two staff submit independently reviewed plans for the SAME household.
    sc_a=second_scan(1);sc_b=second_scan(3)
    pa=second_plan(sc_a,p2[:1],1);pb=second_plan(sc_b,p2[1:],3)
    assert pa["placements"][0]["space"]==pb["placements"][0]["space"]=="1"
    a,b=race(second_commit(sc_a,p2[:1],pa),second_commit(sc_b,p2[1:],pb),1,3)
    assert a["code"]==0 and b["code"]!=0 and "40001" in b["err"],(a,b)
    state=rpc("SELECT public.get_scansafe_reservation_snapshot()")
    assert state["consistent"] and state["reserved_slots"]==2 and state["households"]==1,state
    assert scalar("SELECT count(*) FROM scansafe_private.member_visits WHERE departed_at IS NULL")=="1"
    assert scalar("SELECT count(*) FROM public.accommodation_assignments WHERE group_id=2 AND assignment_status='active'")=="1"
    record("same household concurrent scans cannot double reserve or infer other arrival",{"active_assignments":1,"present":1,"reserved_slots":2},lock=True)
    assert scalar("SELECT count(*) FROM public.audit_events WHERE event_type='gbeaa_assignment'")=="0"
    record("ILP candidate path never invokes legacy automatic allocation",{"legacy_assignment_events":0})
    (HERE/"phase14d2-ilp-security-results.json").write_text(json.dumps({"scope":"application schema-only catalog replica with local auth/storage stubs; no cloud services or real data","results":results},indent=2)+"\n",encoding="utf-8")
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
