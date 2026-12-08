export type RequestEvent={at:string;operation:string;status:number;code:string;outcome:'ok'|'error'};
const events:RequestEvent[]=[];
export function recentRequests(){return events.slice()}
export function clearRequests(){events.length=0}
function add(operation:string,status:number,code:string,outcome:RequestEvent['outcome']){
 events.unshift({at:new Date().toLocaleTimeString(),operation,status,code,outcome});if(events.length>80)events.pop();
}
export async function trackedFetch(input:RequestInfo|URL,init?:RequestInit):Promise<Response>{
 let operation='';
 try{const url=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url);const match=url.pathname.match(/^\/rest\/v1\/(rpc\/)?([a-zA-Z0-9_]+)\/?$/);if(match)operation=(match[1]?'RPC ':'Table ')+match[2]}catch{}
 try{
 const response=await fetch(input,init);
 if(operation){let code='';if(!response.ok){try{const d=await response.clone().json();if(typeof d?.code==='string'&&/^[A-Z0-9]{4,12}$/.test(d.code))code=d.code}catch{}}
 add(operation,response.status,code,response.ok?'ok':'error')}
 return response;
 }catch(error){if(operation)add(operation,0,'NETWORK','error');throw error}
}

