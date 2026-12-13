import type {Notice} from './communications';

export type NoticePortalPage='Registration status'|'Barcode'|'Accommodation'|'Needs Requests'|'Messages'|'Announcements'|'Stay History'|'My Information'|'Family members';
export type NoticeDestination={label:string;staffPath?:string;portalPage?:NoticePortalPage;focusId?:number};
const safeId=(v:unknown)=>Number.isSafeInteger(Number(v))&&Number(v)>0?Number(v):undefined;
const route=(path:string,params?:Record<string,string>)=>'/app/'+path+(params?'?'+new URLSearchParams(params).toString():'');
/** Fixed internal routes only. Record identifiers are matched against authorized module data. */
export function notificationDestination(n:Notice,evacuee:boolean):NoticeDestination|null{
 const title=n.title.trim().toLowerCase(),category=typeof n.category==='string'?n.category.toLowerCase():'',audience=n.audience;
 const personal=audience==='specific'||(!audience&&title==='accommodation assignment');
 const noticeId=safeId(n.notification_id);
 const announcement=category==='announcement'||category==='emergency'||category==='accommodation'&&!personal||category==='system'&&(audience==='all'||audience==='evacuees');
 if(announcement)return evacuee?{label:'View announcement',portalPage:'Announcements',focusId:noticeId}:{label:'View announcement',staffPath:route('announcements',noticeId?{notice:String(noticeId)}:{tab:'inbox'})};
 if(/^household (?:membership|removal) (?:request|authorized|rejected|submitted|completed)\b/.test(title))return evacuee?{label:'View membership request',portalPage:'Family members'}:{label:'Review membership requests',staffPath:route('registrations')};
 if(!evacuee&&/^transactional sms consent (accepted|declined)$/.test(title))return {label:'Review SMS consent',staffPath:route('registrations')};
 const request=title.match(/^(?:new )?(?:needs?|assistance) request\s*#(\d+)\b/);
 const requestId=safeId(request?.[1]);
 if(request||/^(?:new )?(?:needs?|assistance) request\b/.test(title)||category==='needs')return evacuee?{label:'View request history',portalPage:'Needs Requests',focusId:requestId}:{label:'View needs request',staffPath:route('needs',requestId?{request:String(requestId)}:undefined)};
 if(/^(?:new evacuee registration|new registration request|registration submitted|registration approved|registration rejected|registration needs correction|registration resubmitted|registration updated|household correction request)\b/.test(title)){
  if(evacuee)return title==='registration approved'?{label:'View my barcode',portalPage:'Barcode'}:{label:'View registration status',portalPage:'Registration status'};
  const code=title==='new evacuee registration'?n.message.match(/ submitted a registration \(([A-Za-z0-9_-]{1,80})\)\. Open Registration Requests to review their details and uploaded documents\.$/)?.[1]:title==='registration resubmitted'?n.message.match(/ corrected and resubmitted registration ([A-Za-z0-9_-]{1,80})\. Open Registration Requests to review the updated information\.$/)?.[1]:undefined;
  return {label:'View registration',staffPath:route('registrations',code?{code}:undefined)};
 }
 if(/^(?:new message|new private message|message received|new chat message)\b/.test(title)||category==='message')return evacuee?{label:'Open messages',portalPage:'Messages'}:{label:'Open messages',staffPath:route('messages')};
 if(/^(?:household check-in|household check-out|household checkout|check-in|check-out|checkout|shelter release|shelter stay|readmission|evacuation stay)\b/.test(title))return evacuee?{label:'View stay history',portalPage:'Stay History'}:{label:'Open barcode scanner',staffPath:route('scanner')};
 if(category==='accommodation'||/^(?:accommodation assignment|accommodation assigned|accommodation updated|accommodation transfer|shelter assignment)\b/.test(title))return evacuee?{label:'View accommodation',portalPage:'Accommodation'}:{label:'View accommodation map',staffPath:route('accommodation')};
 if(/^(?:barcode scan|barcode issued|barcode updated|barcode verification)\b/.test(title))return evacuee?{label:'View my barcode',portalPage:'Barcode'}:{label:'Open barcode scanner',staffPath:route('scanner')};
 return null;
}
