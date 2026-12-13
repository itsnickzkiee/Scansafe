import {Card,Table} from './UI';
import {useMapRead} from '../hooks/useMapRead';
import {readCapacityAdvisory} from '../services/capacityAdvisory';
export function CapacityAdvisoryPanel({interval=15000}:{interval?:number}){
 const s=useMapRead(readCapacityAdvisory,interval),d=s.error?null:s.data;
 return <Card title="Shared capacity advisory" action={<button disabled={s.loading} onClick={s.refresh}>Refresh advisory</button>}>{s.error?<p role="alert">{s.error} Check live data before allocation.</p>:!d?<p>Checking shared threshold...</p>:<><p>Administrator-configured advisory threshold: <strong>{d.advisory_percent}%</strong> reserved.</p><p>{d.spaces.length} of {d.active_count} active spaces meet or exceed the advisory.</p>{d.spaces.length>0&&<Table headers={['Space','Reserved / capacity','Reserved %']} rows={d.spaces.map(x=>[x.space_name+' ('+x.space_code+')',x.reserved+' / '+x.capacity,(100*x.reserved/x.capacity).toFixed(1)+'%'])}/>}<p className="muted">This shared advisory uses reserved slots, not confirmed physical attendance. Original map color bands, backend space statuses and allocation eligibility rules remain separate.</p>{s.updated&&<small>Last confirmed: {new Date(s.updated).toLocaleTimeString()}</small>}</>}</Card>
}

