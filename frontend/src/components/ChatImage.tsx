import {useEffect,useState} from 'react';
import {Image as ImageIcon,X} from 'lucide-react';
import {readChatImage,type ChatAttachment} from '../services/chatImages';
export function ChatImage({attachment,owner}:{attachment:ChatAttachment;owner:string}){
 const [url,U]=useState(''),[error,E]=useState(false),[large,L]=useState(false),[retry,R]=useState(0);
 useEffect(()=>{let active=true,object='';U('');E(false);L(false);readChatImage(attachment,owner).then(blob=>{if(active){object=URL.createObjectURL(blob);U(object)}}).catch(()=>{if(active)E(true)});return()=>{active=false;if(object)URL.revokeObjectURL(object)}},[attachment.object_path,attachment.byte_size,attachment.mime,owner,retry]);
 return <div className="scansafe-chat-image">{error?<button onClick={()=>R(v=>v+1)}><ImageIcon size={16}/> Image unavailable · retry</button>:url?<button type="button" className="scansafe-chat-thumb" onClick={()=>L(true)} aria-label="Enlarge attached image"><img src={url} alt="Message attachment" loading="lazy" onError={()=>E(true)}/></button>:<span role="status">Loading image…</span>}{large&&url&&<dialog open className="scansafe-chat-lightbox" aria-label="Attached image" onKeyDown={e=>{if(e.key==='Escape')L(false)}}><button autoFocus onClick={()=>L(false)} aria-label="Close image"><X size={22}/></button><img src={url} alt="Message attachment"/></dialog>}</div>
}
