import {Card} from './UI';
import {useMapRead} from '../hooks/useMapRead';
import {readAttendanceCapacity} from '../services/attendanceCapacity';
export function AttendanceCapacityPanel({spaceId,interval=15000}:{spaceId?:number;interval?:number}){
 const state=useMapRead(readAttendanceCapacity,interval),d=state.data,s=spaceId==null?d:d?.spaces.find(x=>Number(x.space_id)===Number(spaceId));
 return <Card title={spaceId==null?'Physical attendance and reservations':'Selected space attendance'} action={<button onClick={state.refresh} disabled={state.loading}>Refresh</button>}>{state.error?<p role="alert">{state.error} No current attendance count confirmed.</p>:!s?<p>{state.loading?'Loading attendance...':'Attendance unavailable.'}</p>:<><div className="household-summary"><div><small>Reserved slots</small><strong>{s.reserved_capacity}</strong></div><div><small>Confirmed present</small><strong>{s.confirmed_present}</strong></div><div><small>Unverified reserved slots</small><strong>{s.unknown_reserved_slots}</strong></div></div>{s.unknown_reserved_slots>0&&<p className="notice">Legacy or unreconciled reservations have unknown physical attendance. Confirmed present is a lower bound, not the total shelter headcount.</p>}{d?.spaces.some(x=>x.reservation_mismatch)&&<p role="alert">Reservation totals require reconciliation. Do not infer attendance from capacity.</p>}<p className="muted">Individual arrivals minus departures in the active operation. Whole-household reservations remain until group release.</p></>}</Card>
}

