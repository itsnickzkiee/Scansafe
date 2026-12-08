// Integration boundary: replace demo state with authorized backend operations.
// This helper is deliberately not connected to production until endpoints are agreed.
export class ApiError extends Error { constructor(public status:number,message:string){super(message);} }
export function createApi(baseUrl:string,getAccessToken:()=>Promise<string|null>){
 return async function request<T>(path:string,init:RequestInit={}):Promise<T>{
  const token=await getAccessToken();
  if(!token)throw new ApiError(401,'Sign in to continue.');
  const headers=new Headers(init.headers);headers.set('Authorization',`Bearer ${token}`);headers.set('Accept','application/json');if(init.body && !headers.has('Content-Type'))headers.set('Content-Type','application/json');
  const response=await fetch(`${baseUrl.replace(/\/$/,'')}/${path.replace(/^\//,'')}`,{...init,headers});
  if(!response.ok)throw new ApiError(response.status,'The request could not be completed.');
  return (response.status===204?undefined:await response.json()) as T;
 }
}
