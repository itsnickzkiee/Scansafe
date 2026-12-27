import './admin-refine.css';
import './evacuee-live.css';
import {ManagedStageScanner} from '../../components/ManagedStagePanels';
import {CapacityAdvisoryPanel} from '../../components/CapacityAdvisoryPanel';
import {useState,useEffect,useRef} from 'react';
import {Link} from 'react-router-dom';
import {RefreshCw,ChevronRight,Search,Bell} from 'lucide-react';
import {Badge} from '../../components/UI';
import {PageHead,StatStrip,Collapse,initials,clock} from '../../components/PageKit';
import {readReservationSnapshot} from '../../services/reservations';
import {ReservationIntegrityPanel} from '../../components/ReservationIntegrityPanel';

import {useMapRead} from '../../hooks/useMapRead';
import {AttendanceCapacityPanel} from '../../components/AttendanceCapacityPanel';
import {readAttendanceCapacity,matchAttendanceToReservations} from '../../services/attendanceCapacity';
import {AssignmentPanel} from '../../components/AssignmentPanel';
import {ExploreFloorPlan,MapLegend,zones,mapCode,spaceStatus} from '../../components/StaticFloorPlan';
import {readMapOccupants,checkedIn} from '../../services/mapOccupants';
export default function Accommodation(){
 const [id,setId]=useState('A1'),[q,Q]=useState(''),[filter,F]=useState(''),[override,O]=useState(false);
 const reservationState=useMapRead(readReservationSnapshot,5000,true,'household,operations',true),occupants=useMapRead(readMapOccupants,5000,true,'household,operations',true),attendanceState=useMapRead(readAttendanceCapacity,5000,true,'household,operations',true); const {loading,refresh,updated}=reservationState; const data=!reservationState.error&&reservationState.data?.consistent?reservationState.data.spaces:null; const error=reservationState.error||(reservationState.data&&!reservationState.data.consistent?'Reservation ledger requires reconciliation. Allocation tools disabled.':'');

 const attendance=attendanceState.error||reservationState.error?null:matchAttendanceToReservations(attendanceState.data,reservationState.data); const attendanceBySpace=new Map(attendance?.spaces.map(s=>[s.space_id,s]));
 const active=(data??[]).filter(s=>s.status!=='inactive'),spaces=active.filter(s=>s.is_primary),mapped=spaces.filter(s=>zones.some(z=>z[0]===mapCode(s.space_code)));
 const shelters=new Set(mapped.map(s=>String(s.shelter_id)));
 const matches=mapped.filter(s=>mapCode(s.space_code)===id);
 const selected=shelters.size===1&&matches.length===1?matches[0]:undefined;
 const capacity=active.reduce((n,s)=>n+Number(s.capacity),0),occupied=active.reduce((n,s)=>n+Number(s.current_occupancy),0);
 const people=selected?(occupants.data??[]).filter(o=>String(o.space_id)===String(selected.space_id)):[];
 const rows=spaces.filter(s=>(!filter||spaceStatus(s)===filter)&&[s.space_code,s.space_name,zones.find(z=>z[0]===mapCode(s.space_code))?.[5]].join(' ').toLowerCase().includes(q.toLowerCase()));
 const tones:Record<string,string>={'Available':'#15803d','Near capacity':'#d97706','Critical capacity':'#dc2626','Full':'#991b1b','Non-assignable':'#94a3b8'};
 // Household name search and new check-in highlight, both from the live occupant list.
 const [find,setFind]=useState(''),[arrived,setArrived]=useState<{code:string;name:string}|null>(null);
 const seen=useRef<Set<string>|null>(null),flash=useRef<number|undefined>(undefined);
 const codeOfSpace=(spaceId:unknown)=>mapCode(mapped.find(s=>String(s.space_id)===String(spaceId))?.space_code);
 useEffect(()=>{
  if(!occupants.data||occupants.error||!mapped.length)return;
  const present=occupants.data.filter(checkedIn);
  const fresh=seen.current?present.find(o=>!seen.current!.has(String(o.assignment_id))):undefined;
  seen.current=new Set(present.map(o=>String(o.assignment_id)));
  if(!fresh)return;
  setArrived({code:codeOfSpace(fresh.space_id),name:fresh.full_name??'A household'});
  window.clearTimeout(flash.current);
  flash.current=window.setTimeout(()=>setArrived(null),8000);
 },[occupants.data,occupants.error,mapped.length]);
 useEffect(()=>()=>window.clearTimeout(flash.current),[]);
 const needle=find.trim().toLowerCase();
 const hits=needle.length>1&&!occupants.error?(occupants.data??[]).filter(o=>String(o.full_name??'').toLowerCase().includes(needle)&&codeOfSpace(o.space_id)):[];
 const hitCodes=new Set(hits.map(o=>codeOfSpace(o.space_id)));
 const firstHit=hits.length?codeOfSpace(hits[0].space_id):'';
 useEffect(()=>{if(firstHit)setId(firstHit)},[needle,firstHit]);
 const zoneStates=Object.fromEntries(zones.map(([code])=>{const found=mapped.filter(s=>mapCode(s.space_code)===code);const s=!error&&shelters.size===1&&found.length===1?found[0]:undefined;const mark=hitCodes.has(code)?'found' as const:arrived?.code===code?'arrived' as const:undefined;return [code,s?{label:spaceStatus(s),color:tones[spaceStatus(s)]??'#94a3b8',count:s.current_occupancy+'/'+s.capacity,mark}:{label:'Unverified',color:'#94a3b8'}]}));

 const update=()=>{refresh();occupants.refresh();attendanceState.refresh()};
 const zone=zones.find(z=>z[0]===id);
 const cap=Number(selected?.capacity),occ=Number(selected?.current_occupancy),pct=cap>0?Math.round(100*occ/cap):0,state=selected?spaceStatus(selected):'Non-assignable';
 const issue=!!error||!!attendanceState.error;
 const view=(code:string)=>{setId(code);document.querySelector('.pg-map')?.scrollIntoView({behavior:'smooth',block:'start'})};
 return <div className="accommodation-workspace pg" data-map-revision="live-snapshot-v3">
 <PageHead title="Accommodation Map" sub={<>Ground floor, {data?spaces.length+' primary spaces. ':''}{error?'Live data unavailable. ':data?'Ledger matches reservations. ':'Checking records. '}{updated?'Updated '+clock(updated)+'.':''}</>}><button disabled={loading} onClick={update}><RefreshCw size={16}/> Refresh</button><button aria-expanded={override} onClick={()=>O(v=>!v)}>{override?'Close manual assignment':'Manual assignment'}</button></PageHead>
 {error&&<div className="map-data-error" role="alert"><strong>Live map data unavailable</strong><span>{error}{data?" Last confirmed values are retained below; do not use them for allocation.":""}</span><div><button onClick={update}>Retry</button><Link className="button" to="/app/diagnostics">Connection Diagnostics</Link></div></div>}
 <StatStrip items={[{label:'Total capacity',value:data?capacity:'—'},{label:'Reserved',value:data?occupied:'—'},{label:'Present',value:attendance?.confirmed_present??'—',hint:!attendance?'Unverified':attendance.unknown_reserved_slots?'Verified minimum':'Staff-confirmed'},{label:'Remaining',value:data?Math.max(0,capacity-occupied):'—'}]}/>
 {override&&<section className="pg-card"><div className="pg-card-head"><h2>Exceptional manual assignment</h2><button onClick={()=>O(false)}>Close</button></div><div className="pg-card-body"><p className="pg-muted">Use this only when staff intervention is necessary. Normal accommodation happens during barcode check-in.</p>{data&&!error?<AssignmentPanel space={selected} onChanged={update}/>:<p role="alert">Assignment tools are unavailable until live data is confirmed.</p>}</div></section>}
 <div className="pg-map"><section className="pg-card"><div className="pg-card-head"><h2>Ground floor</h2><label className="pg-map-search"><Search size={16} aria-hidden="true"/><input aria-label="Find a household on the map" placeholder="Find a household by name" value={find} onChange={e=>setFind(e.target.value)}/></label></div><div className="pg-card-body">
 {needle.length>1&&<p className="pg-map-note" role="status">{hits.length?hits.slice(0,3).map(o=>o.full_name+' · '+codeOfSpace(o.space_id)).join(', ')+(hits.length>3?' and '+(hits.length-3)+' more':''):'No household with that name has a space.'}</p>}
 {arrived&&<p className="pg-map-note arrived" role="status"><Bell size={15} aria-hidden="true"/> New check-in: {arrived.name}{arrived.code&&' · '+arrived.code}</p>}
 <ExploreFloorPlan selected={id} onSelect={setId} space={selected} zoneStates={zoneStates} expandedButton/>
 <MapLegend/>{shelters.size>1&&<p role="alert">Multiple shelters have matching map zones. Space details cannot be matched unambiguously.</p>}</div></section>
 <div className="pg-map-side">
  <section className="pg-card"><div className="pg-card-body"><div className="pg-space-top"><div><small>{zone?.[5]??'Ground floor'}</small><h2>{selected?.space_name??(id==='ML'?'Main Lobby':'Hallway '+id)}</h2></div>{selected&&<Badge value={state}/>}</div>{selected?<><div className="pg-space-counts">{([['Capacity',cap],['Occupied',occ],['Available',Math.max(0,cap-occ)]] as const).map(([k,v])=><div key={k}><small>{k}</small><strong>{v}</strong></div>)}</div><div className="pg-bar" role="progressbar" aria-label="Recorded occupancy" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.min(100,Math.max(0,pct))}><span style={{width:Math.min(100,Math.max(0,pct))+'%',background:tones[state]}}/></div><p className="pg-muted pg-space-pct">{pct}% occupied</p></>:<p className="pg-muted">Live space data unavailable or ambiguous. No capacity is assumed.</p>}</div></section>
  <section className="pg-card"><div className="pg-card-head"><h2>Households here</h2>{selected&&occupants.data&&!occupants.error&&<span className="pg-muted">{people.length} group{people.length===1?'':'s'}</span>}</div>{!selected?<p className="pg-empty">Selected space data unavailable.</p>:occupants.error?<p className="pg-empty" role="alert">{occupants.error}</p>:!occupants.data?<p className="pg-empty">Loading occupants…</p>:people.length?<div className="pg-households">{people.map(o=><div key={o.assignment_id}><span className="pg-avatar" aria-hidden="true">{initials(o.full_name??'?')}</span><span><strong>{o.full_name}</strong><small>Group of {o.group_size??'unknown'}{o.arrival_time?', arrived '+new Date(o.arrival_time).toLocaleString('en-PH',{timeZone:'Asia/Manila',month:'short',day:'numeric',hour:'numeric',minute:'2-digit'}):''}</small></span><Badge value={checkedIn(o)?'Group arrival recorded':'Reserved'}/></div>)}</div>:<p className="pg-empty">No active assignments for this space.</p>}</section>
  <Collapse title="All spaces" note={data?spaces.length+' primary spaces':'Database records unavailable'}><input aria-label="Search space or location" placeholder="Search space or location" value={q} onChange={e=>Q(e.target.value)}/><select aria-label="Filter status" value={filter} onChange={e=>F(e.target.value)}><option value="">All statuses</option>{['Available','Near capacity','Critical capacity','Full','Non-assignable'].map(o=><option key={o}>{o}</option>)}</select>{data?<div className="pg-space-list">{rows.map(s=><button type="button" key={s.space_id} disabled={shelters.size!==1||mapped.filter(m=>mapCode(m.space_code)===mapCode(s.space_code)).length!==1} aria-pressed={mapCode(s.space_code)===id} onClick={()=>view(mapCode(s.space_code))}><span><strong>{s.space_name}</strong><small>{zones.find(z=>z[0]===mapCode(s.space_code))?.[5]??'Not mapped'} · {s.current_occupancy}/{s.capacity} reserved · {attendanceBySpace.get(s.space_id)?.confirmed_present??'Unverified'} present</small></span><Badge value={spaceStatus(s)}/><ChevronRight size={15} aria-hidden="true"/></button>)}{!rows.length&&<p className="pg-empty">No spaces match.</p>}</div>:<p>Database records unavailable.</p>}</Collapse>
  <Collapse title="Reservation and capacity checks" alert={issue} note={issue?'Needs attention':reservationState.data?'No issues':'Checking…'}><ReservationIntegrityPanel state={reservationState}/><AttendanceCapacityPanel attendance={attendance} loading={attendanceState.loading||loading} error={attendanceState.error||error}/>{selected&&<AttendanceCapacityPanel attendance={attendance} spaceId={Number(selected.space_id)} loading={attendanceState.loading||loading} error={attendanceState.error||error}/>}<CapacityAdvisoryPanel interval={5000}/><p className="pg-muted">Reservations are separate from physical attendance. Accommodation is normally assigned during barcode check-in by the active allocation algorithm.</p></Collapse>
 </div></div>
 <ManagedStageScanner/></div>
}
