import './admin-refine.css';
import './evacuee-live.css';
import './announcements.css';
import {useRef,useState} from 'react';
import {Megaphone} from 'lucide-react';
import {Card} from '../../components/UI';
import {AnnouncementTrackingPanel} from '../../components/AnnouncementTrackingPanel';
import {AnnouncementInbox} from '../../components/AnnouncementInbox';
import {AnnouncementSmsMonitor} from '../../components/AnnouncementSmsMonitor';
import {SmsBroadcastPanel} from '../../components/SmsBroadcastPanel';
import {SmsDispatchPanel} from '../../components/SmsPanels';
import {StagedDeliveryPanel} from '../../components/StagedNotificationPanels';
import {notificationStageEnabled} from '../../services/notificationStage';
import {useNotifications} from '../../components/NotificationCenter';
import {announce} from '../../services/communications';
import {backend} from '../../services/supabase';
export default function Announcements({owner,canDecide}:{owner:string;canDecide:boolean}){
 const notices=useNotifications(),[title,T]=useState(''),[body,M]=useState(''),[category,C]=useState('announcement'),[level,L]=useState('info'),[review,R]=useState(false),[busy,B]=useState(false),[uncertain,U]=useState(false),[result,S]=useState('');const lock=useRef(false);
 const changed=()=>{R(false);S('')};
 const refreshed=()=>{notices.refresh();document.dispatchEvent(new Event('scansafe:notification-read'))};
 async function publish(){if(!canDecide||!review||lock.current||uncertain)return;if(!window.confirm('Publish this IN-APP announcement to evacuee accounts? SMS will not be sent by this action.'))return;lock.current=true;B(true);S('');try{const a=await backend().auth.getSession();if(a.error||a.data.session?.user.id!==owner)throw Error('Account changed.');const id=await announce(title,body,'evacuees',level,category);S('Announcement #'+id+' published in the app. No SMS receipt confirmed.');T('');M('');R(false);refreshed()}catch{U(true);S('Publication outcome not confirmed. Check publication tracking before creating another notice.')}finally{lock.current=false;B(false)}}
 return <div className="announcement-workspace"><section className="admin-module-banner"><span className="admin-module-icon"><Megaphone size={27}/></span><div><small className="admin-module-kicker">OFFICIAL SHELTER ADVISORIES</small><h1>Announcements</h1><p>Publish official notices separately from private chat. Track in-app reach and SMS status independently.</p></div></section>{canDecide&&<><SmsBroadcastPanel owner={owner} onPublished={refreshed}/><AnnouncementSmsMonitor owner={owner}/><Card title="Create in-app-only announcement"><p className="notice">Use this fallback for in-app-only publication. For in-app and SMS together, use Compose broadcast. Automatic dispatch requires gateway acceptance and activation.</p><fieldset disabled={busy||uncertain}><label>Title<input maxLength={100} value={title} onChange={e=>{T(e.target.value);changed()}}/></label><label>Message<textarea rows={4} maxLength={1500} value={body} onChange={e=>{M(e.target.value);changed()}}/></label><label>Category<select value={category} onChange={e=>{C(e.target.value);if(e.target.value==='emergency')L('urgent');changed()}}><option value="announcement">General announcement</option><option value="emergency">Emergency advisory</option><option value="accommodation">Accommodation advisory</option></select></label><label>Priority<select disabled={category==='emergency'} value={level} onChange={e=>{L(e.target.value);changed()}}><option value="info">Information</option><option value="warning">Warning</option><option value="urgent">Urgent (acknowledgment required)</option></select></label><p>Audience: evacuee accounts. No accommodation assignment required.</p></fieldset><button disabled={busy||uncertain||!title.trim()||!body.trim()} onClick={()=>R(true)}>Review announcement</button>{review&&<div className="review-block"><h3>{title}</h3><p style={{whiteSpace:'pre-wrap'}}>{body}</p><p>In-app only / {level}</p><button className="primary" disabled={busy||uncertain} onClick={()=>void publish()}>Publish in-app announcement</button></div>}{result&&<p role="status">{result}</p>}</Card><SmsDispatchPanel key={owner} owner={owner} staged={notificationStageEnabled()}/>{notificationStageEnabled()&&<StagedDeliveryPanel owner={owner}/>}</>}<AnnouncementTrackingPanel owner={owner}/><AnnouncementInbox owner={owner} state={notices}/></div>
}
