import {confirmAction} from '../services/actionDialog';
import {TransactionalSmsNotice,transactionalSmsConsentEnabled} from './TransactionalSmsConsent';
import {useEffect,useState,useRef} from 'react';
import {useNavigate,useOutletContext} from 'react-router-dom';
import {notificationDestination,type NoticeDestination} from '../services/notificationNavigation';
import {Bell,AlertTriangle,CheckCircle2,ArrowLeft,ArrowRight,Clock,Info} from 'lucide-react';
import {Badge,Card} from './UI';
import {readNotices,markNotice,acknowledgeNotice,noticeCategory,type Notice} from '../services/communications';
import {useMapRead} from '../hooks/useMapRead';
import {loadPreferences} from '../services/preferences';
const eventName='scansafe:notification-read';
const urgent=(i:Notice)=>i.category==='emergency'||i.notification_level==='urgent';
const date=(s:string)=>Number.isFinite(Date.parse(s))?new Date(s).toLocaleString('en-PH',{timeZone:'Asia/Manila',dateStyle:'medium',timeStyle:'short'}):'Not recorded';
export function useNotifications(){
 const state=useMapRead(readNotices,3000,true,'notices',true);
 useEffect(()=>{const refresh=()=>state.refresh();document.addEventListener(eventName,refresh);return()=>document.removeEventListener(eventName,refresh)},[state.refresh]);
 return state;
}
export function NotificationList({state,owner,compact=false,evacuee=false,onDestination,onNavigate,focusId}:{state:ReturnType<typeof useNotifications>;owner:string;compact?:boolean;evacuee?:boolean;onDestination?:(d:NoticeDestination)=>void;onNavigate?:()=>void;focusId?:number}){
 const navigate=useNavigate(),focused=useRef<number|null>(null),detailRef=useRef<HTMLDivElement>(null);
 const [filter,F]=useState('all'),[category,C]=useState('all'),[search,Q]=useState(''),[selected,S]=useState<number|null>(null),[error,E]=useState(''),[busy,B]=useState(false);const lock=useRef(false);
 const highlight=loadPreferences(owner).emergencyHighlight;
 const items=state.data?.owner_id===owner?state.data.items:[];
 const rows=items.filter(i=>(category==='all'||noticeCategory(i)===category)&&(i.title+' '+i.message).toLowerCase().includes(search.trim().toLowerCase())&&(filter==='all'||(filter==='unread'?!i.is_read:filter==='ack'?i.requires_ack&&!i.acknowledged_at:urgent(i))));
 const item=items.find(i=>Number(i.notification_id)===selected);
 const counts=state.data?.owner_id===owner?state.data:null;
 const destination=item?notificationDestination(item,evacuee):null;
 useEffect(()=>{if(selected!==null&&!compact&&window.matchMedia('(max-width:767px)').matches)detailRef.current?.scrollIntoView({block:'start'})},[selected,compact]);
 function goTo(d:NoticeDestination){if(state.error||state.data?.owner_id!==owner||busy)return;if(evacuee){if(d.portalPage)onDestination?.(d)}else if(d.staffPath){onNavigate?.();navigate(d.staffPath)}}
 async function open(i:Notice){
 if(lock.current||state.error||state.data?.owner_id!==owner)return;
 S(Number(i.notification_id));E('');if(i.is_read)return;
 lock.current=true;B(true);
 try{await markNotice(Number(i.notification_id),owner);document.dispatchEvent(new Event(eventName))}
 catch(e){E(e instanceof Error?e.message:'Read status not confirmed.')}
 finally{lock.current=false;B(false)}
 }
 useEffect(()=>{if(!focusId||focused.current===focusId||state.error||busy)return;const target=items.find(n=>Number(n.notification_id)===focusId);if(target){focused.current=focusId;void open(target)}},[focusId,items,state.error,busy]);
 async function acknowledge(i:Notice){
 if(lock.current||state.error||state.data?.owner_id!==owner||!i.requires_ack||i.acknowledged_at)return;
 if(!(await confirmAction('Confirm that you have read this alert? This does not confirm that you are safe or that any requested action has been completed.')))return;
 lock.current=true;B(true);E('');
 try{await acknowledgeNotice(i,owner);document.dispatchEvent(new Event(eventName))}
 catch(e){E(e instanceof Error?e.message:'Acknowledgment not confirmed. Check the automatically updated status before retrying.')}
 finally{lock.current=false;B(false)}
 }
 const unreadLoaded=items.filter(i=>!i.is_read);
 const [bulkNote,BN]=useState('');
 async function markLoaded(){
  if(lock.current||state.error||state.data?.owner_id!==owner||!unreadLoaded.length)return;
  if(!(await confirmAction('Mark '+unreadLoaded.length+' loaded notifications as read? Required alert acknowledgments remain separate.')))return;
  lock.current=true;B(true);BN('');let completed=0;
  try{for(const i of unreadLoaded){await markNotice(Number(i.notification_id),owner);completed++}BN(completed+' loaded notifications marked as read. Alert acknowledgments unchanged.')}
  catch{BN(completed+' read updates confirmed before an error. Remaining unread notices will update automatically.')}
  finally{lock.current=false;B(false);document.dispatchEvent(new Event(eventName))}
 }
 const detail=item?<div className="notice-detail" ref={detailRef}><div className="notice-detail-top"><Badge value={item.is_read?'Read':'Unread'}/><Badge value={item.notification_level}/></div><h2>{item.title}</h2><p className="notice-meta"><Clock size={14}/>{date(item.created_at)} · {item.category}</p><p className="notice-message">{item.message}</p>{evacuee&&transactionalSmsConsentEnabled&&item.title==="Transactional SMS Consent Request"&&<TransactionalSmsNotice key={item.notification_id} noticeId={Number(item.notification_id)} owner={owner}/>}{destination&&(!evacuee||onDestination)&&<div className="notice-destination"><button type="button" className="primary notice-go" disabled={busy||!!state.error} onClick={()=>goTo(destination)}>{destination.label}<ArrowRight size={17}/></button></div>}{item.requires_ack&&<div className="notice"><p>{item.acknowledged_at?"Acknowledged "+date(item.acknowledged_at):"Acknowledgment required — opening does not acknowledge this alert."}</p>{!item.acknowledged_at&&<button type="button" className="primary" disabled={busy||!!state.error} onClick={()=>void acknowledge(item)}>Acknowledge alert</button>}</div>}{busy&&<p role="status">Confirming read status…</p>}{error&&<><p role="alert">{error}</p><button disabled={busy||!!state.error} onClick={()=>void open(item)}>Retry marking as read</button></>}</div>:<div className="notice-empty"><Bell size={32}/><strong>Select a notification</strong><p>Read shelter updates and official announcements.</p></div>;
 const list=<><div className="needs-filters"><label>Category<select value={category} onChange={e=>C(e.target.value)}><option value="all">All categories</option><option value="alerts">Urgent alerts</option><option value="announcements">Announcements</option><option value="accommodation">Accommodation</option><option value="updates">System and other updates</option></select></label><label>Search loaded notices<input value={search} onChange={e=>Q(e.target.value)} placeholder="Search title or message"/></label></div><div className="notice-tabs">{[['all','All',counts?.total_count],['unread','Unread',counts?.unread_count],['ack','Needs acknowledgment',counts?.pending_ack_count],['emergency','Emergency',counts?items.filter(urgent).length:undefined]].map(([f,t,n])=><button key={String(f)} aria-pressed={filter===f} onClick={()=>F(String(f))}>{t} ({n??'—'})</button>)}</div><div className="notice-rows" style={{maxHeight:compact?320:520}}>{rows.slice(0,compact?8:undefined).map(i=><button type="button" key={i.notification_id} disabled={busy||!!state.error} onClick={()=>void open(i)} aria-pressed={selected===Number(i.notification_id)} className={'notice-row '+(!i.is_read?'unread ':'')+(highlight&&urgent(i)?'urgent ':'')}><span className="notice-icon">{urgent(i)?<AlertTriangle size={18}/>:<Bell size={18}/>}</span><span className="notice-copy"><strong>{i.title}</strong><span>{i.message}</span><small>{date(i.created_at)}{i.requires_ack?(i.acknowledged_at?" / Acknowledged":" / Acknowledgment required"):""}</small></span>{!i.is_read&&<span className="notice-dot" aria-label="Unread"/>}</button>)}{!rows.length&&<p className="dashboard-empty">{state.loading&&!counts?'Loading notifications…':state.error?'Notifications unavailable.':'No matching notifications.'}</p>}</div>{counts?.has_more&&<p className="muted">Showing up to 50 notifications, pending acknowledgments first. Category/search filters and emergency count cover loaded items only.</p>}</>;
 return <div className={compact?'notice-compact':'notification-workspace'}><div className="dashboard-toolbar"><span className="map-live-label">{counts?(counts.pending_ack_count??0)+' pending acknowledgment / '+counts.unread_count+' unread · '+counts.total_count+' total':'No confirmed count'}</span><span className="map-live-label" role="status"><span className={state.error||!counts?'offline-dot':'live-dot'}/>{state.error?'Reconnecting automatically':counts?'Auto-sync every 3s':'Connecting...'}</span></div>{state.error&&<p role="alert" className="notice">{state.error} {counts?'Last confirmed notifications shown.':''}</p>}{evacuee&&!compact&&<div className="ev-notice-bulk"><button disabled={busy||!!state.error||!unreadLoaded.length} onClick={()=>void markLoaded()}><CheckCircle2 size={16}/> Mark loaded unread as read ({unreadLoaded.length})</button><small>Reading is not acknowledgment.</small>{bulkNote&&<span role="status">{bulkNote}</span>}</div>}{compact?(item?<><button onClick={()=>{S(null);E('')}}><ArrowLeft size={15}/>All notifications</button>{detail}</>:list):<><div className="notification-grid"><Card title="Inbox">{list}</Card><Card title="Notification details">{detail}</Card></div><Card title="Official announcements"><div className="notification-announcements">{items.filter(i=>i.category==='announcement'||i.category==='emergency').slice(0,4).map(i=><button key={i.notification_id} disabled={busy||!!state.error} onClick={()=>void open(i)}><span className="notice-icon">{urgent(i)?<AlertTriangle size={18}/>:<Info size={18}/>}</span><strong>{i.title}</strong><small>{date(i.created_at)}</small></button>)}</div>{!items.some(i=>i.category==='announcement'||i.category==='emergency')&&<p className="dashboard-empty">No announcements in the retrieved notifications.</p>}</Card></>}</div>
}
export default function Notifications({owner}:{owner:string}){const state=useOutletContext<ReturnType<typeof useNotifications>>();return <><div className="dashboard-toolbar"><div><p className="muted">Account-specific shelter updates, requests and announcements.</p><small>Automatic updates every 3 seconds · Read status confirmed by server</small></div></div><Card title="Notification center"><NotificationList state={state} owner={owner}/></Card></>}



