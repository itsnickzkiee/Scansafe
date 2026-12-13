import {withChatAttachments,type ChatAttachment} from './chatImages';
import {backend} from './supabase';
export type Contact={user_id:string;full_name:string;profile_path?:string;last_message?:string;last_at?:string;unread_count?:number;archived_at?:string;last_message_at?:string;archived_by_name?:string;reason?:string};
export type Message={attachment?:ChatAttachment;sender_name?:string;message_id:number;sender_id:string;receiver_id:string;message_text:string;sent_at:string;read_at?:string};
export type Notice={audience?:string;requires_ack?:boolean;acknowledged_at?:string|null;notification_id:number;title:string;message:string;category:string;notification_level:string;created_at:string;is_read:boolean};
export type NoticeData={pending_ack_count?:number;owner_id:string;items:Notice[];unread_count:number;total_count:number;has_more?:boolean;mode?:string};
async function rpc(name:string,args:Record<string,unknown>={}){
 const {data,error}=await backend().rpc(name,args);
 if(error)throw new Error(error.message||'Backend request failed.');
 return data;
}
export type ChatAssignmentStatus={viewer_id:string;evacuee_user_id:string;enabled:boolean;reason:string|null};
export async function readChatAssignmentStatus(target:string,expectedOwner:string):Promise<ChatAssignmentStatus>{
 const sb=backend(),before=await sb.auth.getSession();
 if(!target||!expectedOwner||before.error||before.data.session?.user.id!==expectedOwner)throw Error('Chat account changed. Sign in again.');
 const d=await rpc('get_scansafe_chat_assignment_status',{p_user:target});
 const after=await sb.auth.getSession();
 if(after.error||after.data.session?.user.id!==expectedOwner||d?.viewer_id!==expectedOwner||d.evacuee_user_id!==target||typeof d.enabled!=='boolean'||(d.reason!==null&&typeof d.reason!=='string'))throw Error('Chat availability could not be verified.');
 return d;
}
export async function readContacts():Promise<Contact[]>{
 const sb=backend();
 for(const name of ['get_staff_message_contacts_v4','get_staff_message_contacts_v3','get_staff_message_contacts_v2','get_staff_message_contacts']){
 const {data,error}=await sb.rpc(name);
 if(!error){if(!Array.isArray(data))throw Error('Unexpected contacts response.');return data;}
 if(!['PGRST202','42883'].includes(error.code))throw Error('Contacts unavailable.');
 }
 throw Error('Existing contacts RPC unavailable.');
}
export async function readArchived():Promise<Contact[]>{const d=await rpc('get_scansafe_archived_conversations');if(!Array.isArray(d))throw Error('Archived conversations unavailable.');return d.map(c=>({...c,last_at:c.last_at??c.last_message_at}))}
export async function readThread(id:string,owner:string):Promise<Message[]>{
 const [rows,state]=await Promise.all([rpc('get_staff_thread',{p_user_id:id}),rpc('get_scansafe_conversation_state',{p_user_id:id})]);
 if(!Array.isArray(rows)||!state||typeof state!=='object'||(state.user_id!=null&&String(state.user_id)!==id))throw Error('Conversation state unavailable.');
 if(rows.some(m=>!((m.sender_id===owner&&m.receiver_id===id)||(m.sender_id===id&&m.receiver_id===owner))))throw Error('Conversation recipient mismatch.');
 const cutoff=state.cleared_at?Date.parse(state.cleared_at):null;
 if(cutoff!==null&&!Number.isFinite(cutoff))throw Error('Invalid conversation clear state.');
 return withChatAttachments(rows.filter(m=>cutoff===null||Date.parse(m.sent_at)>cutoff).sort((a,b)=>Date.parse(a.sent_at)-Date.parse(b.sent_at)||Number(a.message_id)-Number(b.message_id)),owner);
}
export async function sendMessage(id:string,body:string){
 const message=body.trim();if(!id||!message||message.length>2000)throw Error('Enter a message of 1-2000 characters.');
 const d=await rpc('staff_send_scansafe_message_v2',{p_receiver:id,p_message:message});
 if(!d||String(d.receiver_id)!==id||!Number.isSafeInteger(Number(d.message_id))||Number(d.message_id)<1||!Number.isFinite(Date.parse(d.sent_at)))throw Error('Delivery not confirmed. Refresh before retrying.');
 return d;
}
export async function conversationAction(id:string,action:'archive'|'unarchive'|'clear'){
 const args=action==='archive'?{p_user_id:id,p_reason:null}:{p_user_id:id};
 const d=await rpc(action+'_scansafe_conversation',args);
 const key=action==='archive'?'archived':action==='unarchive'?'unarchived':'cleared';
 if(!d||d[key]!==true||String(d.user_id)!==id)throw Error('Conversation change not confirmed. Refresh before retrying.');
 return d;
}
export async function announce(title:string,body:string,audience:string,level:string,category:string){
 title=title.trim();body=body.trim();
 if(!title||title.length>100||!body||body.length>1500||!['all','evacuees','staff'].includes(audience)||!['info','warning','urgent'].includes(level)||!['announcement','emergency','accommodation','system'].includes(category))throw Error('Complete the announcement and select a valid audience and severity.');
 if(category==='emergency'&&level!=='urgent')throw Error('Emergency announcements require urgent priority.');
 const d=await rpc('send_scansafe_announcement',{p_title:title,p_message:body,p_audience:audience,p_level:level,p_category:category});
 if(!/^\d+$/.test(String(d))||Number(d)<1)throw Error('Announcement not confirmed. Check notifications before retrying.');
 return d;
}
export async function readNotices():Promise<NoticeData>{
 const sb=backend(),a=await sb.auth.getSession();const uid=a.data.session?.user.id;
 if(a.error||!uid)throw Error('Sign in again.');
 const d=await rpc('get_scansafe_notification_center');
 const b=await sb.auth.getSession();
 if(b.error||b.data.session?.user.id!==uid||d?.owner_id!==uid||!Array.isArray(d.items)||(d.pending_ack_count!==undefined&&(!countOK(d.pending_ack_count)||d.pending_ack_count>d.total_count))||!Number.isSafeInteger(Number(d.unread_count))||Number(d.unread_count)<0||!Number.isSafeInteger(Number(d.total_count))||Number(d.total_count)<Number(d.unread_count)||d.items.some((i:Notice)=>!i||!Number.isSafeInteger(Number(i.notification_id))||Number(i.notification_id)<1||typeof i.title!=="string"||typeof i.message!=="string"||typeof i.is_read!=="boolean"||(i.requires_ack!==undefined&&typeof i.requires_ack!=="boolean")||(i.acknowledged_at!=null&&(!i.requires_ack||!i.is_read||!Number.isFinite(Date.parse(i.acknowledged_at))))))throw Error('Notification response could not be verified.');
 return d;
}
export async function markNotice(id:number,expectedOwner?:string){if(expectedOwner){const a=await backend().auth.getSession();if(a.error||a.data.session?.user.id!==expectedOwner)throw Error('Account changed. Sign in again.');}if(!Number.isSafeInteger(Number(id))||Number(id)<1)throw Error('Invalid notification.');await rpc('mark_scansafe_center_notification_read',{p_notification_id:id})}





export type AnnouncementTracking={notification_id:number;title:string;audience:string;notification_level:string;created_at:string;status:string;requires_ack:boolean;intended_count:number;opened_count:number;acknowledged_count:number};
const countOK=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0;
async function notificationViewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
export async function acknowledgeNotice(i:Notice,expectedOwner:string){
 if(i.requires_ack!==true||i.acknowledged_at||!Number.isSafeInteger(i.notification_id)||i.notification_id<1)throw Error('Acknowledgment not available.');
 const uid=await notificationViewer();if(uid!==expectedOwner)throw Error('Account changed. Sign in again.');
 const d=await rpc('acknowledge_scansafe_announcement',{p_notification_id:i.notification_id});
 if(await notificationViewer()!==uid||d?.owner_id!==uid||d.notification_id!==i.notification_id||typeof d.acknowledged_at!=='string'||!Number.isFinite(Date.parse(d.acknowledged_at)))throw Error('Acknowledgment not confirmed. Refresh before retrying.');
 return d.acknowledged_at as string;
}
export async function readAnnouncementTracking():Promise<{viewer_id:string;publications:AnnouncementTracking[]}>{
 const uid=await notificationViewer(),d=await rpc('get_scansafe_announcement_tracking');
 if(await notificationViewer()!==uid||d?.viewer_id!==uid||!Array.isArray(d.publications)||d.publications.some((p:AnnouncementTracking)=>!p||!Number.isSafeInteger(p.notification_id)||p.notification_id<1||typeof p.title!=='string'||typeof p.requires_ack!=='boolean'||!countOK(p.intended_count)||!countOK(p.opened_count)||!countOK(p.acknowledged_count)||p.opened_count>p.intended_count||p.acknowledged_count>p.opened_count||(!p.requires_ack&&p.acknowledged_count!==0)))throw Error('Publication tracking response not confirmed.');
 return d;
}


export type SupportContact={user_id:string;full_name:string;ends_at?:string;duty_id?:number};
export type SupportPacket={viewer_id:string;can_manage:boolean;contact:SupportContact|null;designated:SupportContact|null;last_duty_id:number|null;personnel:{id:string;name:string;role:'admin'|'staff'}[]};
const supportUuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function supportContactValid(c:SupportContact|null){return c===null||!!c&&supportUuid.test(c.user_id)&&typeof c.full_name==='string'&&!!c.full_name.trim()&&(c.ends_at===undefined||Number.isFinite(Date.parse(c.ends_at))&&Number.isSafeInteger(c.duty_id)&&c.duty_id!>0)}
function supportPacketValid(d:SupportPacket,uid:string){return d?.viewer_id===uid&&typeof d.can_manage==='boolean'&&supportContactValid(d.contact)&&supportContactValid(d.designated)&&(d.last_duty_id===null||Number.isSafeInteger(d.last_duty_id)&&d.last_duty_id!>0)&&Array.isArray(d.personnel)&&d.personnel.every(p=>p&&supportUuid.test(p.id)&&typeof p.name==='string'&&!!p.name.trim()&&['admin','staff'].includes(p.role))&&(d.can_manage||d.personnel.length===0)}
export async function readSupport():Promise<SupportPacket>{
 const uid=await notificationViewer(),d=await rpc('get_scansafe_support_contact');
 if(await notificationViewer()!==uid||!supportPacketValid(d,uid))throw Error('Support contact response not confirmed.');
 return d;
}
export async function designateSupport(d:SupportPacket,staffId:string,hours:number,reason:string){
 if(!d.can_manage||!d.personnel.some(p=>p.id===staffId)||!Number.isInteger(hours)||hours<1||hours>12||!reason.trim()||reason.trim().length>300)throw Error('Choose staff, duration and reason.');
 const uid=await notificationViewer();if(uid!==d.viewer_id)throw Error('Account changed.');
 const r=await rpc('designate_scansafe_support_contact',{p_staff_id:staffId,p_hours:hours,p_reason:reason.trim(),p_expected_duty:d.last_duty_id});
 if(await notificationViewer()!==uid||!supportPacketValid(r,uid)||r.designated?.user_id!==staffId||r.last_duty_id===d.last_duty_id||r.designated?.duty_id!==r.last_duty_id)throw Error('Support designation not confirmed. Refresh before retrying.');
 return r as SupportPacket;
}
export async function sendSupportMessage(receiver:string,body:string,token:string,expectedOwner:string){
 const text=body.trim();if(!supportUuid.test(receiver)||!supportUuid.test(token)||!text||text.length>2000)throw Error('Enter a valid recipient and message.');
 const uid=await notificationViewer();if(uid!==expectedOwner)throw Error('Account changed.');
 const d=await rpc('send_scansafe_support_message',{p_receiver:receiver,p_message:text,p_token:token});
 if(await notificationViewer()!==uid||d?.owner_id!==uid||d.receiver_id!==receiver||!Number.isSafeInteger(d.message_id)||d.message_id<1||!Number.isFinite(Date.parse(d.sent_at)))throw Error('Message receipt not confirmed. Refresh before retrying.');
 return d.message_id as number;
}
export const noticeCategory=(n:Notice)=>n.category==='emergency'||n.notification_level==='urgent'?'alerts':n.category==='announcement'?'announcements':n.category==='accommodation'?'accommodation':'updates';

