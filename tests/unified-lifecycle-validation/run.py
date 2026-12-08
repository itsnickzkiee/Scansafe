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
def reset(capacities=(5,),sizes=(4,4),split=False):
    query("TRUNCATE "+("split_fixture.placements, split_fixture.reservations, split_fixture.members, " if split else "")+"""scansafe_private.manual_allocation_reviews, public.fixture_audit, public.notifications,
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

def assert_whole(active, reserved, status=None, room=None):
    actual=json.loads(scalar("""select jsonb_build_object('active',(select count(*) from public.accommodation_assignments where assignment_status='active'),'reserved',(select coalesce(sum(current_occupancy),0) from public.accommodation_spaces),'mismatch',(select count(*) from public.accommodation_spaces s where s.current_occupancy is distinct from (select coalesce(sum(a.occupant_count),0) from public.accommodation_assignments a where a.space_id=s.space_id and a.assignment_status='active')),'status',(select status from public.scansafe_operation_stays where group_id=1),'room',(select space_id from public.accommodation_assignments where group_id=1 and assignment_status='active'))"""))
    assert actual=={"active":active,"reserved":reserved,"mismatch":0,"status":status,"room":room},actual
    return actual
def setup_whole():
    query("TRUNCATE public.scansafe_stay_history")
    reset((5,5),(4,))
    query("SET fixture.actor='"+ACTOR[1]+"'; "+auto(1))
def transfer():return "SELECT scansafe_private.transfer_household(1,1,2,'Synthetic transfer')"
def reviewed_release(aid=1):return f"SELECT public.fixture_release_reviewed(1,{aid},'Synthetic reviewed departure')"
def old_release():return "SELECT public.release_scansafe_group(1,'Synthetic stale departure')"
def split_reset(capacities=(2,2),sizes=(4,4)):
    query("TRUNCATE split_fixture.placements,split_fixture.reservations,split_fixture.members,public.scansafe_stay_history RESTART IDENTITY")
    reset(capacities,sizes,split=True)
    query("INSERT INTO split_fixture.members VALUES "+",".join(f"({g},{g*100+i},{'true' if i<=2 else 'false'})" for g,n in enumerate(sizes,1) for i in range(1,n+1)))
def split_call(group=1,rooms=(1,2,1,2),expected=None,confirmed=True):
    placements=json.dumps([{"person_id":group*100+i,"space_id":room} for i,room in enumerate(rooms,1)])
    snap=json.dumps(expected if expected is not None else {"1":[2,0],"2":[2,0]})
    return f"SELECT split_fixture.reserve({group},'{placements}'::jsonb,'Synthetic consent and guardian review',{str(confirmed).lower()},'{snap}'::jsonb)"
def split_state(active,reserved,placements):
    actual=json.loads(scalar("""select jsonb_build_object('active',(select count(*) from split_fixture.reservations where status='active'),'reserved',(select coalesce(sum(current_occupancy),0) from public.accommodation_spaces),'placements',(select count(*) from split_fixture.placements),'whole',(select count(*) from public.accommodation_assignments where assignment_status='active'),'mismatch',(select count(*) from public.accommodation_spaces s where s.current_occupancy is distinct from (select count(*) from split_fixture.placements p join split_fixture.reservations r using(reservation_id) where r.status='active' and p.space_id=s.space_id) or s.current_occupancy>s.capacity))"""))
    assert actual=={"active":active,"reserved":reserved,"placements":placements,"whole":0,"mismatch":0},actual
    return actual

def person(g,i):return f"00000000-0000-4000-8000-{g*100+i:012d}"
def ids(g,*nums):return "ARRAY["+",".join("'"+person(g,i)+"'::uuid" for i in nums)+"]"
def setup():
    query("""TRUNCATE public.scansafe_barcode_aliases,split_stage.notice_outbox,split_stage.events,split_stage.visits,split_stage.placements,split_stage.reservations,split_stage.verified_members,public.scansafe_stay_history,
    scansafe_private.manual_allocation_reviews,public.fixture_audit,public.notifications,public.accommodation_assignments,public.scansafe_operation_stays,public.barcodes,public.evacuees,public.evacuee_groups,public.accommodation_spaces,public.shelters,public.scansafe_operations RESTART IDENTITY;
    INSERT INTO public.shelters VALUES(1,'Synthetic shelter','active');
    INSERT INTO public.scansafe_operations VALUES(1,'active');
    INSERT INTO public.accommodation_spaces VALUES(1,1,'S1','Room 1',2,0,'available',true,'hallway',true),(2,1,'S2','Room 2',2,0,'available',true,'hallway',true),(3,1,'S3','Room 3',4,0,'inactive',true,'hallway',true);
    INSERT INTO public.evacuee_groups(group_id,group_size) VALUES(1,4),(2,4);
    INSERT INTO public.evacuees(evacuee_id,group_id,full_name,approval_status,current_status) VALUES(1,1,'Synthetic household 1','approved','registered'),(2,2,'Synthetic household 2','approved','registered');
    INSERT INTO public.barcodes(evacuee_id,status,barcode_value) VALUES(1,'active','FIXTURE-1'),(2,'active','FIXTURE-2'); INSERT INTO public.scansafe_barcode_aliases SELECT barcode_id,'ALIAS-1' FROM public.barcodes WHERE evacuee_id=1;""")
    query("INSERT INTO split_stage.verified_members VALUES "+",".join(f"('{person(g,i)}',{g},{str(i<=2).lower()})" for g in (1,2) for i in range(1,5)))
def reserve(g=1,rooms=(1,2,1,2),confirmed=True,cap1=2):
    p=json.dumps([{"person_id":person(g,i),"space_id":room} for i,room in enumerate(rooms,1)])
    return f"SELECT split_stage.reserve({g},1,'{p}'::jsonb,'{{\"1\":[{cap1},0],\"2\":[2,0]}}'::jsonb,'Synthetic reviewed plan',{str(confirmed).lower()})"
def staff(sql,actor=1):
    return scalar("SET fixture.actor='"+ACTOR[actor]+"'; "+sql)
def reject_single(sql,code,actor=1):
    r=query("SET fixture.actor='"+ACTOR[actor]+"'; "+sql,False)
    assert r.returncode!=0 and code in r.stderr,r.stderr
def att(rev,nums,action,reason="Synthetic departure"):
    return f"SELECT split_stage.attendance(1,{rev},{ids(1,*nums)},'{action}','{reason}')"
def reunion(rev):return f"SELECT split_stage.reunify(1,{rev},3,4,0,'Synthetic reviewed reunion',true)"
def release(rev):return f"SELECT split_stage.release(1,{rev},'Synthetic final departure')"
def packet(owner=False,actor=1):
    return json.loads(staff(f"SELECT split_stage.packet(1,{str(owner).lower()})",actor))
def state(occupancy,split_slots,whole_slots,present,events,notices,mode):
    d=json.loads(staff("""SELECT jsonb_build_object('occupancy',(SELECT jsonb_agg(current_occupancy order by space_id) FROM public.accommodation_spaces),
    'split',(SELECT coalesce(sum(reserved_slots),0) FROM scansafe_private.active_reservation_ledger WHERE reservation_mode='split'),
    'whole',(SELECT coalesce(sum(reserved_slots),0) FROM scansafe_private.active_reservation_ledger WHERE reservation_mode='whole'),
    'present',(SELECT count(*) FROM split_stage.member_current WHERE present),
    'events',(SELECT count(*) FROM split_stage.events),'notices',(SELECT count(*) FROM split_stage.notice_outbox),
    'mode',(SELECT status FROM split_stage.reservations WHERE group_id=1),
    'consistent',(SELECT (public.get_scansafe_reservation_snapshot()->>'consistent')::boolean))"""))
    expected={"occupancy":occupancy,"split":split_slots,"whole":whole_slots,"present":present,"events":events,"notices":notices,"mode":mode,"consistent":True}
    assert d==expected,(d,expected)
    return d
try:
    run([exe("initdb"),"-D",str(data),"-U","fixture_owner","-A","scram-sha-256","--pwfile="+str(pwfile),"--no-locale","-E","UTF8"],timeout=100)
    pwfile.unlink()
    with (root/"launcher.log").open("wb") as log:
        p=subprocess.run([exe("pg_ctl"),"-D",str(data),"-l",str(root/"postgres.log"),"-o",f"-h 127.0.0.1 -p {port}","-w","start"],env=env,stdout=log,stderr=log,timeout=90)
    started=(data/"postmaster.pid").exists()
    if p.returncode:raise RuntimeError((root/"launcher.log").read_text(errors="replace"))
    run(base+["-f",str(HERE.parent/"transfer-split-validation"/"fixture.sql")],timeout=60)
    query("CREATE ROLE authenticated NOLOGIN; CREATE ROLE anon NOLOGIN; GRANT USAGE ON SCHEMA scansafe_private,auth TO authenticated")
    run(base+["-f",str(HERE.parent.parent/"docs"/"PHASE10D7_RESERVATION_PROJECTION.sql")],timeout=60)
    query("ALTER TABLE public.barcodes ADD COLUMN barcode_id bigint GENERATED ALWAYS AS IDENTITY UNIQUE, ADD COLUMN barcode_value text; CREATE TABLE public.scansafe_barcode_aliases(barcode_id bigint REFERENCES public.barcodes(barcode_id),barcode_value text)")
    run(base+["-f",str(HERE/"lifecycle-candidate.sql")],timeout=60)
    run(base+["-f",str(HERE/"api-adapter.sql")],timeout=60)
    run(base+["-f",str(HERE/"mixed-compatibility.sql")],timeout=60)
    print("ISOLATED_SERVER="+scalar("SHOW server_version"),flush=True)
    setup()
    reject_single(reserve(confirmed=False),"22023")
    record("unconfirmed guardian review rejected",state([0,0,0],0,0,0,0,0,None),"22023")
    reject_single(reserve(rooms=(1,1,2,2)),"22023")
    record("known-adult requirement enforced",state([0,0,0],0,0,0,0,0,None),"22023")
    a,b=race(reserve(),reserve(2))
    assert a["code"]==0,a
    record("concurrent split contention commits exactly one household",state([2,2,0],4,0,0,1,1,"split"),reject(b,["40001"]),True)
    scan=json.loads(staff("SELECT split_stage.lookup_barcode('ALIAS-1')"))
    assert scan["reservation_id"]==1 and scan["revision"]==1 and len(scan["members"])==4,scan
    reject_single("SELECT split_stage.lookup_barcode('FIXTURE-2')","22023")
    response=json.loads(staff("SELECT split_stage.record_barcode('FIXTURE-1',1,1,"+ids(1,1,3)+",'arrival','')"))
    assert response["confirmed"] is True and response["recorded_count"]==2 and response["revision"]==2,response
    reject_single("SELECT split_stage.record_barcode('ALIAS-1',1,1,"+ids(1,2)+",'arrival','')","40001")
    p=packet()
    assert [m["present"] for m in p["members"]]==[True,False,True,False],p
    report=json.loads(staff("SELECT split_stage.report()"))
    assert report[0]["managed_confirmed_present"]==2 and report[1]["managed_confirmed_present"]==0,report
    record("representative barcode and alias resolve same household, selected arrivals only",state([2,2,0],4,0,2,2,1,"split"))
    query("UPDATE public.barcodes SET status='revoked' WHERE evacuee_id=1")
    reject_single("SELECT split_stage.lookup_barcode('FIXTURE-1')","22023")
    query("UPDATE public.barcodes SET status='active' WHERE evacuee_id=1")
    record("revoked representative barcode rejected",state([2,2,0],4,0,2,2,1,"split"),"22023")
    reject_single(att(1,(2,),"arrival"),"40001")
    reject_single(att(2,(1,),"arrival"),"22023")
    record("stale attendance and duplicate arrivals rejected",state([2,2,0],4,0,2,2,1,"split"))
    assert staff(att(2,(1,),"departure"))=="3"
    assert staff(att(3,(1,),"reentry"))=="4"
    assert scalar("SELECT count(*) FROM split_stage.visits")=="3"
    record("departure and reentry preserve visit history and reservation",state([2,2,0],4,0,2,4,1,"split"))
    reject_single(release(4),"22023")
    record("release denied while individual members remain present",state([2,2,0],4,0,2,4,1,"split"),"22023")
    # Owner is the approved linked account; use synthetic distinct nonstaff UUID.
    owner="00000000-0000-4000-8000-000000000099"
    query("UPDATE public.evacuees SET auth_user_id='"+owner+"' WHERE group_id=1")
    portal=json.loads(scalar("SET fixture.actor='"+owner+"'; SELECT split_stage.packet(1,true)"))
    assert portal["viewer_id"]==owner and portal["group_id"]==1 and len(portal["members"])==4,portal
    reject_single("SELECT split_stage.packet(1,true)","42501",2)
    record("owner-only portal projection rejects another account",state([2,2,0],4,0,2,4,1,"split"))
    staff_api=json.loads(scalar("SET ROLE authenticated; SET fixture.actor='"+ACTOR[1]+"'; SELECT public.stage_lookup_managed_barcode('FIXTURE-1')"))
    assert staff_api["reservation_id"]==1 and staff_api["revision"]==4,staff_api
    owner_api=json.loads(scalar("SET ROLE authenticated; SET fixture.actor='"+owner+"'; SELECT public.stage_get_my_managed_reservation()"))
    assert owner_api["reservation"]["group_id"]==1,owner_api
    no_owner=json.loads(scalar("SET ROLE authenticated; SET fixture.actor='"+ACTOR[2]+"'; SELECT public.stage_get_my_managed_reservation()"))
    assert no_owner["reservation"] is None,no_owner
    r=query("SET ROLE authenticated; SET fixture.actor='"+owner+"'; SELECT public.stage_get_managed_report()",False)
    assert r.returncode and "42501" in r.stderr,r.stderr
    r=query("SET ROLE anon; SELECT public.stage_lookup_managed_barcode('FIXTURE-1')",False)
    assert r.returncode and "42501" in r.stderr,r.stderr
    record("staging API role checks: staff scanner, owner portal, nonstaff and anon denial",state([2,2,0],4,0,2,4,1,"split"))
    query("UPDATE public.accommodation_spaces SET status='available' WHERE space_id=3")
    a,b=race(reunion(4),reunion(4))
    assert a["code"]==0,a
    record("concurrent reunion converts mode exactly once",state([0,0,4],0,4,2,5,2,"reunified"),reject(b,["40001"]),True)
    p=packet()
    assert len(p["members"])==4 and all(m["space_id"]==3 for m in p["members"]) and sum(m["present"] for m in p["members"])==2,p
    report=json.loads(staff("SELECT split_stage.report()"))
    assert report[2]["reserved_slots"]==4 and report[2]["managed_confirmed_present"]==2,report
    reject_single("SELECT public.release_scansafe_group(1,'Legacy release')","22023")
    record("reunified attendance follows current space, legacy release blocked",state([0,0,4],0,4,2,5,2,"reunified"))
    assert staff(att(5,(1,3),"departure"))=="6"
    assert staff(release(6))=="7"
    assert scalar("SELECT count(*) FROM split_stage.placements")=="4" and scalar("SELECT count(*) FROM split_stage.visits")=="3"
    assert scalar("SELECT count(*) FROM split_stage.notice_outbox WHERE status='queued_not_sent'")=="3"
    record("complete reserve-arrive-depart-reenter-reunite-release lifecycle",state([0,0,0],0,0,0,7,3,"released"))
    setup()
    assert staff(reserve())=="1"
    assert staff(release(1))=="2"
    record("split-only release frees both rooms without deleting history",state([0,0,0],0,0,0,2,2,"released"))
    setup()
    query("UPDATE public.accommodation_spaces SET capacity=3 WHERE space_id=1; UPDATE public.evacuee_groups SET group_size=1 WHERE group_id=2")
    assert staff(reserve(cap1=3))=="1"
    assert json.loads(staff(auto(2)))["assigned"] is True
    record("normal household and split placements share a room",state([3,2,0],4,1,0,1,1,"split"))
    assert json.loads(staff("SELECT public.release_scansafe_group(2,'Synthetic normal departure')"))["released"] is True
    record("ordinary release preserves split slots in shared room",state([2,2,0],4,0,0,1,1,"split"))
    assert scalar("SELECT public.scansafe_operations_recalculate()")=="0"
    record("mixed ledger recalculation does not erase split reservations",state([2,2,0],4,0,0,1,1,"split"))
    reject_single("UPDATE public.scansafe_operations SET status='closed' WHERE operation_id=1","22023")
    reject_single("UPDATE public.scansafe_operation_stays SET status='released' WHERE group_id=1","22023")
    record("operation and stay closure blocked while managed reservation active",state([2,2,0],4,0,0,1,1,"split"),"22023")
    for role in ("anon","authenticated"):
        r=query("SET ROLE "+role+"; SELECT * FROM split_stage.reservations",False)
        assert r.returncode and "42501" in r.stderr,r.stderr
        record("private candidate table denied "+role,{"sqlstate":"42501"})
    print("PASSED="+str(len(results)),flush=True)
    (HERE/"results.json").write_text(json.dumps({"scope":"Staging-only UUID lifecycle candidate; synthetic roster, selected deployed functions, no production changes, no delivery", "results":results},indent=2)+"\n",encoding="utf-8")
finally:
    stopped=True
    if started:
        p=run([exe("pg_ctl"),"-D",str(data),"-w","-m","fast","stop"],timeout=60,check=False)
        stopped=p.returncode==0
    if stopped:
        shutil.rmtree(root,ignore_errors=True)
        print("TEMP_CLUSTER_STOPPED_AND_CLEANED="+str(not root.exists()),flush=True)
    else:
        print("WARNING: temporary cluster cleanup requires manual review: "+str(root),flush=True)
