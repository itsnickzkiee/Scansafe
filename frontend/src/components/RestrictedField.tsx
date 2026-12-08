import {useState,useEffect,useRef} from 'react';
export const validPersonalName=(s:string)=>/^[\p{L}\p{M}][\p{L}\p{M} .,'’\-]*$/u.test(s.trim())&&s.trim().length<=150;
export const validMobile=(s:string)=>/^09\d{9}$/.test(s);
type Rule='mobile'|'age'|'size'|'name'|'national'|'id';
const ruleConfig={mobile:{max:11,pattern:/[^0-9]/g,help:'11 digits, starting with 09',check:validMobile},age:{max:3,pattern:/[^0-9]/g,help:'Enter a whole number from 1 to 120',check:(v:string)=>/^\d{1,3}$/.test(v)&&Number(v)>=1&&Number(v)<=120},size:{max:2,pattern:/[^0-9]/g,help:'Enter a whole number from 1 to 50',check:(v:string)=>/^\d{1,2}$/.test(v)&&Number(v)>=1&&Number(v)<=50},name:{max:150,pattern:/[^\p{L}\p{M} .,'’\-]/gu,help:'Letters, spaces, apostrophes, periods and hyphens only',check:validPersonalName},national:{max:16,pattern:/[^0-9]/g,help:'Enter the 16-digit card number',check:(v:string)=>/^\d{16}$/.test(v)},id:{max:40,pattern:/[^A-Za-z0-9 /-]/g,help:'Use the exact letters and numbers printed on your ID',check:(v:string)=>/^[A-Za-z0-9][A-Za-z0-9 /-]{1,39}$/.test(v.trim())}};
export function RestrictedField({label,value,onChange,rule,required=true,readOnly=false,disabled=false}:{label:string;value:string;onChange:(v:string)=>void;rule:Rule;required?:boolean;readOnly?:boolean;disabled?:boolean}){
 const [warning,W]=useState(''),[touched,T]=useState(false),r=ruleConfig[rule];const ref=useRef<HTMLInputElement>(null);useEffect(()=>{ref.current?.setCustomValidity(!disabled&&(required||!!value)&&!r.check(value)?r.help:'')},[value,required,disabled,rule]);
 const invalid=!disabled&&(touched||!!value)&&(required||!!value)&&!r.check(value);
 const msg=warning||(invalid?r.help:'');
 return <label className="registration-input-label">{label}<input ref={ref} type={rule==='mobile'?'tel':'text'} inputMode={['age','size','mobile','national'].includes(rule)?'numeric':'text'} required={required&&!disabled} readOnly={readOnly} disabled={disabled} maxLength={r.max} value={value} aria-invalid={!!msg&&!disabled} onBlur={e=>{T(true);e.currentTarget.setCustomValidity((required||!!value)&&!r.check(value)?r.help:'')}} onChange={e=>{const raw=e.target.value,clean=raw.replace(r.pattern,'').slice(0,r.max);W(clean!==raw?'Invalid characters or excess length removed. '+r.help:'');T(true);e.target.setCustomValidity((required||!!clean)&&!r.check(clean)?r.help:'');onChange(clean)}}/>{!disabled&&msg?<small role="alert" className="registration-field-warning">{msg}</small>:<small className="muted">{rule==='mobile'?value.length+'/11 digits':r.help}</small>}</label>
}


