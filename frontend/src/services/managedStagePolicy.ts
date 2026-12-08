export function managedStageAllowed(dev:boolean,flag:unknown,api:string|undefined,host:string){
 if(!dev||flag!=='true'||!api||!['localhost','127.0.0.1','[::1]'].includes(host))return false;
 try{const u=new URL(api);return ['http:','https:'].includes(u.protocol)&&['localhost','127.0.0.1','[::1]'].includes(u.hostname)&&!u.username&&!u.password&&!u.search&&!u.hash&&(u.pathname==='/'||u.pathname==='');}catch{return false}
}
