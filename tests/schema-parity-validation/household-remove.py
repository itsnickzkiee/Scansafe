"""Local disposable PostgreSQL 17 fixture; synthetic data only, no production writes."""
import json, pathlib
root=pathlib.Path(__file__).resolve().parents[2]
source=(root/'tests/schema-parity-validation/sms-recipient-selection-approval.py').read_text(encoding='utf-8-sig')
exec(source.split("try:\n run('initdb'")[0])
def actor(uid,role,stmt):return sql("SET fixture.actor='"+uid+"'; SET fixture.role='"+role+"'; SET ROLE authenticated; "+stmt)
def deny(name,fn):
 try:fn()
 except RuntimeError:ok(name,True)
 else:raise AssertionError(name)
def packet(stmt):return json.loads(stmt)['items'][0]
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
 CREATE FUNCTION public.is_staff() RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT public.current_user_role() IN ('admin','staff') $$;
 CREATE TABLE public.profiles(id uuid PRIMARY KEY);
 CREATE TABLE public.evacuee_groups(group_id bigint PRIMARY KEY,group_size integer);
 CREATE TABLE public.evacuees(evacuee_id bigint PRIMARY KEY,auth_user_id uuid UNIQUE,group_id bigint,approval_status text,group_size integer,registration_code text,registration_revision integer DEFAULT 1,registration_require_roster boolean DEFAULT true,accessibility_required boolean DEFAULT false,needs_summary text DEFAULT '',full_name text DEFAULT 'Fixture Representative',current_status text DEFAULT 'verified');
 CREATE TABLE public.barcodes(barcode_id bigint PRIMARY KEY,evacuee_id bigint,status text,barcode_value text);
 CREATE TABLE public.notifications(notification_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,created_by uuid,recipient_id uuid,title text,message text,notification_level text,status text,audience text,category text);
 CREATE SCHEMA split_stage;
 CREATE TABLE split_stage.reservations(reservation_id bigint PRIMARY KEY,group_id bigint,operation_id bigint,status text,whole_assignment_id bigint);
 CREATE TABLE split_stage.placements(reservation_id bigint,person_id uuid,space_id bigint);
 CREATE TABLE public.scansafe_operations(operation_id bigint PRIMARY KEY,status text);
 CREATE TABLE public.shelters(shelter_id bigint PRIMARY KEY,shelter_name text);
 CREATE TABLE public.accommodation_spaces(space_id bigint PRIMARY KEY,shelter_id bigint,space_code text,space_name text,space_type text,capacity integer,current_occupancy integer,accessible boolean,is_primary boolean,status text);
 CREATE TABLE public.accommodation_assignments(assignment_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,group_id bigint,space_id bigint,assigned_by uuid,assigned_at timestamptz DEFAULT now(),assignment_status text,override_flag boolean,operation_id bigint,occupant_count integer,space_snapshot jsonb,completed_at timestamptz);
 CREATE UNIQUE INDEX one_active_whole ON public.accommodation_assignments(group_id) WHERE assignment_status='active';
 CREATE TABLE public.scansafe_barcode_aliases(barcode_id bigint,barcode_value text);
 CREATE VIEW scansafe_private.active_reservation_ledger AS SELECT 'whole'::text reservation_mode,a.assignment_id reservation_id,a.group_id,a.operation_id,a.space_id,a.occupant_count::bigint reserved_slots FROM public.accommodation_assignments a WHERE a.assignment_status='active' UNION ALL SELECT 'split',r.reservation_id,r.group_id,r.operation_id,p.space_id,count(*) FROM split_stage.reservations r JOIN split_stage.placements p USING(reservation_id) WHERE r.status='split' GROUP BY r.reservation_id,r.group_id,r.operation_id,p.space_id;
 CREATE FUNCTION public.log_scansafe_audit(text,text,text,jsonb) RETURNS void LANGUAGE sql AS $$ SELECT NULL::void $$;
 CREATE TABLE public.scansafe_operation_stays(stay_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,operation_id bigint,group_id bigint,group_size integer,full_name text,members jsonb,status text,admitted_at timestamptz DEFAULT now(),released_at timestamptz,checked_in_at timestamptz,UNIQUE(operation_id,group_id));
 CREATE TABLE public.scansafe_stay_history(group_id bigint);
 CREATE TABLE public.need_requests(group_id bigint);
 CREATE TABLE public.scan_logs(barcode_id bigint);
 CREATE TABLE public.evacuee_needs(evacuee_id bigint,need_type text,description text);
 CREATE TABLE scansafe_private.household_split_proposals(group_id bigint);
 CREATE TABLE scansafe_private.manual_allocation_reviews(group_id bigint);
 CREATE TABLE scansafe_private.member_visits(visit_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,stay_id bigint,admission_started_at timestamptz,person_id uuid,assignment_id bigint,arrived_at timestamptz,arrived_by uuid,departed_at timestamptz,departed_by uuid,departure_reason text,split_reservation_id bigint);
 CREATE TABLE scansafe_private.member_arrivals(stay_id bigint,person_id uuid,assignment_id bigint,arrived_at timestamptz DEFAULT now(),recorded_by uuid,split_reservation_id bigint,PRIMARY KEY(stay_id,person_id));
 CREATE TABLE scansafe_private.member_departures(stay_id bigint,person_id uuid,departed_at timestamptz DEFAULT now(),recorded_by uuid,reason text,PRIMARY KEY(stay_id,person_id));
 CREATE TABLE scansafe_private.household_correction_requests(evacuee_id bigint,status text);
 CREATE TABLE scansafe_private.household_roster_submissions(submission_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,evacuee_id bigint,group_id bigint,revision integer,declared_size integer,primary_contact text,alternate_contact text,emergency_name text,emergency_contact text,emergency_relationship text,submitted_by uuid,UNIQUE(evacuee_id,revision));
 CREATE TABLE scansafe_private.household_roster_members(member_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,submission_id bigint,ordinal integer,full_name text,birth_date date,gender text,relationship text,assistance_categories text[] DEFAULT '{}',assistance_notes text DEFAULT '',UNIQUE(submission_id,ordinal));
 CREATE TABLE scansafe_private.registration_verifications(verification_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,evacuee_id bigint,reviewer_id uuid,review_token text,roster_revision integer,registration_revision integer,transaction_id bigint,checks jsonb);
 CREATE TABLE scansafe_private.verified_household_members(person_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),evacuee_id bigint,group_id bigint,source_member_id bigint UNIQUE,source_submission_id bigint,verification_id bigint,verified_at timestamptz DEFAULT now());
 CREATE TABLE scansafe_private.roster_reconciliation_events(evacuee_id bigint,group_id bigint,new_revision integer,action text,actor_id uuid,transaction_id bigint);
 CREATE TABLE scansafe_private.household_contact_updates(evacuee_id bigint,group_id bigint,owner_id uuid,revision integer,roster_revision integer,primary_contact text);
 CREATE TABLE scansafe_private.member_sms_contacts(person_id uuid PRIMARY KEY,owner_id uuid,source_member_id bigint,verification_id bigint,number text,consent_at timestamptz);
 CREATE FUNCTION scansafe_private.sms_number(uuid) RETURNS text LANGUAGE sql STABLE AS $$ SELECT '09100000001'::text $$;
 CREATE FUNCTION scansafe_private.registration_review_packet(bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{"roster_ready":true,"id_ready":true,"duplicate_count":0,"review_token":"synthetic"}'::jsonb $$;
 """)
 file(root/'tests/schema-parity-validation/household-add-existing-functions.sql')
 file(root/'tests/schema-parity-validation/household-add-active-functions.sql')
 sql("""
CREATE TRIGGER suitability BEFORE INSERT ON public.accommodation_assignments FOR EACH ROW EXECUTE FUNCTION scansafe_private.guard_assignment_suitability();
CREATE TRIGGER aa_stage_guard_managed_whole BEFORE UPDATE ON public.accommodation_assignments FOR EACH ROW EXECUTE FUNCTION split_stage.guard_managed_whole();
CREATE TRIGGER aa_stage_guard_whole BEFORE INSERT ON public.accommodation_assignments FOR EACH ROW EXECUTE FUNCTION split_stage.guard_whole();
CREATE TRIGGER operations_assignment BEFORE INSERT OR UPDATE ON public.accommodation_assignments FOR EACH ROW EXECUTE FUNCTION public.scansafe_operations_assignment();
CREATE TRIGGER assignment_notice AFTER INSERT ON public.accommodation_assignments FOR EACH ROW EXECUTE FUNCTION public.notify_scansafe_assignment();
CREATE CONSTRAINT TRIGGER assignment_balance AFTER INSERT OR UPDATE OR DELETE ON public.accommodation_assignments DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scansafe_private.check_assignment_reservations();
CREATE CONSTRAINT TRIGGER space_balance AFTER INSERT OR UPDATE ON public.accommodation_spaces DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scansafe_private.check_space_reservations();
CREATE TRIGGER sync_status BEFORE INSERT OR UPDATE OF capacity,current_occupancy ON public.accommodation_spaces FOR EACH ROW EXECUTE FUNCTION public.sync_space_status();
CREATE TRIGGER group_checkin BEFORE INSERT OR UPDATE OF checked_in_at ON public.scansafe_operation_stays FOR EACH ROW EXECUTE FUNCTION scansafe_private.guard_household_group_checkin();
CREATE TRIGGER prepare_readmission BEFORE INSERT OR UPDATE OF status ON public.scansafe_operation_stays FOR EACH ROW EXECUTE FUNCTION scansafe_private.prepare_member_readmission();
CREATE TRIGGER member_departures_before_release BEFORE UPDATE OF status,released_at ON public.scansafe_operation_stays FOR EACH ROW EXECUTE FUNCTION scansafe_private.require_member_departures_before_release();
CREATE TRIGGER member_visit AFTER INSERT OR UPDATE ON scansafe_private.member_arrivals FOR EACH ROW EXECUTE FUNCTION scansafe_private.log_member_visit();
CREATE TRIGGER member_departure_visit AFTER INSERT ON scansafe_private.member_departures FOR EACH ROW EXECUTE FUNCTION scansafe_private.log_member_visit();
 """)
 sql("""
 CREATE TRIGGER roster_guard BEFORE INSERT ON scansafe_private.household_roster_submissions FOR EACH ROW EXECUTE FUNCTION scansafe_private.block_verified_roster_revision();
 CREATE TRIGGER contact_guard BEFORE INSERT OR UPDATE ON scansafe_private.household_roster_submissions FOR EACH ROW EXECUTE FUNCTION scansafe_private.roster_contact_guard();
 CREATE TRIGGER contact_carry AFTER INSERT ON scansafe_private.household_roster_submissions FOR EACH ROW EXECUTE FUNCTION scansafe_private.carry_reconciled_contact();
 """)
 sql("INSERT INTO public.profiles VALUES ('"+admin+"'),('"+a+"'),('"+b+"'); INSERT INTO public.evacuee_groups VALUES(1,2),(2,1); INSERT INTO public.evacuees(evacuee_id,auth_user_id,group_id,approval_status,group_size,registration_code) VALUES(1,'"+a+"',1,'approved',2,'FIX-1'),(2,'"+b+"',2,'approved',1,'FIX-2'); INSERT INTO public.barcodes VALUES(1,1,'active','SYN-1'),(2,2,'active','SYN-2');")
 sql("""INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact) VALUES(1,1,1,2,'09100000001'),(2,2,1,1,'09100000002');
 INSERT INTO scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship) VALUES(1,1,'Synthetic Representative','1990-01-01','Female','Representative'),(1,2,'Existing Person','2000-01-01','Female','Sibling'),(2,1,'Other Representative','1991-01-01','Female','Representative');
 INSERT INTO scansafe_private.registration_verifications(evacuee_id,roster_revision,registration_revision) VALUES(1,1,1),(2,1,1);
 INSERT INTO scansafe_private.verified_household_members(evacuee_id,group_id,source_member_id,source_submission_id,verification_id) SELECT CASE WHEN submission_id=1 THEN 1 ELSE 2 END,submission_id,member_id,submission_id,submission_id FROM scansafe_private.household_roster_members;
 INSERT INTO scansafe_private.member_sms_contacts SELECT person_id,(SELECT auth_user_id FROM public.evacuees WHERE evacuee_id=1),source_member_id,verification_id,'09100000003',now() FROM scansafe_private.verified_household_members WHERE source_member_id=2;
 INSERT INTO scansafe_private.household_contact_updates SELECT 1,1,auth_user_id,1,1,'09100000001' FROM public.evacuees WHERE evacuee_id=1;
 """)
 file(root/'docs/SCANSAFE_HOUSEHOLD_ADD_MEMBER_REQUEST_CANDIDATE.sql')
 file(root/'docs/SCANSAFE_HOUSEHOLD_ADD_MEMBER_FINALIZE_CANDIDATE.sql')
 own=lambda s:actor(a,'evacuee',s)
 other=lambda s:actor(b,'evacuee',s)
 staff=lambda s:actor(admin,'admin',s)
 deny('anonymous finalization denied',lambda:sql("SET ROLE anon; SELECT public.apply_scansafe_add_member(1,1,'x','{}')"))
 ok('authenticated direct table access denied',sql("SELECT NOT has_table_privilege('authenticated','scansafe_private.household_add_events','SELECT')")=='t')
 ok('real owner roster reader works',json.loads(own('SELECT public.get_scansafe_add_member_requests()'))['eligible'] is True)
 req=packet(own("SELECT public.request_scansafe_add_member('Synthetic reason')"));rid=req['request_id']
 trans=lambda act,ver,note='Review',draft='NULL':f"SELECT public.transition_scansafe_add_member({rid},{ver},'{act}','{note}',{draft})"
 draft="""'{"full_name":"New Person","birth_date":"2001-01-01","gender":"Female","relationship":"Sibling","assistance_categories":["mobility"]}'::jsonb"""
 checks="""'{"identity":true,"address":true,"household":true,"assistance":true}'::jsonb"""
 apply=lambda ver,review=checks:f"SELECT public.apply_scansafe_add_member({rid},{ver},'Verified synthetic evidence',{review})"
 deny('owner cannot authorize self',lambda:own(trans('authorize',1)))
 ok('admin grants permission',packet(staff(trans('authorize',1)))['status']=='authorized')
 ok('owner submits after authorization',packet(own(trans('submit',2,draft=draft)))['status']=='submitted')
 deny('owner cannot finalize',lambda:own(apply(3)))
 deny('other household cannot finalize',lambda:other(apply(3)))
 deny('incomplete checks denied',lambda:staff(apply(3,"'{}'::jsonb")))
 deny('stale request version denied',lambda:staff(apply(2)))
 sql('INSERT INTO public.scansafe_stay_history VALUES(1)')
 ok('prior history blocker reported','history' in staff('SELECT public.get_scansafe_add_member_blocker('+str(rid)+')'))
 deny('prior released history prevents resize',lambda:staff(apply(3)))
 ok('blocked attempt leaves count and roster unchanged',sql('SELECT group_size FROM public.evacuee_groups WHERE group_id=1')=='2' and sql('SELECT count(*) FROM scansafe_private.household_roster_submissions WHERE evacuee_id=1')=='1')
 sql('DELETE FROM public.scansafe_stay_history WHERE group_id=1')
 sql('INSERT INTO public.scan_logs VALUES(1)')
 deny('prior barcode scan prevents resize',lambda:staff(apply(3)))
 sql('DELETE FROM public.scan_logs WHERE barcode_id=1')
 oldids=sql('SELECT string_agg(person_id::text,chr(44) ORDER BY person_id) FROM scansafe_private.verified_household_members WHERE group_id=1')
 deny('direct roster revision blocked',lambda:actor(admin,'admin',"INSERT INTO scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact) VALUES(1,1,2,3,'09100000001')"))
 result=packet(staff(apply(3)))
 ok('admin finalizes one new verified member',result['status']=='completed')
 ok('group and evacuee sizes match',sql('SELECT g.group_size=e.group_size AND e.group_size=3 FROM public.evacuees e JOIN public.evacuee_groups g ON g.group_id=e.group_id WHERE e.evacuee_id=1')=='t')
 ok('existing person IDs preserved',all(x in sql('SELECT string_agg(person_id::text,chr(44)) FROM scansafe_private.verified_household_members WHERE group_id=1') for x in oldids.split(',')))
 ok('original roster revision preserved',sql('SELECT count(*) FROM scansafe_private.household_roster_members WHERE submission_id=1')=='2')
 ok('new roster verified and accessibility requirement revalidated',staff("SELECT (scansafe_private.read_verified_members(1)->>'state'='verified') AND (scansafe_private.group_suitability(1)->>'requires_accessibility')::boolean")=='t')
 ok('representative barcode unchanged',sql("SELECT count(*) FROM public.barcodes WHERE evacuee_id=1 AND barcode_id=1 AND status='active' AND barcode_value='SYN-1'")=='1')
 ok('prior consent mapping carried only for existing member',sql("SELECT count(*) FROM scansafe_private.member_sms_contacts c JOIN scansafe_private.verified_household_members v ON v.person_id=c.person_id AND v.source_member_id=c.source_member_id AND v.verification_id=c.verification_id")=='1')
 ok('current contact revision preserved',sql('SELECT max(roster_revision) FROM scansafe_private.household_contact_updates WHERE evacuee_id=1')=='2')
 ok('audit event and no new attendance or assignment',sql('SELECT count(*) FROM scansafe_private.household_add_events')=='1' and sql('SELECT count(*) FROM public.accommodation_assignments')=='0' and sql('SELECT count(*) FROM scansafe_private.member_arrivals')=='0')
 deny('repeat finalization denied',lambda:staff(apply(3)))
 ok('final notification to correct household',sql("SELECT count(*) FROM public.notifications WHERE title='Household membership completed' AND recipient_id='"+a+"'")=='1')
 # Active whole reservation, one already-present verified member.
 sql("INSERT INTO public.scansafe_operations VALUES(1,'active'); INSERT INTO public.shelters VALUES(1,'Fixture shelter'); INSERT INTO public.accommodation_spaces VALUES(10,1,'S10','Fixture space','hallway',1,0,true,true,'available');")
 sql("SET fixture.actor='"+admin+"'; SET fixture.role='admin'; BEGIN; UPDATE public.accommodation_spaces SET current_occupancy=1 WHERE space_id=10; INSERT INTO public.accommodation_assignments(group_id,space_id,assigned_by,assignment_status,override_flag) VALUES(2,10,'"+admin+"','active',false); UPDATE public.evacuees SET current_status='accommodated' WHERE group_id=2; COMMIT;")
 old_person=sql("SELECT person_id FROM scansafe_private.verified_household_members WHERE group_id=2")
 scan=lambda:json.loads(staff("SELECT scansafe_private.household_attendance_packet('SYN-2')"))
 before=scan()
 arrive=lambda token,person:staff("SELECT scansafe_private.record_household_attendance('SYN-2','"+token+"',ARRAY['"+person+"'::uuid],'arrival',NULL)")
 ok('existing scanner records first member',json.loads(arrive(before['review_token'],old_person))['confirmed'] is True)
 old_packet=scan()
 old_visit=sql("SELECT to_jsonb(v)::text FROM scansafe_private.member_visits v WHERE person_id='"+old_person+"'")
 old_assignment=sql("SELECT assignment_id FROM public.accommodation_assignments WHERE group_id=2 AND assignment_status='active'")
 r2=packet(other("SELECT public.request_scansafe_add_member('Additional synthetic member')"));rid2=r2['request_id']
 t2=lambda action,ver,draft='NULL':f"SELECT public.transition_scansafe_add_member({rid2},{ver},'{action}','Fixture review',{draft})"
 d2="""'{"full_name":"Second New Person","birth_date":"2003-01-01","gender":"Female","relationship":"Sibling","assistance_categories":["mobility"]}'::jsonb"""
 staff(t2('authorize',1));other(t2('submit',2,d2))
 apply2=lambda reviewed=None:staff(f"SELECT public.apply_scansafe_add_member({rid2},3,'Verified evidence',"+(checks if reviewed is None else "'"+json.dumps(dict(json.loads(checks.split("'")[1]),capacity_review=reviewed)).replace("'","''")+"'::jsonb")+")")
 ok('full space preview blocks expansion','No available slot' in staff(f'SELECT public.get_scansafe_add_member_blocker({rid2})'))
 deny('full space cannot overbook',apply2)
 ok('blocked expansion preserves roster and reservation',sql("SELECT group_size FROM public.evacuee_groups WHERE group_id=2")=='1' and sql("SELECT current_occupancy FROM public.accommodation_spaces WHERE space_id=10")=='1')
 sql("UPDATE public.accommodation_spaces SET capacity=2,accessible=false WHERE space_id=10")
 ok('new mobility requirement blocks inaccessible space','accessible' in staff(f'SELECT public.get_scansafe_add_member_blocker({rid2})'))
 deny('inaccessible space cannot expand',apply2)
 sql("UPDATE public.accommodation_spaces SET accessible=true WHERE space_id=10")
 cap=json.loads(staff(f'SELECT public.get_scansafe_add_member_capacity({rid2})'))
 ok('capacity preview identifies same-space expansion',cap['mode']=='active_whole' and cap['present_count']==1 and cap['proposed_size']==2 and cap['capacity']==2)
 deny('active approval requires reviewed snapshot',apply2)
 stale=dict(cap);stale['capacity']=99
 deny('stale capacity snapshot rejected',lambda:apply2(stale))
 updated=packet(apply2(cap));ok('active household finalizes new member',updated['status']=='completed')
 new_id=sql("SELECT person_id FROM scansafe_private.verified_household_members WHERE group_id=2 AND person_id<>'"+old_person+"'")
 ok('reservation grows by one and occupancy reconciles',sql("SELECT a.occupant_count=2 AND s.current_occupancy=2 AND s.status='full' FROM public.accommodation_assignments a JOIN public.accommodation_spaces s USING(space_id) WHERE a.group_id=2 AND a.assignment_status='active'")=='t')
 ok('old reservation history remains immutable',sql("SELECT occupant_count=1 AND assignment_status='completed' FROM public.accommodation_assignments WHERE assignment_id="+old_assignment)=='t')
 ok('existing member visit unchanged',sql("SELECT to_jsonb(v)::text FROM scansafe_private.member_visits v WHERE person_id='"+old_person+"'")==old_visit)
 ok('new member not automatically checked in',sql("SELECT count(*) FROM scansafe_private.member_arrivals WHERE person_id='"+new_id+"'")=='0')
 ok('stay size updated and group check-in reset',sql("SELECT group_size=2 AND checked_in_at IS NULL FROM public.scansafe_operation_stays WHERE group_id=2")=='t')
 new_packet=scan()
 ok('same barcode returns both verified identities and reserved capacity',new_packet['group_size']==2 and new_packet['reserved_capacity']==2 and len(new_packet['members'])==2 and new_packet['mode']=='members')
 ok('old scanner review token invalidated',new_packet['review_token']!=old_packet['review_token'])
 deny('stale scanner token cannot check in new member',lambda:arrive(old_packet['review_token'],new_id))
 ok('new member can check in using fresh scanner review',json.loads(arrive(new_packet['review_token'],new_id))['confirmed'] is True)
 ok('new member physical arrival does not consume another slot',sql("SELECT current_occupancy FROM public.accommodation_spaces WHERE space_id=10")=='2')
 ok('both physically present confirms full household check-in',sql("SELECT checked_in_at IS NOT NULL FROM public.scansafe_operation_stays WHERE group_id=2")=='t')
 deny('duplicate arrival blocked',lambda:arrive(scan()['review_token'],new_id))
 depart=json.loads(staff("SELECT scansafe_private.record_household_attendance('SYN-2','"+scan()['review_token']+"',ARRAY['"+old_person+"'::uuid],'departure','Fixture departure')"))
 ok('old member can check out after reservation replacement',depart['confirmed'] is True)
 ok('checkout retains full reserved slots',sql("SELECT current_occupancy FROM public.accommodation_spaces WHERE space_id=10")=='2')
 reentry=json.loads(staff("SELECT scansafe_private.record_household_attendance('SYN-2','"+scan()['review_token']+"',ARRAY['"+old_person+"'::uuid],'reentry',NULL)"))
 ok('existing member re-entry uses current assignment',reentry['confirmed'] is True)
 ok('visit history includes original arrival and new reentry',sql("SELECT count(*) FROM scansafe_private.member_visits WHERE person_id='"+old_person+"'")=='2')
 deny('repeat resize blocked',apply2)

 # Removal from household 1: previously added individual, no operational history.
 file(root/'docs/SCANSAFE_HOUSEHOLD_REMOVE_MEMBER_CANDIDATE.sql')
 rp=lambda:json.loads(own('SELECT public.get_scansafe_remove_member_requests()'))
 choices=rp()['options']
 representative=sql("SELECT v.person_id FROM scansafe_private.verified_household_members v JOIN scansafe_private.household_roster_members m ON m.member_id=v.source_member_id WHERE v.group_id=1 AND m.ordinal=1")
 target=sql("SELECT new_person_id FROM scansafe_private.household_add_requests WHERE evacuee_id=1 AND status='completed'")
 other_id=sql("SELECT person_id FROM scansafe_private.verified_household_members WHERE group_id=2 ORDER BY person_id LIMIT 1")
 ok('only non-representatives offered',len(choices)==2 and representative not in [x['person_id'] for x in choices])
 request=lambda person:own("SELECT public.request_scansafe_remove_member('"+person+"','Synthetic removal reason')")
 deny('representative removal denied',lambda:request(representative))
 deny('foreign household removal denied',lambda:request(other_id))
 deny('anonymous removal list denied',lambda:sql("SET ROLE anon; SELECT public.get_scansafe_remove_member_requests()"))
 req=packet(request(target));rid3=req['request_id']
 ok('removal pending without roster change',req['status']=='pending' and sql("SELECT group_size FROM public.evacuee_groups WHERE group_id=1")=='3')
 ok('other household cannot see removal request',json.loads(other('SELECT public.get_scansafe_remove_member_requests()'))['items']==[])
 deny('simultaneous addition denied',lambda:own("SELECT public.request_scansafe_add_member('Competing addition')"))
 deny('duplicate removal denied',lambda:request(target))
 t3=lambda role,action,ver:role(f"SELECT public.transition_scansafe_remove_member({rid3},{ver},'{action}','Fixture review')")
 deny('owner cannot authorize removal',lambda:t3(own,'authorize',1))
 deny('cannot submit removal before permission',lambda:t3(own,'submit',1))
 deny('other household cannot cancel removal',lambda:t3(other,'cancel',1))
 ok('admin authorizes removal',packet(t3(staff,'authorize',1))['status']=='authorized')
 ok('owner confirms removal',packet(t3(own,'submit',2))['status']=='submitted')
 rc="""'{"identity":true,"household":true,"no_operational_history":true,"assistance":true}'::jsonb"""
 ap3=lambda role,ver,ck=rc:role(f"SELECT public.apply_scansafe_remove_member({rid3},{ver},'Synthetic verification',{ck})")
 deny('evacuee final removal denied',lambda:ap3(own,3))
 deny('incomplete removal review denied',lambda:ap3(staff,3,"'{}'::jsonb"))
 deny('stale removal version denied',lambda:ap3(staff,2))
 sql('INSERT INTO public.scan_logs VALUES(1)')
 deny('new operational history blocks final removal',lambda:ap3(staff,3))
 sql('DELETE FROM public.scan_logs WHERE barcode_id=1')
 before_ids=sql("SELECT string_agg(person_id::text,chr(44) ORDER BY person_id) FROM scansafe_private.verified_household_members WHERE group_id=1 AND person_id<>'"+target+"'")
 ok('admin finalizes removal',packet(ap3(staff,3))['status']=='completed')
 ok('household shrinks exactly one',sql("SELECT e.group_size=g.group_size AND g.group_size=2 FROM public.evacuees e JOIN public.evacuee_groups g USING(group_id) WHERE e.evacuee_id=1")=='t')
 ok('survivor IDs unchanged',sql("SELECT string_agg(person_id::text,chr(44) ORDER BY person_id) FROM scansafe_private.verified_household_members WHERE group_id=1")==before_ids)
 ok('removed UUID archived and old roster retained',sql("SELECT count(*) FROM scansafe_private.household_remove_events WHERE removed_person_id='"+target+"'")=='1' and sql("SELECT count(*) FROM scansafe_private.household_roster_members m JOIN scansafe_private.household_roster_submissions s USING(submission_id) WHERE s.evacuee_id=1 AND s.revision=2")=='3')
 ok('historical addition still references archived UUID',sql("SELECT count(*) FROM scansafe_private.household_add_requests WHERE new_person_id='"+target+"'")=='1')
 ok('representative barcode and roster verified',sql("SELECT count(*) FROM public.barcodes WHERE barcode_id=1 AND status='active' AND barcode_value='SYN-1'")=='1' and staff("SELECT scansafe_private.group_suitability(1)->>'roster_state'")=='verified')
 ok('remaining consent mapping retained',sql("SELECT count(*) FROM scansafe_private.member_sms_contacts c JOIN scansafe_private.verified_household_members v ON v.person_id=c.person_id AND v.source_member_id=c.source_member_id AND v.verification_id=c.verification_id")=='1')
 deny('repeated removal denied',lambda:ap3(staff,3))
 # The active household can ask, but authorization is blocked.
 r4=packet(other("SELECT public.request_scansafe_remove_member('"+new_id+"','Active household removal')"))
 deny('active household removal blocked',lambda:staff(f"SELECT public.transition_scansafe_remove_member({r4['request_id']},1,'authorize','Review')"))
 ok('active reservation unaffected',sql("SELECT current_occupancy FROM public.accommodation_spaces WHERE space_id=10")=='2')

finally:
 if started:run('pg_ctl',['-D',str(tmp/'data'),'-m','fast','-w','stop'])
 shutil.rmtree(tmp,ignore_errors=True)
