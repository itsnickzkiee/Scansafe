import {useEffect,useRef,useState} from 'react';
import {Camera,RefreshCw,CheckCircle2,X as CloseIcon,SwitchCamera,ShieldCheck,AlertCircle} from 'lucide-react';
import {checkFrame,combineIdImages,recognizeIdNumber} from '../services/idCapture';
import {requiresIdBack,sameIdImage,supportedIdTypes,type IdCapture} from '../services/idCaptureSides';
type Side='front'|'back';
function ShotPreview({file,side,dual,onRetake,busy}:{file:File|null;side:Side;dual:boolean;onRetake:()=>void;busy:boolean}){
 const [url,U]=useState('');
 useEffect(()=>{if(!file){U('');return}const p=URL.createObjectURL(file);U(p);return()=>URL.revokeObjectURL(p)},[file]);
 return <section className={'id-side-card '+(file?'is-captured':'')}><div className="id-side-header"><strong>{side==='front'?(dual?'Front side':'Passport information page'):'Back side'}</strong><span>{file?<><CheckCircle2 size={15}/> Captured</>:'Required'}</span></div>{file&&url?<img src={url} alt={side==='front'&&!dual?'Captured passport information page':'Captured '+side+' of ID'}/>:<div className="id-side-placeholder"><Camera size={26}/><small>{side==='back'?'Turn the same ID over':'Keep all printed information visible'}</small></div>}{file&&<button type="button" disabled={busy} onClick={onRetake}><RefreshCw size={15}/> Retake {side}</button>}</section>
}
export function IdCamera({idType,required=true,captured,onCapture,onReading,onProcessing,disabled=false}:{idType:string;required?:boolean;captured?:IdCapture|null;onCapture:(capture:IdCapture|null)=>void;onReading?:(side:'front'|'back',number:string|null)=>void;onProcessing?:(busy:boolean)=>void;disabled?:boolean}){
 const supported=supportedIdTypes.some(t=>t===idType),dual=supported?requiresIdBack(idType):false;
 const video=useRef<HTMLVideoElement>(null),stream=useRef<MediaStream|null>(null),alive=useRef(false),generation=useRef(0),lock=useRef(false);
 const [active,A]=useState(false),[starting,S]=useState(false),[front,F]=useState<File|null>(captured?.front??null),[back,B]=useState<File|null>(captured?.back??null),[side,Side]=useState<Side>(captured?.front&&dual&&!captured.back?'back':'front'),[error,E]=useState(''),[status,T]=useState(''),[busy,X]=useState(false),[facing,Face]=useState<'environment'|'user'>('environment'),[shot,Shot]=useState<{side:Side;file:File;url:string}|null>(null);
 const dialog=useRef<HTMLDialogElement>(null),overlay=active||starting||!!shot;
 useEffect(()=>{const d=dialog.current;if(!d)return;if(overlay&&!d.open)d.showModal?.();else if(!overlay&&d.open)d.close()},[overlay]);
 function stop(){stream.current?.getTracks().forEach(t=>t.stop());stream.current=null;if(video.current)video.current.srcObject=null;if(alive.current)A(false)}
 useEffect(()=>{alive.current=true;return()=>{alive.current=false;generation.current++;stop()}},[]);
 useEffect(()=>{if(disabled){generation.current++;stop();Shot(null)}},[disabled]);
 async function open(mode=facing){
  if(lock.current||disabled||stream.current)return;const token=++generation.current;lock.current=true;S(true);E('');T('');
  try{if(!navigator.mediaDevices?.getUserMedia)throw Error('Camera unavailable.');
   const media=await navigator.mediaDevices.getUserMedia({video:{facingMode:{ideal:mode},width:{ideal:1920},height:{ideal:1080}},audio:false});
   if(!alive.current||token!==generation.current){media.getTracks().forEach(t=>t.stop());return}
   stream.current=media;const v=video.current;if(!v)throw Error('Camera preview unavailable.');v.srcObject=media;await v.play();if(alive.current&&token===generation.current)A(true);
  }catch(x){stop();if(alive.current)E(x instanceof Error&&x.name==='NotAllowedError'?'Camera permission denied. Allow camera access in your browser settings.':'Camera could not start. Check permission, device and secure connection.')}
  finally{lock.current=false;if(alive.current)S(false)}
 }
 function close(){generation.current++;stop();Shot(null);E('')}
 function flip(){const next=facing==='environment'?'user':'environment';Face(next);if(active){generation.current++;stop();void open(next)}}
 function reset(which:Side){generation.current++;stop();Shot(null);if(which==='front'){F(null);B(null);onReading?.('front',null);onReading?.('back',null)}else{B(null);onReading?.('back',null)}Side(which);onCapture(null);T('');E('')}
 async function take(){
  if(lock.current||busy||!active||disabled)return;const v=video.current;if(!v||v.readyState<2||v.videoWidth<640||v.videoHeight<360){E('Camera is not ready or image resolution is too low. Use a clearer camera.');return}
  const token=++generation.current;lock.current=true;X(true);onProcessing?.(true);E('');T('');
  try{
   const c=document.createElement('canvas'),w=Math.min(v.videoWidth,1600),h=Math.round(v.videoHeight*w/v.videoWidth);c.width=w;c.height=h;const ctx=c.getContext('2d');if(!ctx)throw Error('Camera image processing unavailable.');
   ctx.drawImage(v,0,0,w,h);const warning=checkFrame(ctx.getImageData(0,0,w,h));if(warning){E(warning);return}
   const url=c.toDataURL('image/jpeg',.92),shot=await combineIdImages(url);
   if(!alive.current||token!==generation.current)return;
   if(side==='back'&&front&&await sameIdImage(front,shot)){E('The same image was captured twice. Turn the ID over and retake.');return}
   if(!alive.current||token!==generation.current)return;
   stop();Shot({side,file:shot,url});
  }catch(x){if(alive.current){E(x instanceof Error?x.message:'Image capture failed.');onCapture(null)}}
  finally{lock.current=false;if(alive.current){X(false);onProcessing?.(false)}}
 }
 async function usePhoto(){
  if(lock.current||!shot||disabled)return;const {side:taken,file,url}=shot;const token=++generation.current;lock.current=true;X(true);onProcessing?.(true);E('');T('');let next=false;
  try{
   const nextFront=taken==='front'?file:front,nextBack=taken==='back'?file:null;
   if(taken==='front'){F(file);B(null);onCapture(null);onReading?.('front',null);onReading?.('back',null);if(dual)Side('back')}else B(file);
   if(nextFront&&(!dual||nextBack))onCapture({front:nextFront,back:dual?nextBack:null});
   T('Reading printed ID number locally...');try{const n=await recognizeIdNumber(url,idType);if(alive.current&&token===generation.current){onReading?.(taken,n);T(n?'Possible printed number detected. Enter the number yourself for comparison.':'No reliable number found on this side. Manual document review is still required.')}}catch{if(alive.current&&token===generation.current){onReading?.(taken,null);T('Text recognition unavailable. Manual document review is required.')}}
   next=taken==='front'&&dual&&token===generation.current;
  }finally{lock.current=false;if(alive.current){X(false);onProcessing?.(false);Shot(null);if(next)void open()}}
 }
 if(!supported)return <p className="muted">Select an ID type to start camera capture.</p>;
 const complete=!!front&&(!dual||!!back),step=front&&dual&&!back?2:1,total=dual?2:1;
 return <section className="id-camera id-camera-v2" aria-label="Camera ID capture"><div className="id-camera-head"><div><small className="id-camera-kicker">SECURE ID CAPTURE</small><strong>{required?'Required identity images':'Replacement identity images'}</strong><small>{dual?'Capture both sides of the same physical card.':'Capture the passport page with your photo and information.'} Camera only.</small></div><ShieldCheck size={25}/></div><div className="id-capture-progress"><span>{complete?'Capture complete':'Step '+step+' of '+total}</span><strong>{Number(!!front)+Number(!!back)} / {total} captured</strong></div><div className="id-capture-track"><div style={{width:((Number(!!front)+Number(!!back))/total*100)+'%'}}/></div><div className="id-capture-grid"><ShotPreview file={front} side="front" dual={dual} busy={busy||disabled||starting} onRetake={()=>reset('front')}/>{dual&&<ShotPreview file={back} side="back" dual busy={busy||disabled||starting} onRetake={()=>reset('back')}/>}</div><p className="muted">Use good light, avoid glare and hold the entire document steady. The quality screen checks basic visibility, not authenticity.</p>{!complete&&<button type="button" className="primary id-open" disabled={starting||busy||disabled} onClick={()=>void open()}><Camera size={17}/>{starting?'Opening camera...':'Open camera - '+(dual?side:'information page')}</button>}<dialog ref={dialog} className={'id-full'+(shot?' review':'')} aria-label="ID camera" onCancel={e=>{e.preventDefault();if(!busy)close()}}><div className="id-full-head"><small>{shot?'REVIEW':'VALID ID · STEP '+step+' OF '+total}</small><h2>{shot?'Is it clear?':dual?(side==='front'?'Front of your ID':'Back of your ID'):'Passport information page'}</h2><div className="id-full-bars">{Array.from({length:total},(_,i)=><i key={i} className={i<step?'on':''}/>)}</div></div><div className="id-full-stage" hidden={!!shot}><video ref={video} playsInline muted autoPlay/><div className="id-frame" aria-hidden="true"/><p>{starting?'Opening camera...':'Fit the '+(dual?side+' of the card':'information page')+' inside the frame'}</p></div>{shot&&<div className="id-full-review"><img src={shot.url} alt={'Photo to review: '+shot.side}/><h3>Check before using</h3><ul><li>All four corners are visible</li><li>Text is readable</li><li>No glare or blur</li></ul></div>}{error&&<p role="alert" className="id-full-error">{error}</p>}{shot?<div className="id-full-choose">{busy&&<p role="status">Reading printed ID number locally...</p>}<button type="button" className="primary" disabled={busy||disabled} onClick={()=>void usePhoto()}>Use this photo</button><button type="button" disabled={busy||disabled} onClick={()=>{generation.current++;Shot(null);void open()}}><RefreshCw size={16}/> Retake</button></div>:<div className="id-full-controls"><button type="button" aria-label="Close camera" disabled={busy} onClick={close}><CloseIcon size={20}/></button><button type="button" className="id-shutter" aria-label={'Capture '+(dual?side:'information page')} disabled={!active||busy||disabled} onClick={()=>void take()}/><button type="button" aria-label="Switch camera" disabled={busy||disabled||starting} onClick={flip}><SwitchCamera size={20}/></button></div>}</dialog>{complete?<p role="status" className="success-note"><CheckCircle2 size={16}/> All required sides captured. Review the previews before submitting.</p>:<p className="id-required-note"><AlertCircle size={16}/> {dual?'Both front and back images are required.':'Passport information page is required.'}</p>}{busy&&!shot&&<p role="status">Processing captured image...</p>}{status&&<p role="status">{status}</p>}{error&&!overlay&&<p role="alert" className="registration-field-warning">{error}</p>}<small>Images stay in this session until authenticated upload to ScanSafe private storage. If you lack a suitable ID or camera, contact authorized shelter personnel. Emergency assistance is not conditional on online registration.</small></section>
}
