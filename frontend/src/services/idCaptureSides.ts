// Explicit document-specific capture rules; unknown types are rejected.
export const supportedIdTypes=['National ID','Barangay ID',"Voter's ID","Driver's License",'School ID','Senior Citizen ID','PWD ID','Passport','Other Government ID'] as const;
export type IdCapture={front:File;back:File|null};
export function requiresIdBack(idType:string){if(!supportedIdTypes.some(t=>t===idType))throw Error('Select a supported ID type.');return idType!=='Passport'}
export function captureComplete(c:IdCapture|null|undefined,idType:string){return !!c?.front&&!!idType&&supportedIdTypes.some(t=>t===idType)&&(idType==='Passport'?!c.back:!!c.back)}
export async function sameIdImage(a:File,b:File){
 if(a.size!==b.size)return false;
 const [x,y]=await Promise.all([a.arrayBuffer(),b.arrayBuffer()]);const aa=new Uint8Array(x),bb=new Uint8Array(y);
 return aa.every((v,i)=>v===bb[i]);
}
export async function validateCaptureSides(c:IdCapture,idType:string){
 const dual=requiresIdBack(idType);
 if(!c?.front||dual&&!c.back||!dual&&c.back)throw Error(dual?'Capture both front and back of the same ID.':'Capture the passport information page only.');
 if(c.back&&await sameIdImage(c.front,c.back))throw Error('The same image cannot be used for both ID sides. Retake the back.');
}
