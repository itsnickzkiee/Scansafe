import {useComposerHeight} from '../hooks/useComposerHeight';
import {TypingBubble} from './TypingBubble';
import {useMapRead} from '../hooks/useMapRead';
import {ChatImage} from './ChatImage';
import {chatImagesAvailable,validateChatImage,sendChatImage} from '../services/chatImages';
import {useCallback,useEffect,useRef,useState} from 'react';
import {ArrowDown,ArrowLeft,Bell,Check,CheckCheck,Clock,MessageSquare,RefreshCw,Search,Send,ShieldCheck,ImagePlus,X} from 'lucide-react';
import {ContactAvatar} from './ContactAvatar';
import {readSupport,sendSupportMessage,readChatAssignmentStatus,type Notice} from '../services/communications';
import {readOwnThread} from '../services/evacuee';
import {useLive} from '../services/useLive';
import {useMessageRealtime} from '../hooks/useMessageRealtime';
import {useNotifications} from './NotificationCenter';

const stamp=(s?:string)=>s&&Number.isFinite(Date.parse(s))?new Date(s).toLocaleString('en-PH',{timeZone:'Asia/Manila',dateStyle:'medium',timeStyle:'short'}):'Not recorded';
const day=(s:string)=>Number.isFinite(Date.parse(s))?new Date(s).toLocaleDateString('en-PH',{timeZone:'Asia/Manila',dateStyle:'long'}):'Unknown date';

export function EvacueeChat({owner,notices,onNotifications}:{owner:string;notices:ReturnType<typeof useNotifications>;onNotifications:()=>void}){
 const support=useMapRead(readSupport,0),thread=useMapRead(readOwnThread,0);
 const gateLoader=useCallback(()=>readChatAssignmentStatus(owner,owner),[owner]);
 const gate=useMapRead(gateLoader,4000),chatAllowed=!gate.error&&gate.data?.viewer_id===owner&&gate.data?.evacuee_user_id===owner&&gate.data.enabled===true;
 const [text,T]=useState(''),[busy,B]=useState(false),[error,E]=useState(''),[status,S]=useState(''),[search,Q]=useState(''),[view,V]=useState<'chats'|'chat'|'bulletin'>('chat'),[expanded,EX]=useState<number|null>(null),[away,A]=useState(false),[pending,P]=useState<string|null>(null);
 const capabilityLoader=useCallback(()=>chatImagesAvailable(owner),[owner]);const capability=useLive(capabilityLoader);
 const [image,I]=useState<File|null>(null),[preview,PV]=useState(''),[picking,PK]=useState(false);const fileRef=useRef<HTMLInputElement>(null);
 useEffect(()=>{PV('');if(!image)return;const url=URL.createObjectURL(image);PV(url);return()=>URL.revokeObjectURL(url)},[image]);
 async function pick(file?:File){if(!chatAllowed||!file||busy||picking)return;PK(true);E('');try{await validateChatImage(file);I(file)}catch(e){E(e instanceof Error?e.message:'Invalid image.')}finally{PK(false)}}
 const lock=useRef(false),retry=useRef<{recipient:string;body:string;token:string;image:File|null}|null>(null),threadRef=useRef<HTMLDivElement>(null),inputRef=useRef<HTMLTextAreaElement>(null),stick=useRef(true);
 useComposerHeight(inputRef,text);
 const contact=support.data?.viewer_id===owner&&!support.error?support.data.contact:null;
 const realtime=useMessageRealtime(owner,contact?.user_id,()=>{if(!lock.current){thread.refresh();support.refresh();gate.refresh()}},chatAllowed);
 const rows=(thread.error?[]:thread.data??[]).filter(m=>m.sender_id===owner||m.receiver_id===owner).slice().sort((a,b)=>Date.parse(a.sent_at)-Date.parse(b.sent_at)||Number(a.message_id)-Number(b.message_id));
 const last=rows.at(-1),filtered=rows.filter(m=>(m.message_text+' '+(m.sender_name??'')).toLowerCase().includes(search.trim().toLowerCase()));
 const bulletin:Notice[]=!notices.error&&notices.data?.owner_id===owner?notices.data.items.filter(n=>['announcement','emergency','accommodation'].includes(n.category)):[];
 function bottom(){const el=threadRef.current;if(el)el.scrollTop=el.scrollHeight;stick.current=true;A(false)}
 useEffect(()=>{if(stick.current&&!search)bottom()},[last?.message_id,pending,view,search]);
 const ready=chatAllowed&&!!contact?.user_id&&!!thread.data&&!thread.error&&!support.error&&!busy;
 async function send(){
  if(!chatAllowed||lock.current||picking||(!text.trim()&&!image)||(image&&capability.data!==true)||!contact?.user_id||support.error||thread.error||!thread.data)return;
  const body=text.trim();
  if(retry.current&&retry.current.body===body&&retry.current.image===image&&retry.current.recipient!==contact.user_id){E('The support contact changed. Review the previous message before sending again.');return}
  if(!retry.current||retry.current.body!==body||retry.current.image!==image)retry.current={recipient:contact.user_id,body,token:crypto.randomUUID(),image};
  const request=retry.current;lock.current=true;B(true);E('');S('');Q('');stick.current=true;P(body||'[Image]');realtime.stopTyping();
  try{if(!(await readChatAssignmentStatus(owner,owner)).enabled)throw Error('Chat unlocks after confirmed accommodation assignment.');if(request.image)await sendChatImage(owner,request.recipient,request.body,request.token,request.image);else await sendSupportMessage(request.recipient,request.body,request.token,owner);retry.current=null;T('');I(null);S('Message accepted by server.');thread.refresh();support.refresh()}
  catch(e){E(e instanceof Error?e.message:'Message not confirmed.');thread.refresh();support.refresh()}
  finally{P(null);lock.current=false;B(false)}
 }
 function refresh(){support.refresh();thread.refresh();notices.refresh();capability.refresh();gate.refresh()}
 function openChat(){V('chat');Q('');stick.current=true;requestAnimationFrame(()=>{bottom();inputRef.current?.focus({preventScroll:true})})}
 return <div className="ev-chat-live">
 <div className="ev-chat-mobile" aria-label="Message sections">{(['chats','chat','bulletin'] as const).map(v=><button key={v} aria-pressed={view===v} onClick={()=>V(v)}>{v==='chats'?'Chats':v==='chat'?'Conversation':'Announcements'}</button>)}</div>
 <div className={'ev-chat-layout ev-chat-view-'+view}>
 <section className="ev-chat-contacts">
 <div className="ev-chat-section-head"><h2>Recent conversations</h2><button aria-label="Refresh conversations" title="Refresh conversations" disabled={busy} onClick={refresh}><RefreshCw size={17}/></button></div>
 <div className="ev-chat-contact-label">AUTHORIZED SHELTER SUPPORT</div>
 {support.error?<p role="alert">{support.error}</p>:!contact?<p>{support.loading?'Checking support contact…':'No confirmed contact available.'}</p>:<button className="ev-chat-contact" aria-current="true" onClick={openChat}><ContactAvatar name={contact.full_name} owner={contact.user_id}/><span><strong>{contact.full_name}</strong><small>{last?((last.sender_id===owner?'You: ':'')+last.message_text):'Start a conversation'}</small>{last&&<small>{stamp(last.sent_at)}</small>}</span></button>}
 <div className="ev-chat-support"><ShieldCheck size={20}/><div><strong>Official support</strong><p>Only the server-authorized support contact is available for sending messages. Previous staff messages remain in your history.</p></div></div>
 </section>
 <section className="ev-chat-conversation">
 <header className="ev-chat-header"><button className="ev-chat-back" onClick={()=>V('chats')} aria-label="Back to conversations"><ArrowLeft size={19}/></button><ContactAvatar name={contact?.full_name??'Shelter staff'} owner={contact?.user_id??''}/><div><h2>{contact?.full_name??'Shelter staff'}</h2><small>{realtime.connected?'Realtime connected · 4s sync':'Automatic refresh · 4s sync'}</small></div><button aria-label="Refresh messages" title="Refresh messages" onClick={refresh} disabled={busy}><RefreshCw size={17}/></button></header>
 <div className="ev-chat-advisory">{contact?.ends_at?'Designated support until '+stamp(contact.ends_at)+'.':'Default or previous support contact; availability is not confirmed.'} For immediate emergencies, seek staff directly.</div>
 <label className="ev-chat-search"><Search size={16}/><input aria-label="Search loaded messages" placeholder="Search messages…" value={search} onChange={e=>Q(e.target.value)}/>{search&&<button type="button" onClick={()=>Q('')}>Clear</button>}</label>
 <div className="ev-chat-scrollbox">
 <div className="chat-thread ev-chat-thread" role="log" aria-label="Conversation messages" ref={threadRef} onScroll={()=>{const el=threadRef.current;if(el){stick.current=el.scrollHeight-el.scrollTop-el.clientHeight<70;A(!stick.current)}}}>
 {thread.error?<p role="alert">{thread.error}</p>:thread.loading&&!thread.data?<p role="status">Loading conversation…</p>:!filtered.length&&!pending?<div className="ev-chat-empty"><MessageSquare size={34}/><strong>{search?'No matching messages':'No messages yet'}</strong><p>{search?'Try another search.':'Use the composer below to contact authorized shelter staff.'}</p></div>:filtered.map((m,i)=>{const mine=m.sender_id===owner;return <div className="ev-chat-entry" key={m.message_id}>{(i===0||day(filtered[i-1].sent_at)!==day(m.sent_at))&&<div className="ev-chat-day">{day(m.sent_at)}</div>}<div className={'ev-chat-line '+(mine?'outgoing':'incoming')}>{!mine&&<ContactAvatar name={m.sender_name??(m.sender_id===contact?.user_id?contact.full_name:'Shelter staff')} owner={m.sender_id}/>}<div className="ev-chat-content">{!mine&&<small className="ev-chat-sender">{m.sender_name??(m.sender_id===contact?.user_id?contact.full_name:'Shelter staff')}</small>}{m.attachment&&<ChatImage attachment={m.attachment} owner={owner}/>} {(!m.attachment||m.message_text!=='[Image]')&&<div className="ev-chat-bubble">{m.message_text}</div>}<small className="ev-chat-meta">{stamp(m.sent_at)}{mine&&(m.read_at?<><CheckCheck size={13}/> Read</>:<><Check size={13}/> Saved</>)}</small></div></div></div>})}
 {pending&&<div className="ev-chat-line outgoing"><div className="ev-chat-content"><div className="ev-chat-bubble ev-chat-pending">{pending}</div><small className="ev-chat-meta"><Clock size={13}/> Sending…</small></div></div>}
 </div>{away&&!search&&<button className="ev-chat-bottom" onClick={bottom}><ArrowDown size={15}/> Latest messages</button>}
 </div>
 {realtime.typing&&contact&&<TypingBubble name={contact.full_name}/>}
 {error&&<p className="ev-chat-error" role="alert">{error}</p>}{status&&<p className="ev-chat-status" role="status">{status}</p>}
 {image&&preview&&<div className="ev-chat-preview"><img src={preview} alt="Selected image preview"/><div><strong>{image.name}</strong><small>{(image.size/1024/1024).toFixed(2)} MB · Ready to attach</small></div><button type="button" disabled={busy} aria-label="Remove image" onClick={()=>I(null)}><X size={19}/></button></div>}
 {!chatAllowed&&<div className="notice" role="status">{gate.error?'Chat availability could not be verified. Reconnecting automatically.':!gate.data?'Checking accommodation assignment...':'Chat is locked. It will unlock after your accommodation is assigned. You can still view notifications and announcements.'}</div>}<form className="message-composer ev-chat-composer" onSubmit={e=>{e.preventDefault();void send()}}><input type="file" ref={fileRef} hidden disabled={!chatAllowed||busy} accept="image/jpeg,image/png,image/webp" onChange={e=>{void pick(e.target.files?.[0]);e.target.value=''}}/><button type="button" className="ev-chat-attach" disabled={!chatAllowed||busy||picking||capability.data!==true} aria-label="Attach image" title={capability.data===true?'Attach image (up to 5 MB)':'Image sending requires backend activation'} onClick={()=>fileRef.current?.click()}><ImagePlus size={21}/></button><textarea ref={inputRef} aria-label="Message shelter staff" rows={1} maxLength={2000} value={text} disabled={!chatAllowed||busy} onBlur={realtime.stopTyping} onChange={e=>{T(e.target.value);realtime.onTyping(e.target.value)}} onKeyDown={e=>{if(e.key==='Enter'&&!e.shiftKey&&!e.nativeEvent.isComposing){e.preventDefault();void send()}}} placeholder="Type a message…"/><button type="submit" className="primary ev-chat-send" disabled={!ready||picking||(!text.trim()&&!image)||(!!image&&capability.data!==true)} aria-label="Send message" title="Send message"><Send size={19}/></button></form><small className="ev-chat-hint">{capability.data===true?"JPG, PNG, WEBP · max 5 MB":"Image upload pending server activation"} <span>{text.length}/2000</span></small>
 </section>
 <section className="ev-chat-bulletin"><div className="ev-chat-section-head"><h2><Bell size={18}/> Announcements</h2></div><p className="ev-chat-locality">Barangay Abangan Norte · Marilao, Bulacan</p>
 <div className="ev-chat-bulletin-list">{notices.error?<p role="alert">{notices.error}</p>:bulletin.length?bulletin.map(n=><article key={n.notification_id}><button aria-expanded={expanded===n.notification_id} onClick={()=>EX(expanded===n.notification_id?null:n.notification_id)}>{n.title}{n.notification_level==='urgent'&&<span>Urgent</span>}</button><p className={expanded===n.notification_id?'':'ev-chat-excerpt'}>{n.message}</p><small>{stamp(n.created_at)}{n.requires_ack?' · Acknowledgment required':''}</small></article>):<p>{notices.loading?'Loading announcements…':'No retrieved announcements.'}</p>}</div><button className="ev-chat-notice-link" onClick={onNotifications}>Open notification center</button><div className="ev-chat-support"><MessageSquare size={19}/><div><strong>Quick reminders</strong><p>Use messages for shelter coordination. Submit item requests through Needs &amp; requests.</p></div></div></section>
 </div></div>
}
