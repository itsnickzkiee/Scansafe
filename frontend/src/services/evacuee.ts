import {canonicalIdNumber} from './identityNumber';
import {validateCaptureSides,type IdCapture} from './idCaptureSides';
import {requireAdultBirthDate} from './representativeAge';
import {withChatAttachments} from './chatImages';
import {backend,readProfile,type LiveSpace} from './supabase';
import {validNeedRecipient,validNeedPriority,validNeedTracking,type NeedRecord,type NeedItem} from './operations';
import type {Message} from './communications';
export type Registration={full_name:string;email:string;age:string;birth_date?:string;gender:string;group_size:string;needs:string;address:string;barangay:string;city:string;valid_id_type:string;valid_id_number:string;contact_number:string;emergency_contact:string};
export type OwnRecord={auth_user_id:string;evacuee_id:number;group_id:number;registration_code:string;full_name:string;email:string;age:number;birth_date?:string|null;gender:string;group_size:number;needs_summary:string;address:string;barangay:string;city:string;valid_id_type:string;valid_id_number:string;contact_number?:string;emergency_contact?:string;approval_status:string;current_status:string};
export type Account={evacuee:OwnRecord|null;barcode:{barcode_value:string;status:string;evacuee_id?:number}|null;assignment:{assignment_id:number;group_id:number;space_id:number;assignment_status:string}|null;space:LiveSpace|null;shelter:{shelter_name:string}|null;warnings?:string[]};
export type Media={owner_id:string;evacuee_id:number|null;profile_photo:{path:string;uploaded_at:string}|null;valid_id:{path:string;uploaded_at:string}|null;valid_id_back?:{path:string;uploaded_at:string}|null;id_capture_mode?:'separate'|'legacy'|'missing';id_capture_ready?:boolean;id_capture_requires_back?:boolean};
export type Correction={registration:Record<string,unknown>|null;evacuee_id:number;approval_status:string;issues:string[];note?:string;rejected_at:string;requires_new_id:boolean;valid_id_uploaded_at?:string};
export type Stay={previous_stay?:{history_id:number;operation_id:number;arrival_time?:string|null;departure_time?:string|null;stay_duration_seconds?:number|null;space_name?:string|null;shelter_name?:string|null;release_reason?:string|null;status:string}|null;readmission_ready?:boolean;group_id:number;operation_name:string;stay_status:string;arrival_time?:string;departure_time?:string;stay_duration_seconds?:number;space_name?:string;shelter_name?:string;cooldown_remaining_seconds?:number};
export type OwnNeeds={owner_id:string;mode:string;eligible:boolean;eligibility_reason?:string;requests:NeedRecord[];account?:{assignment_id:number;space_id:number;space_name?:string;space_code?:string}};
export async function owner(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user}
async function ensure(id:string){if((await owner()).id!==id)throw Error('Account changed; sign in again.')}
async function rpc<T>(name:string,args:Record<string,unknown>={}):Promise<T>{const {data,error}=await backend().rpc(name,args);if(error)throw Error(error.message||'Request unavailable.');return data as T}
async function ownRpc<T>(name:string,args:Record<string,unknown>={}):Promise<T>{const u=await owner();const d=await rpc<T>(name,args);await ensure(u.id);return d}
export async function signup(name:string,email:string,password:string){
 if(!name.trim()||!email.trim()||password.length<8)throw Error('Complete account details; password must have at least 8 characters.');
 const sb=backend(),existing=await sb.auth.getSession();if(existing.error||existing.data.session)throw Error('Sign out of the existing account before registration.');
 const {data,error}=await sb.auth.signUp({email:email.trim().toLowerCase(),password,options:{data:{full_name:name.trim(),role:'evacuee'}}});
 if(error||!data.user)throw Error(error?.message||'Account creation not confirmed. Sign in before retrying.');
 if(Array.isArray(data.user.identities)&&data.user.identities.length===0)throw Error('This email may already have an account. Sign in.');
 return {signedIn:!!data.session};
}
async function ownedTableAccount(id:string):Promise<Account>{
 const sb=backend(),warnings:string[]=[];
 const {data:ev,error}=await sb.from('evacuees').select('*').eq('auth_user_id',id).order('evacuee_id',{ascending:false}).limit(1).maybeSingle();
 if(error)throw Error('Owned registration query failed ('+(error.code||'unknown')+').');
 const base:Account={evacuee:ev??null,barcode:null,assignment:null,space:null,shelter:null,warnings};
 if(!ev)return base;
 if(ev.auth_user_id!==id)throw Error('Registration ownership could not be verified.');
 if(ev.approval_status==='approved'){
 const b=await sb.from('barcodes').select('barcode_value,status,evacuee_id').eq('evacuee_id',ev.evacuee_id).eq('status','active').limit(1).maybeSingle();
 if(b.error)warnings.push('Barcode could not be loaded.');
 else if(b.data&&String(b.data.evacuee_id)===String(ev.evacuee_id))base.barcode=b.data;
 }
 if(ev.group_id){
 const a=await sb.from('accommodation_assignments').select('assignment_id,space_id,group_id,assignment_status').eq('group_id',ev.group_id).eq('assignment_status','active').order('assigned_at',{ascending:false}).limit(1).maybeSingle();
 if(a.error)warnings.push('Accommodation could not be loaded.');
 else if(a.data&&String(a.data.group_id)===String(ev.group_id)){
 base.assignment=a.data;
 const sp=await sb.from('accommodation_spaces').select('*').eq('space_id',a.data.space_id).maybeSingle();
 if(sp.error||!sp.data)warnings.push('Assigned space details could not be loaded.');
 else if(String(sp.data.space_id)===String(a.data.space_id)){
 base.space=sp.data;
 if(sp.data.shelter_id){const sh=await sb.from('shelters').select('shelter_name').eq('shelter_id',sp.data.shelter_id).maybeSingle();if(sh.error)warnings.push('Shelter details could not be loaded.');else base.shelter=sh.data;}
 }
 }
 }
 return base;
}
export async function readAccount():Promise<Account>{
 const u=await owner(),sb=backend(),{data,error}=await sb.rpc('get_my_scansafe_account');
 if(error&&!['PGRST202','42883'].includes(error.code))throw Error('Account lookup failed ('+(error.code||'unknown')+').');
 const d:Account=error?await ownedTableAccount(u.id):data;
 await ensure(u.id);
 if(!d||!Object.hasOwn(d,'evacuee')||(d.evacuee&&d.evacuee.auth_user_id!==u.id))throw Error('Registration ownership could not be verified.');
 if(d.assignment&&String(d.assignment.group_id)!==String(d.evacuee?.group_id))throw Error('Assignment ownership mismatch.');
 if(d.barcode&&(d.evacuee?.approval_status!=='approved'||d.barcode.status!=='active'||(d.barcode.evacuee_id!=null&&String(d.barcode.evacuee_id)!==String(d.evacuee?.evacuee_id))))d.barcode=null;
 return d;
}

export async function readMedia():Promise<Media>{const u=await owner(),d=await ownRpc<Media>('get_my_scansafe_media');if(d?.owner_id!==u.id||[d.profile_photo,d.valid_id,d.valid_id_back].some(m=>m&&!m.path.startsWith(u.id+'/')))throw Error('Media ownership could not be verified.');return d}
export async function recoverRegistration(){const u=await owner();const p=await readProfile(u.id).catch(()=>null);if(p&&p.role!=='evacuee')throw Error('Only evacuee accounts may use registration recovery.');if(!p&&u.user_metadata?.role!=='evacuee')throw Error('Contact the account administrator.');const d=await ownRpc<{status:string;evacuee_id:number|null;registration_code:string|null;needs_registration_id:boolean}>('scansafe_repair_my_registration_link');if(!d||!['linked','repaired','completion_required'].includes(d.status))throw Error('Registration recovery not confirmed.');return d}
export const coverageBarangays=['Abangan Norte','Abangan Sur'] as const;
export const coverageMunicipality='Marilao';
export const coverageProvince='Bulacan';
export function normalizeCoverageBarangay(value?:string|null){return coverageBarangays.find(b=>b.toLowerCase()===value?.trim().toLowerCase())??''}
export function validateRegistrationCoverage(f:Pick<Registration,'barangay'|'city'>){
 if(!coverageBarangays.some(b=>b===f.barangay.trim())||f.city.trim()!==coverageMunicipality)throw Error('Select Abangan Norte or Abangan Sur, Marilao, Bulacan.');
}
export function validateRegistration(f:Registration){
 validateRegistrationCoverage(f);
 if(!/^[\p{L}\p{M}][\p{L}\p{M} .,'’\-]*$/u.test(f.full_name.trim())||f.full_name.trim().length>150)throw Error('Enter a valid full name using letters and name punctuation only.');
 if(!/^\d{1,3}$/.test(f.age)||!/^\d{1,2}$/.test(f.group_size))throw Error('Age and household size must contain digits only.');
 canonicalIdNumber(f.valid_id_type,f.valid_id_number);
 if(f.address.trim().length>250||f.needs.trim().length>500)throw Error('Address or assistance notes are too long.');
 if(f.contact_number.trim()&&!/^09\d{9}$/.test(f.contact_number.trim()))throw Error('Contact number must be an 11-digit mobile number starting with 09.');
 const age=Number(f.age),size=Number(f.group_size);
 if(!f.full_name.trim()||!f.email.trim()||!f.address.trim()||!f.barangay.trim()||!f.city.trim()||!f.valid_id_type.trim()||!f.valid_id_number.trim()||!Number.isInteger(age)||age<1||age>120||!Number.isInteger(size)||size<1||size>50||!['Male','Female'].includes(f.gender))throw Error('Complete required fields; age 1–120, group size 1–50.');
}
export function registrationPayload(f:Registration){validateRegistration(f);return {p_full_name:f.full_name.trim(),p_email:f.email.trim().toLowerCase(),p_age:Number(f.age),p_gender:f.gender,p_group_size:Number(f.group_size),p_needs:f.needs.trim()||'None',p_address:f.address.trim(),p_barangay:f.barangay.trim(),p_city:f.city.trim(),p_valid_id_type:f.valid_id_type.trim(),p_valid_id_number:f.valid_id_number.trim()}}
export async function validateImage(file:File){
 const types:Record<string,string>={'image/jpeg':'jpg','image/png':'png','image/webp':'webp'};
 if(!types[file.type]||file.size<1||file.size>2*1024*1024)throw Error('Use a JPG, PNG or WEBP image of at most 2 MB.');
 const b=new Uint8Array(await file.slice(0,12).arrayBuffer());
 const ok=file.type==='image/jpeg'?b[0]===255&&b[1]===216&&b[2]===255:file.type==='image/png'?[137,80,78,71,13,10,26,10].every((x,i)=>b[i]===x):String.fromCharCode(...b.slice(0,4))==='RIFF'&&String.fromCharCode(...b.slice(8,12))==='WEBP';
 if(!ok)throw Error('Image content does not match the selected type.');
 return types[file.type];
}
export async function uploadMedia(file:File,kind:'profile'|'valid-id'){
 const ext=await validateImage(file),u=await owner(),sb=backend(),path=u.id+'/'+kind+'/'+crypto.randomUUID()+'.'+ext;
 const bucket=sb.storage.from('scansafe-account-media');
 const {error}=await bucket.upload(path,file,{contentType:file.type,cacheControl:'300',upsert:false});if(error)throw Error('Image upload failed.');
 await ensure(u.id);
 const d=await ownRpc<Media>('save_scansafe_account_media',{p_kind:kind,p_path:path});
 if(d?.owner_id!==u.id||d[kind==='profile'?'profile_photo':'valid_id']?.path!==path)throw Error('Image metadata not confirmed. Refresh before retrying.');
 // Do not delete any object on ambiguous responses; the existing backend metadata remains authoritative.
 return d;
}
export async function validateIdCapture(c:IdCapture,idType:string){await validateCaptureSides(c,idType);await validateImage(c.front);if(c.back)await validateImage(c.back)}
export async function uploadIdCapture(c:IdCapture,idType:string){
 await validateIdCapture(c,idType);const u=await owner(),sb=backend(),bucket=sb.storage.from('scansafe-account-media');
 async function uploadSide(file:File){const ext=await validateImage(file),path=u.id+'/valid-id/'+crypto.randomUUID()+'.'+ext;const {error}=await bucket.upload(path,file,{contentType:file.type,cacheControl:'300',upsert:false});if(error)throw Error('ID image upload failed. Retry both required sides.');await ensure(u.id);return path}
 const front=await uploadSide(c.front),back=c.back?await uploadSide(c.back):null;
 const d=await ownRpc<Media>('save_scansafe_id_capture',{p_id_type:idType,p_front_path:front,p_back_path:back});
 if(d?.owner_id!==u.id||d.valid_id?.path!==front||(d.valid_id_back?.path??null)!==back||d.id_capture_mode!=='separate')throw Error('Required ID images were not confirmed. Refresh before retrying.');return d;
}
export async function signedImage(path:string){const u=await owner();if(!path.startsWith(u.id+'/'))throw Error('Image ownership mismatch.');const {data,error}=await backend().storage.from('scansafe-account-media').createSignedUrl(path,300);await ensure(u.id);if(error||!data?.signedUrl)throw Error('Private preview unavailable.');return data.signedUrl}
export async function completeRegistration(f:Registration,file:File|IdCapture,members:import('./household').Member[],contact:import('./household').Contact,smsOptIn=false,transactionalOptIn?:boolean){
 if('front' in file)await validateIdCapture(file,f.valid_id_type);else{if(f.birth_date)throw Error('Capture the required ID sides before registering.');await validateImage(file)}const birth=f.birth_date||undefined;const adultAge=birth?requireAdultBirthDate(birth):undefined;const payload=registrationPayload(adultAge===undefined?f:{...f,age:String(adultAge)}),u=await owner();
 if(u.email?.trim().toLowerCase()!==payload.p_email)throw Error('Registration email must match your account.');
 const {validateRoster,readHousehold}=await import('./household');
 validateRoster({declared_size:payload.p_group_size,representative:{full_name:payload.p_full_name,age:payload.p_age,birth_date:birth??null,gender:payload.p_gender}},members,contact);
 const recovery=await recoverRegistration();const current=await readAccount();await ensure(u.id);
 if(recovery.status!=='completion_required'||current.evacuee)throw Error('Existing registration found. Resume the saved registration instead of creating another.');
 const {p_age,...base}=payload;const d=await ownRpc<{status:string;registration_code:string;evacuee_id:number;roster_revision:number;requires_id_upload:boolean;sms_enabled:boolean;transactional_sms_enabled?:boolean;birth_date?:string;age?:number}>(birth?'complete_scansafe_registration_v5':transactionalOptIn===undefined?'complete_scansafe_registration_v3':'complete_scansafe_registration_v4',{...(birth?{...base,p_birth_date:birth}:payload),p_sms_opt_in:smsOptIn,...(birth?{p_transactional_sms_opt_in:transactionalOptIn??false}:transactionalOptIn===undefined?{}:{p_transactional_sms_opt_in:transactionalOptIn}),p_members:members.map(m=>({full_name:m.full_name.trim(),birth_date:m.birth_date||null,gender:m.gender,relationship:m.relationship,assistance_categories:m.assistance_categories,assistance_notes:m.assistance_notes.trim()})),p_contact:Object.fromEntries(Object.entries(contact).map(([k,v])=>[k,v.trim()]))});
 if(d?.status!=='created'||typeof d.registration_code!=='string'||!d.registration_code||!Number.isSafeInteger(d.evacuee_id)||d.evacuee_id<1||d.roster_revision!==1||d.requires_id_upload!==true||d.sms_enabled!==smsOptIn||transactionalOptIn!==undefined&&d.transactional_sms_enabled!==transactionalOptIn||birth&&(d.birth_date!==birth||d.age!==adultAge))throw Error('Registration result not confirmed. Check saved registration before retrying.');
 const saved=await readAccount();await ensure(u.id);
 if(saved.evacuee?.evacuee_id!==d.evacuee_id||saved.evacuee.approval_status!=='pending'||birth&&saved.evacuee.birth_date!==birth)throw Error('Saved registration could not be confirmed. Check saved registration before retrying.');
 const roster=await readHousehold(d.evacuee_id);if(roster.revision!==1||roster.status!=='reported'||roster.declared_size!==payload.p_group_size||roster.viewer_id!==u.id||birth&&(roster.representative?.birth_date!==birth||roster.members?.[0]?.birth_date!==birth))throw Error('Saved household roster could not be confirmed. Check saved registration.');
 await ensure(u.id);
 try{const media='front' in file?await uploadIdCapture(file,f.valid_id_type):await uploadMedia(file,'valid-id');if(media.evacuee_id!==d.evacuee_id||!media.valid_id?.path||'front' in file&&media.id_capture_ready!==true)throw Error('Image record mismatch.');await ensure(u.id)}catch{throw Error('Registration and household roster are saved, but ID upload was not confirmed. Resume the saved registration to capture the missing ID. Approval is blocked until the ID is recorded.')}
 return d;
}
export async function readCorrection(){const a=await readAccount(),d=await ownRpc<Correction>('get_my_registration_correction');if(d?.registration&&d.evacuee_id!==a.evacuee?.evacuee_id)throw Error('Correction record mismatch.');return d}
export async function resubmit(f:Registration,file:File|IdCapture|null){
 const c=await readCorrection();if(c?.approval_status!=='rejected')throw Error('Only rejected registrations may be corrected.');
 const {p_email,...base}=registrationPayload(f);
 if(c.requires_new_id&&!file)throw Error('A new valid ID image is required.');
 if(file){if('front' in file)await uploadIdCapture(file,f.valid_id_type);else await uploadMedia(file,'valid-id')}
 const d=await ownRpc<{resubmitted:boolean;evacuee_id:number;approval_status:string}>('resubmit_my_registration_correction',{...base,p_contact_number:f.contact_number.trim()||null,p_emergency_contact:f.emergency_contact.trim()||null});
 if(d?.resubmitted!==true||d.evacuee_id!==c.evacuee_id||d.approval_status!=='pending')throw Error('Resubmission not confirmed. Refresh before retrying.');return d;
}
export async function readStay():Promise<Stay|null>{const a=await readAccount(),d=await ownRpc<Stay|null>('get_my_scansafe_stay');if(d&&d.group_id==null&&!d.stay_status&&d.previous_stay==null)return null;if(d&&d.group_id!==a.evacuee?.group_id)throw Error('Stay ownership mismatch.');return d}
export async function readMap():Promise<LiveSpace[]>{const d=await ownRpc<LiveSpace[]>('get_scansafe_map_availability');if(!Array.isArray(d))throw Error('Map unavailable.');return d}
export async function readOwnNeeds():Promise<OwnNeeds>{const u=await owner(),d=await ownRpc<OwnNeeds>('get_scansafe_need_requests');if(d?.owner_id!==u.id||d.mode!=='evacuee'||typeof d.eligible!=='boolean'||!Array.isArray(d.requests)||d.requests.some(r=>r.owner_id!==u.id||!Array.isArray(r.items)||!validNeedRecipient(r)||!validNeedPriority(r)||!validNeedTracking(r)))throw Error('Needs response ownership mismatch.');return d}
export function validateItems(items:NeedItem[]){const keys=new Set<string>();if(items.length<1||items.length>20)throw Error('Include 1–20 items.');for(const i of items){const key=i.category+':'+i.item_name.trim().toLowerCase();if(!['food','water','hygiene','bedding','baby','medical','other'].includes(i.category)||!i.item_name.trim()||i.item_name.length>100||!i.unit.trim()||i.unit.length>30||!Number.isFinite(i.quantity)||i.quantity<0.01||i.quantity>10000||Math.abs(i.quantity*100-Math.round(i.quantity*100))>1e-6||keys.has(key))throw Error('Check item details, quantities and duplicates.');keys.add(key)}}
export async function submitNeed(items:NeedItem[],notes:string,priority:string,token:string,recipient:string){
 validateItems(items);if(!['normal','urgent'].includes(priority)||notes.length>1000||!token)throw Error('Invalid request.');
 const current=await readOwnNeeds();if(!current.eligible||!current.account?.assignment_id||!current.account?.space_id)throw Error(current.eligibility_reason||'An active assignment is required.');
 if(recipient!=="household"&&!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(recipient))throw Error("Choose a request recipient."); const scope=recipient==="household"?"household":"member",person=scope==="member"?recipient:null;const d=await ownRpc<NeedRecord>('submit_scansafe_need_request_v2',{p_items:items.map(i=>({...i,item_name:i.item_name.trim(),unit:i.unit.trim()})),p_notes:notes.trim(),p_priority:priority,p_client_token:token,p_recipient_scope:scope,p_recipient_person_id:person});
 if(d?.owner_id!==current.owner_id||!d.request_id||!validNeedRecipient(d)||d.recipient_scope!==scope||(d.recipient_person_id??null)!==person)throw Error('Request not confirmed. Refresh and retry the same draft.');return d;
}
export async function readOwnThread():Promise<Message[]>{const u=await owner(),d=await ownRpc<Message[]>('get_my_admin_thread');if(!Array.isArray(d)||d.some(m=>m.sender_id!==u.id&&m.receiver_id!==u.id))throw Error('Message ownership mismatch.');return withChatAttachments(d,u.id)}
export async function readContact(){return ownRpc<{user_id:string;full_name:string}|null>('get_my_scansafe_message_contact')}
export async function sendOwnMessage(body:string){const text=body.trim();if(!text||text.length>2000)throw Error('Enter a message of 1–2000 characters.');const contact=await readContact();if(!contact?.user_id)throw Error('No staff contact available.');return ownRpc<unknown>('send_message_to_scansafe_admin',{p_message:text})}








