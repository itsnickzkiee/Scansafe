import {useState} from 'react';
import {Card,Table,Badge} from './UI';
import {useMapRead} from '../hooks/useMapRead';
import {readAttendanceBoard} from '../services/attendanceBoard';

const time=(s:string)=>new Date(s).toLocaleString('en-PH',{timeZone:'Asia/Manila',dateStyle:'medium',timeStyle:'short'});
const PAGE=20;

export function AttendanceBoardPanel(){
 const live=useMapRead(readAttendanceBoard,5000,true,'household,operations',true);
 const [search,Search]=useState(''),[kind,Kind]=useState<'all'|'arrival'|'departure'>('all'),[page,Page]=useState(0);
 const q=search.trim().toLowerCase();
 const households=(live.data?.households??[]).filter(h=>!q||h.representative.toLowerCase().includes(q)||h.members.some(m=>m.name.toLowerCase().includes(q)));
 const events=(live.data?.events??[]).filter(e=>(kind==='all'||e.kind===kind)&&(!q||e.representative.toLowerCase().includes(q)||e.member_name.toLowerCase().includes(q)));
 const pages=Math.max(1,Math.ceil(events.length/PAGE)),current=Math.min(page,pages-1);
 const present=households.reduce((n,h)=>n+h.members.length,0);
 return <>
  <Card title="Present evacuees" action={<span className="map-live-label" role="status">{live.error?'Reconnecting':'Auto-sync every 5s'}</span>}>
   <label>Search name<input value={search} onChange={e=>{Search(e.target.value);Page(0)}} placeholder="Representative or member"/></label>
   {live.error?<p role="alert">{live.error}</p>:!live.data?<p>Loading attendance records...</p>:<>
    <p className="muted">{present} person(s) inside from {households.length} household(s).</p>
    {households.map(h=><details key={h.key} className="review-block"><summary><strong>{h.representative}</strong> / Household #{h.group_id} · {h.members.length} inside · {h.space??'Accommodation pending'}</summary>
     <Table headers={['Member','Relationship','Time in']} rows={h.members.map(m=>[m.name,m.relationship,time(m.arrived_at)])}/>
    </details>)}
   </>}
  </Card>
  <Card title="Attendance history" action={<select aria-label="History type" value={kind} onChange={e=>{Kind(e.target.value as typeof kind);Page(0)}}><option value="all">All records</option><option value="arrival">Check-in and re-entry</option><option value="departure">Check-out</option></select>}>
   {live.error?<p role="alert">{live.error}</p>:!live.data?<p>Loading history...</p>:!events.length?<p>No attendance records.</p>:<>
    <Table headers={['Time','Member','Representative','Accommodation','Action']} rows={events.slice(current*PAGE,(current+1)*PAGE).map(e=>[time(e.event_at),e.member_name,e.representative,e.space??'Not assigned',<Badge value={e.kind==='arrival'?'Checked in':'Checked out'}/>])}/>
    <div className="toolbar"><button type="button" disabled={current===0} onClick={()=>Page(current-1)}>Previous</button><span>Page {current+1} of {pages}</span><button type="button" disabled={current>=pages-1} onClick={()=>Page(current+1)}>Next</button></div>
    <p className="muted">Shows up to the latest {live.data.limit} server-recorded events.</p>
   </>}
  </Card>
 </>;
}
