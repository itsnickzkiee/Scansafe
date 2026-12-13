import {supportedIdTypes} from './idCaptureSides';
// Local format policy, not government database authentication.
// National ID uses the printed 16-digit PCN; never request the confidential PSN.
export function canonicalIdNumber(type:string,value:string):string{
 const v=value.trim();
 if(!supportedIdTypes.some(t=>t===type))throw Error('Select a supported ID type.');
 if(type==='National ID'){
  if(!/^(?:[0-9]{16}|[0-9]{4}(?:[ -][0-9]{4}){3})$/.test(v))throw Error('Enter the 16-digit printed National ID card number (PCN).');
  return v.replace(/[ -]/g,'');
 }
 if(v.length<2||v.length>40||!/^[A-Za-z0-9]+(?:[ /-][A-Za-z0-9]+)*$/.test(v)||!/[0-9]/.test(v))throw Error('Enter the printed ID number (2–40 characters, including a digit; separators only between letters or numbers).');
 return v.toUpperCase().replace(/[ /-]/g,'');
}
export function idNumberError(type:string,value:string){try{canonicalIdNumber(type,value);return ''}catch(e){return e instanceof Error?e.message:'Check printed ID number.'}}
export type OCRStatus='match'|'mismatch'|'manual'|'waiting';
export type OCRReading={front:string|null;back:string|null};
export function compareIdNumber(type:string,entered:string,reading:OCRReading,finished:boolean):OCRStatus{
 if(!finished)return 'waiting';
 let n:string;
 try{n=canonicalIdNumber(type,entered)}catch{return 'waiting'}
 const values=[reading.front,reading.back].flatMap(v=>{try{return v?[canonicalIdNumber(type,v)]:[]}catch{return []}});
 const unique=[...new Set(values)];
 if(unique.length!==1)return 'manual'; // conflicting/ambiguous recognition is not evidence of a mismatch.
 return unique[0]===n?'match':'mismatch';
}
