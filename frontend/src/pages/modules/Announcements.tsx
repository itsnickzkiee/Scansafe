import {confirmAction} from '../../services/actionDialog';
import './admin-refine.css';
import './evacuee-live.css';
import './announcements.css';
import {useEffect,useRef,useState} from 'react';
import {useLocation,useOutletContext} from 'react-router-dom';
import {PageHead} from '../../components/PageKit';
import {Card} from '../../components/UI';
import {AnnouncementTrackingPanel} from '../../components/AnnouncementTrackingPanel';
import {AnnouncementInbox} from '../../components/AnnouncementInbox';
import {AnnouncementPushMonitor} from '../../components/AnnouncementPushMonitor';
import {AnnouncementSmsMonitor} from '../../components/AnnouncementSmsMonitor';
import {TransactionalSmsMonitor} from '../../components/TransactionalSmsMonitor';
import {transactionalSmsConsentEnabled} from '../../components/TransactionalSmsConsent';
import {SmsBroadcastPanel} from '../../components/SmsBroadcastPanel';
import {SmsDispatchPanel} from '../../components/SmsPanels';
import {StagedDeliveryPanel} from '../../components/StagedNotificationPanels';
import {notificationStageEnabled} from '../../services/notificationStage';
import {useNotifications} from '../../components/NotificationCenter';
import {announce} from '../../services/communications';
import {backend} from '../../services/supabase';
export default function Announcements({owner,canDecide}:{owner:string;canDecide:boolean}){
 const [noSms,NoSms]=useState(false),[tab,Tab]=useState('compose');const notices=useOutletContext<ReturnType<typeof useNotifications>>(),[otherOpen,OtherOpen]=useState(false),[title,T]=useState(''),[body,M]=useState(''),[category,C]=useState('announcement'),[level,L]=useState('info'),[review,R]=useState(false),[busy,B]=useState(false),[uncertain,U]=useState(false),[result,S]=useState('');const lock=useRef(false);
 const changed=()=>{R(false);S('')};
 const refreshed=()=>{document.dispatchEvent(new Event('scansafe:notification-read'))};
 async function publish(){if(!canDecide||!review||lock.current||uncertain)return;if(!(await confirmAction('Publish this IN-APP announcement to evacuee accounts? SMS will not be sent by this action. Opted-in push may be processed independently.')))return;lock.current=true;B(true);S('');try{const a=await backend().auth.getSession();if(a.error||a.data.session?.user.id!==owner)throw Error('Account changed.');const id=await announce(title,body,'evacuees',level,category);S('Announcement #'+id+' published in the app. No SMS queued by this action.');T('');M('');R(false);refreshed()}catch{U(true);S('Publication outcome not confirmed. Check publication tracking before creating another notice.')}finally{lock.current=false;B(false)}}
 const loc=useLocation();const params=new URLSearchParams(loc.search);const noticeId=Number(params.get('notice'));const focusId=Number.isSafeInteger(noticeId)&&noticeId>0?noticeId:undefined;
 useEffect(()=>{if(focusId||params.get('tab')==='inbox')Tab('inbox')},[loc.key,loc.search]);
 const activeTab=canDecide?tab:(tab==='inbox'?'inbox':'tracking');
 const nav:[string,string][]=canDecide?[['compose','Compose'],['tracking','Reach & acknowledgment'],['delivery','Delivery status'],...(transactionalSmsConsentEnabled?[['transactional','Personal SMS delivery'] as [string,string]]:[]),['inbox','Inbox']]:[['tracking','Reach & acknowledgment'],['inbox','Inbox']];
 return <div className="announcement-workspace pg">
 <PageHead title="Announcements" sub="Official shelter advisories · Barangay Abangan Norte"/>
 <nav className="pg-tabs" aria-label="Announcement sections">{nav.map(([key,label])=><button key={key} type="button" aria-pressed={activeTab===key} onClick={()=>Tab(key)}>{label}</button>)}</nav>
 {canDecide&&<section hidden={activeTab!=='compose'} className="announcement-section">
 <SmsBroadcastPanel owner={owner} onPublished={refreshed} footer={<button type="button" className="pg-textlink" aria-expanded={noSms} onClick={()=>NoSms(v=>!v)}>{noSms?'Hide publish without SMS':'Publish without SMS'}</button>}/>
 {noSms&&<Card title="Compose without SMS"><p className="muted">In-app notices remain available. Android push follows its own consent and dispatch settings.</p><fieldset disabled={busy||uncertain}><label>Title<input maxLength={100} value={title} onChange={e=>{T(e.target.value);changed()}}/></label><label>Message<textarea rows={4} maxLength={1500} value={body} onChange={e=>{M(e.target.value);changed()}}/></label><div className="announcement-form-grid"><label>Category<select value={category} onChange={e=>{C(e.target.value);if(e.target.value==='emergency')L('urgent');changed()}}><option value="announcement">General announcement</option><option value="emergency">Emergency advisory</option><option value="accommodation">Accommodation advisory</option></select></label><label>Priority<select disabled={category==='emergency'} value={level} onChange={e=>{L(e.target.value);changed()}}><option value="info">Information</option><option value="warning">Warning</option><option value="urgent">Urgent (acknowledgment required)</option></select></label></div><p>Audience: evacuee accounts. No accommodation assignment required.</p></fieldset><button disabled={busy||uncertain||!title.trim()||!body.trim()} onClick={()=>R(true)}>Review announcement</button>{review&&<div className="review-block"><h3>{title}</h3><p style={{whiteSpace:'pre-wrap'}}>{body}</p><p>No SMS / {level}</p><button className="primary" disabled={busy||uncertain} onClick={()=>void publish()}>Publish announcement</button></div>}{result&&<p role="status">{result}</p>}</Card>}
 </section>}
 <section hidden={activeTab!=='tracking'} className="announcement-section"><AnnouncementTrackingPanel owner={owner} active={activeTab==='tracking'}/></section>
 {canDecide&&transactionalSmsConsentEnabled&&<section hidden={activeTab!=='transactional'} className="announcement-section"><TransactionalSmsMonitor owner={owner} active={activeTab==='transactional'}/></section>}{canDecide&&<section hidden={activeTab!=='delivery'} className="announcement-section"><AnnouncementSmsMonitor owner={owner} active={activeTab==='delivery'}/><AnnouncementPushMonitor owner={owner} active={activeTab==='delivery'}/><details className="announcement-fallback" onToggle={e=>OtherOpen(e.currentTarget.open)}><summary>Other operational SMS</summary><SmsDispatchPanel key={owner} owner={owner} staged={notificationStageEnabled()} active={activeTab==='delivery'&&otherOpen}/>{notificationStageEnabled()&&<StagedDeliveryPanel owner={owner} active={activeTab==='delivery'&&otherOpen}/>}</details></section>}
 <section hidden={activeTab!=='inbox'} className="announcement-section"><AnnouncementInbox key={focusId?loc.key:'inbox'} owner={owner} state={notices} compactHeader focusId={focusId}/></section>
 </div>
}
