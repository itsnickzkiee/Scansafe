// Deliberately volatile: no barcode, member identity or write payload is persisted.
export type PendingScan={code:string;capturedAt:string};
export const MAX_PENDING=20;
export function capturePending(rows:PendingScan[],raw:string,now:string):PendingScan[]{
 const code=raw.trim();if(!code||code.length>200||/[\x00-\x1f\x7f]/.test(code))throw Error('Invalid barcode format.');
 if(rows.some(r=>r.code===code))return rows;
 if(rows.length>=MAX_PENDING)throw Error('Review pending scans before capturing more.');
 if(!Number.isFinite(Date.parse(now)))throw Error('Invalid capture time.');
 return [...rows,{code,capturedAt:now}];
}
export function removePending(rows:PendingScan[],code:string){return rows.filter(r=>r.code!==code)}
export function maskPending(code:string){return code.length<=4?'••••':'••••'+code.slice(-4)}

