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

def verify(active,reserved,status,room):
    actual=json.loads(scalar("""select jsonb_build_object('active',(select count(*) from public.accommodation_assignments where assignment_status='active'),'reserved',(select coalesce(sum(current_occupancy),0) from public.accommodation_spaces),'mismatch',(select count(*) from public.accommodation_spaces s where s.current_occupancy is distinct from (select coalesce(sum(a.occupant_count),0) from public.accommodation_assignments a where a.space_id=s.space_id and a.assignment_status='active')),'status',(select status from public.scansafe_operation_stays where group_id=1),'room',(select space_id from public.accommodation_assignments where group_id=1 and assignment_status='active'))"""))
    assert actual=={"active":active,"reserved":reserved,"mismatch":0,"status":status,"room":room},actual
    return actual
def setup():
    query("TRUNCATE public.scansafe_stay_history")
    reset((5,5),(4,))
    query("SET fixture.actor='"+ACTOR[1]+"'; "+auto(1))
def transfer():return "SELECT scansafe_private.transfer_household(1,1,2,'Synthetic transfer')"
def reviewed(aid=1,op=1):return f"SELECT public.release_scansafe_reviewed(1,{aid},{op},'Synthetic reviewed departure')"
try:
    run([exe("initdb"),"-D",str(data),"-U","fixture_owner","-A","scram-sha-256","--pwfile="+str(pwfile),"--no-locale","-E","UTF8"],timeout=100)
    pwfile.unlink()
    with (root/"launcher.log").open("wb") as log:
        p=subprocess.run([exe("pg_ctl"),"-D",str(data),"-l",str(root/"postgres.log"),"-o",f"-h 127.0.0.1 -p {port}","-w","start"],env=env,stdout=log,stderr=log,timeout=90)
    started=(data/"postmaster.pid").exists()
    if p.returncode:raise RuntimeError((root/"launcher.log").read_text(errors="replace"))
    run(base+["-f",str(HERE.parent/"transfer-split-validation"/"fixture.sql")],timeout=60)
    query("CREATE ROLE authenticated NOLOGIN; CREATE ROLE anon NOLOGIN; GRANT USAGE ON SCHEMA scansafe_private,auth TO authenticated; CREATE FUNCTION public.release_group_assignment(bigint) RETURNS jsonb LANGUAGE sql SECURITY DEFINER AS $$ SELECT public.release_scansafe_group($1,'Legacy release') $$;")
    run(base+["-f",str(HERE.parent.parent/"docs"/"PHASE10D_REVIEWED_RELEASE.sql")],timeout=60)
    print("ISOLATED_SERVER="+scalar("SHOW server_version"),flush=True)
    setup()
    packet=json.loads(scalar("SET ROLE authenticated; SET fixture.actor='"+ACTOR[1]+"'; SELECT public.get_scansafe_release_review(1)"))
    assert packet["assignment_id"]==1 and packet["operation_id"]==1 and packet["reserved_slots"]==4 and packet["viewer_id"]==ACTOR[1],packet
    record("reviewed assignment packet",verify(1,4,"assigned",1))
    a,b=race(transfer(),reviewed())
    assert a["code"]==0,a
    record("exact migration rejects stale release after transfer",verify(1,4,"assigned",2),reject(b,["40001"]),True)
    setup()
    a,b=race(reviewed(),transfer())
    assert a["code"]==0,a
    record("exact migration release wins, transfer rejected",verify(0,0,"released",None),reject(b,["40001"]),True)
    setup()
    a,b=race(reviewed(),reviewed())
    assert a["code"]==0,a
    record("duplicate reviewed release rejected",verify(0,0,"released",None),reject(b,["40001"]),True)
    setup()
    r=query("SET ROLE authenticated; SET fixture.actor='"+ACTOR[1]+"'; "+reviewed(1,99),False)
    assert r.returncode and "40001" in r.stderr,r.stderr
    record("stale operation rejected",verify(1,4,"assigned",1),"40001")
    for role,statement in [("authenticated","SELECT public.release_scansafe_group(1,'legacy')"),("authenticated","SELECT public.release_group_assignment(1)"),("anon",reviewed()),("authenticated",reviewed())]:
        actor=ACTOR[1] if role=="authenticated" and "reviewed" not in statement else "00000000-0000-4000-8000-000000000099"
        r=query("SET ROLE "+role+"; SET fixture.actor='"+actor+"'; "+statement,False)
        assert r.returncode and "42501" in r.stderr,r.stderr
        record(role+" denied "+statement.split("(")[0],verify(1,4,"assigned",1),"42501")
    r=query("SET ROLE authenticated; SET fixture.actor='"+ACTOR[1]+"'; "+reviewed())
    assert json.loads(r.stdout.strip())["assignment_id"]==1
    record("authenticated reviewed release preserves original lifecycle",verify(0,0,"released",None))
    print("PASSED="+str(len(results)),flush=True)
    (HERE/"results.json").write_text(json.dumps({"scope":"Exact release migration with copied deployed functions and synthetic schema, roles and identity helpers", "results":results},indent=2)+"\n",encoding="utf-8")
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
