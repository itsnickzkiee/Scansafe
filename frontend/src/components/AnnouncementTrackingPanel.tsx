import {useMapRead} from '../hooks/useMapRead';
import {Card,Table} from './UI';
import {readAnnouncementTracking} from '../services/communications';
export function AnnouncementTrackingPanel({owner,active=true}:{owner:string;active?:boolean}){
 const {data,error,loading,refresh}=useMapRead(readAnnouncementTracking,3000,active,'notices',true);
 const rows=data?.viewer_id===owner&&!error?data.publications:[];
 return <Card title="Announcement reach & acknowledgment" action={<span className="map-live-label">{error?"Reconnecting":loading?"Checking records":"Auto-sync every 3s"}</span>}><p className="muted">Intended accounts are counted at publication. Opened means in-app read recorded; acknowledgment is an explicit recipient action. Neither proves push/SMS delivery or safety. New accounts may view announcements but are not included in past publication counts.</p>{error?<p role="alert">{error}</p>:!data?<p>Loading tracking...</p>:<><Table headers={['Announcement','Audience','Severity','Intended','Opened','Acknowledged','Awaiting acknowledgment']} rows={rows.map(p=>[p.title+' (#'+p.notification_id+')',p.audience,p.notification_level,p.intended_count,p.opened_count,p.requires_ack?p.acknowledged_count:'Not required',p.requires_ack?p.intended_count-p.acknowledged_count:'Not required'])}/>{!rows.length&&<p>No tracked publications yet. Existing notifications were preserved without retroactive recipient estimates.</p>}<small>Most recent 100 publications.</small></>}</Card>
}

