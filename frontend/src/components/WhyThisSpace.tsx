import type {HouseholdLookup} from '../services/householdAttendance';
import './whyThisSpace.css';

/* Shown only for an allocation the ILP service just made on this screen. Manual, split and
   transferred placements follow other rules, so this explanation must not appear for them. */
export const allocationKey=(p:HouseholdLookup)=>[p.group_id,p.operation_id,p.space_name].join(':');

export function WhyThisSpace({size}:{size:number}){
 return <aside className="why-space" aria-label="Why this area was assigned"><strong>Why this area?</strong><ul>
  <li>The whole household ({size}) fits here.</li>
  <li>It passed the capacity and accessibility check.</li>
  <li>Regular areas are filled before overflow.</li>
  <li>Accessible spaces are kept for households that need them, when possible.</li>
 </ul></aside>;
}
