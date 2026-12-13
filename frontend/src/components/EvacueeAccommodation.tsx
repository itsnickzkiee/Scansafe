import {useEffect,useState} from 'react';
import {Building2,MapPin,Users,RefreshCw,Map as MapIcon,ShieldCheck,Info,Search} from 'lucide-react';
import {Card,Badge,Table,asset} from './UI';
import {ExploreFloorPlan,SpaceDetail,MapLegend,mapCode,zones,spaceStatus} from './StaticFloorPlan';
import {useMapRead} from '../hooks/useMapRead';
import {readMap,type Account} from '../services/evacuee';
import type {LiveSpace} from '../services/supabase';

const valid=(s:LiveSpace)=>Number.isSafeInteger(Number(s.capacity))&&Number(s.capacity)>=0&&Number.isSafeInteger(Number(s.current_occupancy))&&Number(s.current_occupancy)>=0;
const remaining=(s:LiveSpace)=>s.status==='inactive'||!valid(s)?0:Math.max(0,Number(s.capacity)-Number(s.current_occupancy));
export function EvacueeAccommodation({account}:{account:Account}){
 const state=useMapRead(readMap,5000,true,'household,operations',true);
 const own=account.evacuee?.approval_status==='approved'&&account.assignment?.assignment_status==='active'&&account.space&&String(account.space.space_id)===String(account.assignment.space_id)?account.space:null;
 const ownCode=own?mapCode(own.space_code):undefined;
 const [id,S]=useState(ownCode??'A1'),[show,Show]=useState(true),[query,Q]=useState('');
 useEffect(()=>{if(ownCode&&zones.some(z=>z[0]===ownCode))S(ownCode)},[ownCode]);
 const spaces=state.error?[]:(state.data??[]),shelters=new Set(spaces.map(s=>String(s.shelter_id)));
 const scoped=own?spaces.filter(s=>String(s.shelter_id)===String(own.shelter_id)):shelters.size===1?spaces:[];
 const designated=(s:LiveSpace)=>s.is_primary&&s.space_type!=='overflow_room'&&s.status!=='inactive';
 const mapped=scoped.filter(s=>designated(s)&&zones.some(z=>z[0]===mapCode(s.space_code)));
 const byCode=(code:string)=>{const list=mapped.filter(s=>mapCode(s.space_code)===code);return list.length===1&&valid(list[0])?list[0]:undefined};
 const matchingOwn=ownCode?byCode(ownCode):undefined;
 const highlight=matchingOwn&&own&&String(matchingOwn.space_id)===String(own.space_id)?ownCode:undefined;
 const selected=byCode(id);
 const list=(own?scoped:spaces).filter(designated).filter(s=>[s.space_name,s.space_code,s.space_type].join(' ').toLowerCase().includes(query.trim().toLowerCase()));
 function locate(){if(highlight){S(highlight);Show(true)}}
 const tones:Record<string,string>={Available:'#15803d','Near capacity':'#d97706','Critical capacity':'#dc2626',Full:'#991b1b','Non-assignable':'#94a3b8'};
 const zoneStates=Object.fromEntries(zones.map(z=>{const s=byCode(z[0]);return [z[0],s?{label:spaceStatus(s),color:tones[spaceStatus(s)]??'#94a3b8'}:{label:'Unverified',color:'#94a3b8'}]}));
 return <div className="ev-room-live">
 <section className="ev-room-hero"><div className="ev-room-photo" style={{backgroundImage:'url("'+asset('pdm-building.jpg')+'")'}} role="img" aria-label="Pambayang Dalubhasaan ng Marilao reference photograph"/><div className="ev-room-hero-copy"><span className="ev-room-kicker"><Building2 size={16}/> ACCOMMODATION</span><h1>My accommodation</h1><p>View your recorded assignment and explore the original ground-floor plan.</p><Badge value={own?'Assigned':'No active assignment'}/><p className="ev-room-note"><ShieldCheck size={16}/> Assignment is not proof of physical check-in.</p></div></section>
 <div className="ev-room-summary"><section><Building2 size={23}/><div><small>Assigned shelter</small><strong>{own?(account.shelter?.shelter_name??'Shelter recorded'):'Not assigned'}</strong></div></section><section><MapPin size={23}/><div><small>Assigned space</small><strong>{own?.space_name??'Not assigned'}</strong>{own&&<small>{own.space_code}</small>}</div></section><section><Users size={23}/><div><small>Registered household</small><strong>{account.evacuee?.group_size??'Not recorded'}</strong><small>Not actual attendance</small></div></section></div>
 <Card title="Accommodation map" action={<div className="ev-room-tools"><button onClick={state.refresh} disabled={state.loading}><RefreshCw size={16}/> Refresh</button>{highlight&&<button className="primary" onClick={locate}><MapPin size={16}/> Locate my space</button>}</div>}><div className="ev-room-map-top"><div><strong>Ground-floor plan</strong><p>Tap a hallway or Main Lobby to inspect the recorded capacity. Ask authorized staff for directions.</p></div><label className="ev-room-toggle"><input type="checkbox" checked={show} onChange={e=>Show(e.target.checked)}/> Show map</label></div>
 {state.error?<p role="alert" className="ev-room-warning">Live map unavailable. Previously recorded capacity is not shown. Refresh when connected.</p>:state.loading&&!state.data?<p role="status">Loading live availability…</p>:<p className="ev-room-update" role="status">{state.updated?'Last successful refresh: '+new Date(state.updated).toLocaleTimeString('en-PH',{timeZone:'Asia/Manila'}):'Awaiting live map data'}{state.loading?' · Refreshing…':''}</p>}
 {!state.error&&spaces.length>0&&!scoped.length&&<p className="ev-room-warning">Multiple shelters are present. The original floor plan cannot be matched to a single shelter.</p>}
 {own&&!highlight&&<p className="ev-room-warning">Your assigned space is not confirmed as a selectable zone on this plan. Ask staff for its location.</p>}
 {show&&<div className="ev-room-grid"><div className="ev-room-map"><ExploreFloorPlan selected={id} onSelect={S} ownCode={highlight} space={selected} zoneStates={zoneStates} expandedButton/></div><div className="ev-room-info"><section className="ev-room-detail"><h3>Selected space</h3><SpaceDetail space={selected} code={id}/>{highlight===id&&<p className="ev-room-assigned"><MapPin size={16}/> Assigned to your household</p>}</section><section className="ev-room-detail"><h3>Capacity legend</h3><MapLegend/><div className="ev-room-unknown"><span/> Unverified / no current data</div></section></div></div>}</Card>
 <Card title="Space availability" action={<label className="ev-room-search"><Search size={16}/><input aria-label="Search accommodation spaces" placeholder="Find a space…" value={query} onChange={e=>Q(e.target.value)}/></label>}>
 <p className="muted">Designated evacuation spaces only. Classrooms are shown for floor-plan reference, not accommodation. Availability is not a reservation; assignments are managed by authorized personnel.</p>
 {state.error||!state.data?<p>Availability unavailable.</p>:list.length?<Table headers={['Space','Capacity','Recorded occupancy','Remaining','Status']} rows={list.map(s=>[<span key={s.space_id}><strong>{s.space_name}</strong>{own&&String(own.space_id)===String(s.space_id)&&<small className="ev-room-own">Your assignment</small>}</span>,valid(s)?s.capacity:'Unverified',valid(s)?s.current_occupancy:'Unverified',valid(s)?remaining(s):'Unverified',<Badge key={s.space_id} value={valid(s)?spaceStatus(s):'Unverified'}/>])}/>:<p>No matching spaces.</p>}</Card>
 <div className="ev-room-note"><Info size={17}/> Floor plan is a reference, not an emergency navigation tool. Follow shelter personnel instructions.</div>
 </div>
}
