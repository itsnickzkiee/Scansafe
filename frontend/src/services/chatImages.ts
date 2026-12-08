import {backend} from './supabase';
import type {Message} from './communications';
export type ChatAttachment={message_id:number;object_path:string;mime:string;byte_size:number};
const bucket='scansafe-chat-media',limit=5*1024*1024;
const extensions:Record<string,string>={'image/jpeg':'jpg','image/png':'png','image/webp':'webp'};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
async function verifyOwner(owner:string){const {data,error}=await backend().auth.getSession();if(error||!owner||data.session?.user.id!==owner)throw Error('Account changed; sign in again.')}
export async function validateChatImage(file:File){
 const ext=extensions[file.type];if(!ext||file.size<1||file.size>limit)throw Error('Choose a JPG, PNG or WEBP image up to 5 MB.');
 const b=new Uint8Array(await file.slice(0,12).arrayBuffer());
 const ok=file.type==='image/jpeg'?b[0]===255&&b[1]===216&&b[2]===255:file.type==='image/png'?[137,80,78,71,13,10,26,10].every((x,i)=>b[i]===x):String.fromCharCode(...b.slice(0,4))==='RIFF'&&String.fromCharCode(...b.slice(8,12))==='WEBP';
 if(!ok)throw Error('The selected file is not a matching image.');
 return ext;
}
async function getAttachments(owner:string,ids:number[]){
 await verifyOwner(owner);const {data,error}=await backend().rpc('get_scansafe_chat_attachments',{p_ids:ids});await verifyOwner(owner);
 if(error&&['PGRST202','42883'].includes(error.code))return null;
 if(error||data?.owner_id!==owner||!Array.isArray(data.items))throw Error('Image attachment lookup unavailable.');
 const items=data.items as ChatAttachment[];
 if(items.some(a=>!ids.includes(Number(a.message_id))||!extensions[a.mime]||!Number.isSafeInteger(a.byte_size)||a.byte_size<1||a.byte_size>limit||typeof a.object_path!=='string'||!a.object_path.endsWith('.'+extensions[a.mime])||!a.object_path.split('/').every((v,i)=>i===0?uuid.test(v):i===1?uuid.test(v.split('.')[0]):false)))throw Error('Invalid attachment metadata.');
 return items;
}
export async function chatImagesAvailable(owner:string){return (await getAttachments(owner,[]))!==null}
export async function withChatAttachments(rows:Message[],owner:string):Promise<Message[]>{
 if(!rows.length)return rows;
 const list:ChatAttachment[]=[];
 try{for(let i=0;i<rows.length;i+=100){const part=await getAttachments(owner,rows.slice(i,i+100).map(m=>Number(m.message_id)));if(part===null)return rows;list.push(...part)}}catch{await verifyOwner(owner);return rows}
 const byId=new Map(list.map(a=>[Number(a.message_id),a]));
 return rows.map(m=>({...m,attachment:byId.get(Number(m.message_id))}));
}
export async function sendChatImage(owner:string,recipient:string,caption:string,token:string,file:File){
 await verifyOwner(owner);if(!uuid.test(owner)||!uuid.test(recipient)||!uuid.test(token)||caption.trim().length>2000)throw Error('Invalid image request.');
 const ext=await validateChatImage(file);if(!await chatImagesAvailable(owner))throw Error('Image sending is not activated on this server.');
 const path=owner+'/'+token+'.'+ext;
 const upload=await backend().storage.from(bucket).upload(path,file,{upsert:false,contentType:file.type,cacheControl:'0'});
 await verifyOwner(owner);
 // An ambiguous upload may have succeeded. The RPC checks exact immutable path, owner, metadata and retry token.
 const {data,error}=await backend().rpc('send_scansafe_support_image',{p_owner:owner,p_receiver:recipient,p_caption:caption.trim(),p_token:token,p_mime:file.type,p_size:file.size});
 await verifyOwner(owner);
 if(error||data?.owner_id!==owner||data.receiver_id!==recipient||data.object_path!==path||!Number.isSafeInteger(data.message_id)||data.message_id<1||!Number.isFinite(Date.parse(data.sent_at)))throw Error(upload.error?'Image upload or message not confirmed. Keep the same selection to retry.':'Image message not confirmed. Refresh before retrying.');
 return data.message_id as number;
}
export async function readChatImage(a:ChatAttachment,owner:string){await verifyOwner(owner);const {data,error}=await backend().storage.from(bucket).download(a.object_path);await verifyOwner(owner);if(error||!data||data.size!==a.byte_size)throw Error('Image unavailable.');return new Blob([data],{type:a.mime})}
