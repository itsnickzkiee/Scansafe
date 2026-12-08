import {Card} from './UI';
import type {ReservationSnapshot} from '../services/reservations';
type State={data:ReservationSnapshot|null;error:string;loading:boolean;refresh:()=>void};
export function ReservationIntegrityPanel({state}:{state:State}){
 const d=state.data;
 return <Card title="Reservation reconciliation" action={<button onClick={state.refresh} disabled={state.loading}>Refresh</button>}>
 {state.error?<p role="alert">{state.error} No current reservation totals confirmed.</p>:!d?<p>{state.loading?'Checking reservation ledger...':'Reservation data unavailable.'}</p>:<>
 <div className="household-summary"><div><small>Whole-household slots</small><strong>{d.whole_reserved}</strong></div><div><small>Split placement slots</small><strong>{d.split_reserved}</strong></div><div><small>Distinct households</small><strong>{d.households}</strong></div></div>
 {d.consistent?<p className="success-note" role="status">Stored occupancy matches the reservation ledger.</p>:<p role="alert">Reconciliation required: {d.mismatched_spaces} space mismatches, {d.invalid_rows} invalid reservation rows, {d.conflicting_groups} conflicting households. Do not use these totals for allocation.</p>}
 <p className="muted">Reservations are not confirmed physical attendance. Live split reservation writes remain disabled; saved proposals do not reserve capacity.</p>
 </>}
 </Card>
}
