import {useEffect,useRef,useState} from 'react';
import {Camera,RefreshCw,CheckCircle2,Square} from 'lucide-react';
import {checkFrame,combineIdImages,recognizeIdNumber} from '../services/idCapture';
type Shot={url:string;quality:string};
export function IdCamera({idType,required=true,captured,onCapture,onNumber,onProcessing,disabled=false}:{idType:string;required?:boolean;captured?:File|null;onCapture:(file:File|null)=>void;onNumber?:(number:string)=>void;onProcessing?:(busy:boolean)=>void;disabled?:boolean}){
 const dual=idType==='National ID',video=useRef<HTMLVideoElement>(null),stream=useRef<MediaStream|null>(null),alive=useRef(false),generation=useRef(0),lock=useRef(false);
 const [active,A]=useState(false),[starting,S]=useState(false),[front,F]=useState<Shot|null>(null),[back,B]=useState<Shot|null>(null),[side,Side]=useState<'front'|'back'>('front'),[error,E]=useState(''),[status,T]=useState(''),[busy,X]=useState(false);
 function stop(){stream.current?.getTracks().forEach(t=>t.stop());stream.current=null;if(video.current)video.current.srcObject=null;if(alive.current)A(false)}
 useEffect(()=>{alive.current=true;return()=>{alive.current=false;generation.current++;stop()}},[]);
 useEffect(()=>{if(disabled)stop()},[disabled]);
 async function open(){
  if(lock.current||disabled||stream.current)return;const token=++generation.current;lock.current=true;S(true);E('');T('');
  try{if(!navigator.mediaDevices?.getUserMedia)throw Error('Camera unavailable. Use localhost or HTTPS and a device with a camera.');
   const media=await navigator.mediaDevices.getUserMedia({video:{facingMode:{ideal:'environment'},width:{ideal:1920},height:{ideal:1080}},audio:false});
   if(!alive.current||token!==generation.current){media.getTracks().forEach(t=>t.stop());return}
   stream.current=media;const v=video.current;if(!v)throw Error('Camera preview unavailable.');v.srcObject=media;await v.play();if(alive.current&&token===generation.current)A(true);
  }catch(x){stop();if(alive.current)E(x instanceof Error&&x.name==='NotAllowedError'?'Camera permission denied. Allow camera access in your browser settings.':'Camera could not start. Check permission, device and secure connection.')}
  finally{lock.current=false;if(alive.current)S(false)}
 }
 function reset(which:'front'|'back'){generation.current++;stop();if(which==='front'){F(null);B(null);onNumber?.('')}else B(null);Side(which);onCapture(null);T('');E('')}
 async function take(){
  if(lock.current||busy||!active||disabled)return;
  const v=video.current;if(!v||v.readyState<2||v.videoWidth<640){E('Camera is not ready or image resolution is too low. Use a clearer camera.');return}
  const token=++generation.current;lock.current=true;X(true);onProcessing?.(true);E('');T('');
  try{
   const c=document.createElement('canvas'),w=Math.min(v.videoWidth,1600),h=Math.round(v.videoHeight*w/v.videoWidth);
   c.width=w;c.height=h;const ctx=c.getContext('2d');if(!ctx)throw Error('Camera image processing unavailable.');
   ctx.drawImage(v,0,0,w,h);const warning=checkFrame(ctx.getImageData(0,0,w,h));
   if(warning){E(warning);return}
   const shot:Shot={url:c.toDataURL('image/jpeg',.92),quality:'Basic image quality check passed'};
   stop();
   const nextFront=side==='front'?shot:front,nextBack=side==='back'?shot:back;
   if(side==='front'){F(shot);B(null);onCapture(null);onNumber?.('');if(dual)Side('back')}else B(shot);
   if(nextFront&&(!dual||nextBack)){const result=await combineIdImages(nextFront.url,dual?nextBack?.url:undefined);if(alive.current&&token===generation.current)onCapture(result)}
   if(side==='front'){
    T('Reading card number locally...');
    try{const n=await recognizeIdNumber(shot.url,idType);
     if(alive.current&&token===generation.current){if(n){onNumber?.(n);T('Possible card number detected. Compare it with the original ID and correct if needed.')}else T('No unique card number detected. Enter the printed number manually.')}
    }catch{if(alive.current&&token===generation.current)T('Text recognition unavailable. Enter the printed number manually.')}
   }else T('Back captured. Review both sides and the ID number.');
  }catch(x){if(alive.current){E(x instanceof Error?x.message:'Image capture failed.');onCapture(null)}}
  finally{lock.current=false;if(alive.current){X(false);onProcessing?.(false)}}
 }
 if(!idType)return <p className="muted">Select an ID type to start camera capture.</p>;
 return <section className="id-camera" aria-label="Camera ID capture"><div className="id-camera-head"><div><strong>Live ID capture {required?'(required)':'(optional)'}</strong><small>{dual?'National ID: capture front and back':'Capture the side showing the printed ID number'}. No gallery upload.</small></div><Camera size={21}/></div><div className="id-side-list"><span className={front?'done':''}>{front?<CheckCircle2 size={16}/>:null}Front</span>{dual&&<span className={back?'done':''}>{back?<CheckCircle2 size={16}/>:null}Back</span>}</div><div className="id-camera-preview" style={{display:active||starting?'block':'none'}}><video ref={video} playsInline muted autoPlay/><div className="id-guide"><span>Align {side} of ID inside frame</span></div></div><p className="muted">Hold the entire card steady in good light. Avoid reflections, shadows and covered text. The basic quality check is not an authenticity check.</p><div className="flex gap-2 flex-wrap">{!active&&(!front||dual&&!back)&&<button type="button" disabled={starting||busy||disabled} onClick={()=>void open()}><Camera size={16}/>{starting?'Opening camera...':'Open camera — '+side}</button>}{active&&<><button type="button" className="primary" disabled={busy||disabled} onClick={()=>void take()}><Camera size={16}/>Capture {side}</button><button type="button" onClick={()=>{generation.current++;stop()}}><Square size={16}/>Stop camera</button></>}</div>{(front||back)&&<div className="id-capture-grid">{([['front',front],['back',back]] as const).filter(([_,shot])=>!!shot).map(([k,shot])=><div key={k}><img src={shot!.url} alt={'Captured '+k+' of ID'}/><small>{shot!.quality}</small><button type="button" disabled={busy||disabled} onClick={()=>reset(k)}><RefreshCw size={14}/>Retake {k}</button></div>)}</div>}{captured&&<p role="status" className="success-note">Required camera image(s) captured.</p>}{captured&&!front&&<button type="button" disabled={disabled||busy} onClick={()=>reset('front')}>Retake ID</button>}{busy&&<p role="status">Processing captured image...</p>}{status&&<p role="status">{status}</p>}{error&&<p role="alert" className="registration-field-warning">{error}</p>}<small>Images stay in the current session until authenticated submission to ScanSafe private storage. Contact shelter personnel if you cannot use a camera or do not have an ID. Emergency assistance is not conditional on online registration.</small></section>
}


