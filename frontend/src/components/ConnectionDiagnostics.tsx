import {useState} from 'react';
import {Card,Table} from './UI';
import {recentRequests,clearRequests,type RequestEvent} from '../services/requestDiagnostics';
export default function ConnectionDiagnostics(){
 const [rows,R]=useState<RequestEvent[]>(()=>recentRequests()),[copy,C]=useState('');
 const errors=rows.filter(r=>r.outcome==='error');
 const explanation=(c:string)=>['PGRST202','42883'].includes(c)?'RPC missing or signature mismatch': ['42703','PGRST204'].includes(c)?'Column mismatch': ['42501','PGRST301'].includes(c)?'Permission or authentication': ['42P01','PGRST205'].includes(c)?'Table missing':c==='NETWORK'?'Network request failed':'Inspect endpoint compatibility';
 return <Card title="Connection diagnostics" action={<button onClick={()=>{R(recentRequests());C('')}}>Refresh log</button>}><p className="muted">Development troubleshooting only. Open a module, reproduce the issue, then return here and refresh. This log records endpoint names, HTTP status and database error codes only; no request bodies, personal records, tokens or URLs are retained.</p><p>{errors.length} failed requests in the last {rows.length} observed calls. A missing optional RPC may be followed by a successful fallback.</p><Table headers={['Time','Operation','HTTP','Code','Result']} rows={rows.map(r=>[r.at,r.operation,r.status||'Network',r.code||'—',r.outcome==='ok'?'HTTP success':explanation(r.code)])}/><div className="flex flex-wrap gap-2"><button onClick={async()=>{try{await navigator.clipboard.writeText(JSON.stringify(rows,null,2));C('Diagnostic log copied.')}catch{C('Clipboard unavailable. Use the displayed table.')}}}>Copy diagnostic log</button><button onClick={()=>{clearRequests();R([]);C('Log cleared.')}}>Clear log</button></div>{copy&&<p role="status">{copy}</p>}</Card>
}

