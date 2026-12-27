import {useEffect,useRef,useState} from 'react';
import {Camera as CameraIcon,ScanBarcode,Square} from 'lucide-react';
import {asset} from './UI';
type Camera={init:(o:Record<string,unknown>)=>Camera;start:()=>Promise<boolean>;stop:()=>Promise<boolean>;inspect:()=>{state:string;active:boolean}};
type Found={box:number[][]|null;width:number;height:number;decoded:boolean;source:string;still?:string}|null;
type CameraWindow=Window&{ScanSafeScannerCamera?:Camera};
let library:Promise<Camera>|undefined;
function loadCamera(){
 if((window as CameraWindow).ScanSafeScannerCamera)return Promise.resolve((window as CameraWindow).ScanSafeScannerCamera!);
 if(!library)library=new Promise<Camera>((resolve,reject)=>{
 const el=document.createElement('script');el.src=asset('scanner-camera.js');
 el.onload=()=>{const cam=(window as CameraWindow).ScanSafeScannerCamera;if(cam)resolve(cam);else reject(new Error('Camera module unavailable.'))};
 el.onerror=()=>{el.remove();reject(new Error('Camera module could not load.'))};document.head.appendChild(el);
 }).catch(e=>{library=undefined;throw e});
 return library;
}
let cleanup:Promise<unknown>=Promise.resolve();
export function BarcodeCamera({onCode,disabled}:{onCode:(v:string)=>void|Promise<void>;disabled:boolean}){
 const ref=useRef(onCode);ref.current=onCode;
 const [status,S]=useState('Camera is off.'),[active,A]=useState(false),[busy,B]=useState(false),[state,T]=useState('idle'),[found,F]=useState<Found>(null);
 const mounted=useRef(false),cam=useRef<Camera|null>(null),lock=useRef(false);
 useEffect(()=>{mounted.current=true;return()=>{mounted.current=false;if(cam.current){cleanup=cam.current.stop().catch(()=>{});cam.current=null}}},[]);
 useEffect(()=>{if(disabled&&cam.current?.inspect().active)void cam.current.stop()},[disabled]);
 async function toggle(){
 if(lock.current||disabled)return;lock.current=true;B(true);
 try{if(cam.current?.inspect().active){await cam.current.stop();return}
 await cleanup;const reader=await loadCamera();if(!mounted.current)return;
 cam.current=reader.init({elementId:'scanSafeQrReader',cameraSelectId:'scannerCameraSelect',libraryUrl:asset('vendor/html5-qrcode.min.js'),locatorLibraryUrl:asset('vendor/quagga2.min.js'),
 onDetection:(d:Found)=>{if(mounted.current)F(d)},
 onDecode:async(value:string)=>{if(mounted.current){A(false);await ref.current(value)}},
 onStatus:(update:{state:string;message:string})=>{if(mounted.current){T(update.state);A(['loading','starting','scanning'].includes(update.state));S(update.message||'Camera ready.')}}});
 await reader.start();
 }catch(e){if(mounted.current){S(e instanceof Error?e.message:'Camera unavailable. Use manual input.');T('error');A(false)}}finally{lock.current=false;if(mounted.current)B(false)}
 }
 // Only the locator's own box is drawn: its points are in the same pixels as the video.
 const box=active&&state==='scanning'&&found?.source==='quagga'?found.box:null;
 const still=(state==='processing'||state==='captured')&&found?.source==='still'?found:null;
 return <div className="scanner-camera"><label htmlFor="scannerCameraSelect">Camera</label><select id="scannerCameraSelect" aria-label="Camera selection" disabled={disabled||busy}><option value="">Automatic camera selection</option></select><div className="scan-frame scanner-preview" data-camera-state={state}><div id="scanSafeQrReader"/>{!active&&<div className="scanner-preview-idle"><ScanBarcode size={58} strokeWidth={1.2}/><strong>{state==='captured'?'Barcode captured':'Point camera at barcode'}</strong><small>{state==='captured'?'Select Scan next when ready.':'CODE128 · Full barcode and white edges'}</small></div>}{active&&state==='scanning'&&!box&&<div className="scanner-guide" aria-hidden="true"><span/></div>}{box&&found&&<svg className="scanner-track" viewBox={`0 0 ${found.width} ${found.height}`} style={{aspectRatio:`${found.width} / ${found.height}`}} aria-hidden="true"><polygon points={box.map((p:number[])=>p.join(',')).join(' ')}/></svg>}{still&&<div className="scanner-still"><img src={still.still} alt="Captured barcode"/>{still.box&&<svg className="scanner-track" viewBox={`0 0 ${still.width} ${still.height}`} aria-hidden="true"><polygon points={still.box.map((p:number[])=>p.join(',')).join(' ')}/></svg>}</div>}</div><p role="status" className="scanner-camera-status">{status}</p><button className="primary scanner-start" type="button" disabled={disabled||busy} onClick={()=>void toggle()}>{active?<Square size={17}/>:<CameraIcon size={17}/>} {busy?'Preparing camera…':active?'Stop scanning':state==='captured'?'Scan next':'Start scanning'}</button></div>
}

