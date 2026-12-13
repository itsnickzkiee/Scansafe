// Calendar dates are evaluated in Philippine local time, not the device's timezone.
export function manilaDate(now=new Date()):string{
 const p=new Intl.DateTimeFormat('en-US',{timeZone:'Asia/Manila',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(now);
 const get=(k:string)=>p.find(x=>x.type===k)?.value??'';
 return get('year')+'-'+get('month')+'-'+get('day');
}
export function ageAtDate(birth:string,today=manilaDate()):number|null{
 if(!/^\d{4}-\d{2}-\d{2}$/.test(birth)||birth< '0001-01-01'||birth>today)return null;
 const d=new Date(birth+'T00:00:00Z');
 if(!Number.isFinite(d.getTime())||d.toISOString().slice(0,10)!==birth)return null;
 const age=Number(today.slice(0,4))-Number(birth.slice(0,4))-(today.slice(5)<birth.slice(5)?1:0);
 return age>=0&&age<=120?age:null;
}
export function requireAdultBirthDate(birth:string,today=manilaDate()):number{
 const age=ageAtDate(birth,today);
 if(age===null)throw Error('Enter a valid date of birth.');
 if(age<18)throw Error('You must be at least 18 years old to register as a household representative. Minors may be included as household members.');
 return age;
}
