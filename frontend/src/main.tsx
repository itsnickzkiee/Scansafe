import {connectSync} from './services/syncSignals';
import {showNotice,confirmAction,cancelPendingDialogs} from './services/actionDialog';
import {ActionDialogHost} from './components/ActionDialogHost';
import {revokePushBeforeExit,observePushAccount} from './services/nativePushStage';
import {clearBrowserQueue,isolateBrowserQueue} from './services/pendingScanStorage';
import {ConnectionNotice} from './components/ConnectionNotice';
import { useEffect,useState,useRef,Component,lazy,Suspense,type ReactNode } from 'react';
import { createRoot } from 'react-dom/client';
import { HashRouter, Routes, Route, Navigate, useLocation, Link } from 'react-router-dom';
import type { Session } from '@supabase/supabase-js';
import { Layout } from './components/Layout';
import ConnectionDiagnostics from './components/ConnectionDiagnostics';
import { clearRequests } from './services/requestDiagnostics';
import { LoadingScreen,ModuleSkeleton } from './components/LoadingScreen';
import { Login } from './pages/Auth';
import { PublicSignup,SignupContinuation,clearSignupDraft } from './pages/RegistrationForm';
const PublicPortal = lazy(() => import("./pages/modules/PublicPortal"));
import { recoverRegistration } from './services/evacuee';
const Dashboard = lazy(() => import('./pages/modules/Dashboard'));
const Accommodation = lazy(() => import('./pages/modules/Accommodation'));
const Registrations = lazy(() => import('./pages/modules/Registrations'));
const Evacuees = lazy(() => import('./pages/modules/Evacuees'));
import Scanner from './pages/modules/Scanner';
const Needs = lazy(() => import('./pages/modules/Needs'));
const UsersPage = lazy(() => import('./pages/modules/UsersPage'));
const SettingsPage = lazy(() => import('./pages/modules/SettingsPage'));
const Messages = lazy(() => import('./pages/modules/Messages'));
const Announcements = lazy(() => import('./pages/modules/Announcements'));
const Reports = lazy(() => import('./pages/modules/Reports'));
import Notifications from './components/NotificationCenter';
const EvacuationOperations = lazy(() => import('./pages/modules/EvacuationOperations'));
import { supabase,backend,readProfile,type Profile } from './services/supabase';
import './styles.css';
import './premium.css';
class ModuleError extends Component<{children:ReactNode},{failed:boolean}>{
 state={failed:false};static getDerivedStateFromError(){return {failed:true}}
 render(){return this.state.failed?<section className="panel" role="alert"><h2>Unable to open this module</h2><button onClick={()=>location.reload()}>Reload</button></section>:<Suspense fallback={<ModuleSkeleton/>}>{this.props.children}</Suspense>}
}
function PendingModule(){return <section className="panel"><h2>Integration pending</h2><p className="muted">This module is not yet connected to the existing backend. Sample transactions are disabled in this development build.</p><Link to="/app/dashboard" className="button">Return to dashboard</Link></section>}
function RegistrationInfo(){return <div className="login-area"><section className="panel login-card"><h1>Evacuee registration</h1><p>Registration has not yet been migrated to React. Use the existing ScanSafe registration portal until migration is validated.</p><Link to="/" className="button">Back to login</Link></section></div>}
const nativeBuild=import.meta.env.MODE==="android";
function App(){
 const [ready,setReady]=useState(false),[session,setSession]=useState<Session|null|undefined>(undefined),[profile,setProfile]=useState<Profile|null>(null),[error,setError]=useState(''),[retry,setRetry]=useState(0);
 useEffect(()=>{if(!supabase){setSession(null);return;}let active=true,changed=false;
 const {data:{subscription}}=supabase.auth.onAuthStateChange((_event,s)=>{changed=true;if(active){isolateBrowserQueue(s?.user.id??null);setSession(s)}});
 supabase.auth.getSession().then(({data,error})=>{if(active&&!changed){if(error){setError('Unable to restore the session. Sign in again.');setSession(null)}else setSession(data.session)}}).catch(()=>{if(active&&!changed)setSession(null)});
 return()=>{active=false;subscription.unsubscribe()};
 },[]);
 const userId=session?.user.id;const exiting=useRef(false);
 useEffect(()=>{if(!userId||profile?.id!==userId||!['admin','staff','evacuee'].includes(profile.role))return;try{return connectSync(userId)}catch{/* Existing polling continues if Realtime is unavailable. */}},[userId,profile?.id,profile?.role]);
 useEffect(()=>{cancelPendingDialogs()},[userId]);
 useEffect(()=>{if(session!==undefined)isolateBrowserQueue(userId??null);},[userId,session===undefined]);
 useEffect(()=>{if(session!==undefined)void observePushAccount(userId??null).catch(async ()=>{(await showNotice('Previous push enrollment cleanup was not confirmed. Review Android notification settings before enabling push on this account.'))});},[userId,session===undefined]);
 useEffect(()=>{if(profile&&!["admin","staff"].includes(profile.role))clearBrowserQueue()},[profile?.role]);
 // Refresh the live role of an active or suspended staff account. The database remains authoritative.
 useEffect(()=>{if(!userId||!profile||profile.id!==userId||!["staff","suspended_staff"].includes(profile.role))return;let active=true,busy=false;const review=async()=>{if(!active||busy||!navigator.onLine||document.hidden)return;busy=true;try{const fresh=await readProfile(userId);if(active&&fresh.role!==profile.role)setProfile(fresh)}catch{/* Operational RPCs enforce the live role; offline access cannot authorize writes. */}finally{busy=false}};const t=window.setInterval(()=>void review(),15000);const focus=()=>void review();window.addEventListener("focus",focus);window.addEventListener("online",focus);document.addEventListener("visibilitychange",focus);return()=>{active=false;window.clearInterval(t);window.removeEventListener("focus",focus);window.removeEventListener("online",focus);document.removeEventListener("visibilitychange",focus)}},[userId,profile?.id,profile?.role]);
 useEffect(()=>{let active=true;clearRequests();setProfile(null);setError('');if(userId)readProfile(userId).then(p=>{if(active)setProfile(p)}).catch(e=>{if(active)setError(e instanceof Error?e.message:'Unable to load account')});return()=>{active=false}},[userId,retry]);
 async function exit(){if(exiting.current)return;exiting.current=true;try{if(!await confirmAction('Sign out of your ScanSafe account?',{title:'Sign out?',confirmLabel:'Sign out',tone:'danger'}))return;const current=await backend().auth.getSession();if(current.error||current.data.session?.user.id!==userId)throw Error('Account changed.');clearBrowserQueue();if(userId&&profile?.role==="evacuee"){try{await revokePushBeforeExit(userId)}catch{(await showNotice("Push revocation was not fully confirmed. Disable ScanSafe notifications in Android settings and reconnect to review. Sign-out will continue."))}}const {error}=await backend().auth.signOut({scope:'local'});if(error)throw error;clearSignupDraft();setSession(null);setProfile(null)}catch{setError('Sign-out failed. Try again.');await showNotice('Sign-out could not be confirmed. Please try again.',{title:'Sign-out unsuccessful',tone:'warning'})}finally{exiting.current=false}}
 if(!ready)return <LoadingScreen onComplete={()=>setReady(true)}/>;
 if(session===undefined)return <section className="panel" role="status">Restoring your session...</section>;
 if(session&&(!profile||profile.id!==session.user.id))return <section className="panel" role={error?'alert':'status'}>{error||'Loading your ScanSafe account...'} {error&&<button onClick={()=>setRetry(v=>v+1)}>Retry</button>} {error&&session.user.user_metadata?.role==="evacuee"&&<button onClick={async()=>{try{await recoverRegistration();setRetry(v=>v+1)}catch(e){setError(e instanceof Error?e.message:"Recovery unavailable")}}}>Recover registration link</button>} <button onClick={()=>void exit()}>Sign out</button></section>;
 if(session&&profile&&nativeBuild&&profile.role!=="evacuee")return <section className="panel"><h2>Evacuee app only</h2><p>Use the web portal for administrator and staff access.</p><button onClick={()=>void exit()}>Sign out</button></section>;
 if(session&&profile&&profile.role==="suspended_staff")return <section className="panel" role="alert"><h2>Staff operational access suspended</h2><p>Contact your authorized ScanSafe administrator for review. No staff operations are available.</p><button onClick={()=>setRetry(v=>v+1)}>Check access again</button><button onClick={()=>void exit()}>Sign out</button></section>;
 if(session&&profile&&!["admin","staff","evacuee"].includes(profile.role))return <section className="panel"><h2>Unsupported account role</h2><button onClick={()=>void exit()}>Sign out</button></section>;
 const evacuee=!!session&&!!profile&&profile.id===session.user.id&&profile.role==="evacuee";
 const authorized=!nativeBuild&&!!session&&!!profile&&profile.id===session.user.id&&['admin','staff'].includes(profile.role);
 return <HashRouter><Routes>
 <Route path="/" element={authorized?<Navigate to="/app/dashboard" replace/>:evacuee?<Navigate to="/evacuee" replace/>:<Login/>}/>
 <Route path="/register" element={authorized?<Navigate to="/app/dashboard" replace/>:evacuee&&session&&profile?<ModuleError><SignupContinuation key={profile.id} email={session.user.email??""} name={profile.full_name} onExit={exit}/></ModuleError>:<PublicSignup/>}/><Route path="/evacuee" element={evacuee&&session&&profile?<ModuleError><Suspense fallback={<ModuleSkeleton/>}><PublicPortal key={profile.id} owner={profile.id} email={session.user.email??""} name={profile.full_name} onExit={exit}/></Suspense></ModuleError>:<Navigate to="/" replace/>}/>
 <Route path="/app" element={authorized&&profile?<Layout key={profile.id} profile={profile} onExit={exit}/>:<Navigate to="/" replace/>}>
 {authorized&&profile&&<><Route index element={<Navigate to="dashboard" replace/>}/>
 <Route path="dashboard" element={<ModuleError><Dashboard owner={profile?.id??""} canDecide={profile?.role==="admin"}/></ModuleError>}/>
 <Route path="accommodation" element={<ModuleError><Accommodation/></ModuleError>}/>
 <Route path="registrations" element={<ModuleError><Registrations canDecide={profile?.role==="admin"}/></ModuleError>}/><Route path="evacuees" element={<ModuleError><Evacuees canDecide={profile?.role==="admin"}/></ModuleError>}/><Route path="scanner" element={<ModuleError><Scanner key={profile?.id} owner={profile?.id??""}/></ModuleError>}/><Route path="needs" element={<ModuleError><Needs/></ModuleError>}/><Route path="operations" element={profile?.role==="admin"?<ModuleError><EvacuationOperations/></ModuleError>:<Navigate to="/app/dashboard" replace/>}/><Route path="messages" element={<ModuleError><Messages owner={profile?.id??""} canDecide={profile?.role==="admin"}/></ModuleError>}/><Route path="announcements" element={<ModuleError><Announcements key={profile.id} owner={profile.id} canDecide={profile.role==="admin"}/></ModuleError>}/><Route path="notifications" element={<ModuleError><Notifications owner={profile?.id??""}/></ModuleError>}/><Route path="reports" element={<ModuleError><Suspense fallback={<ModuleSkeleton/>}><Reports admin={profile?.role==="admin"}/></Suspense></ModuleError>}/><Route path="users" element={profile?.role==="admin"?<ModuleError><UsersPage/></ModuleError>:<Navigate to="/app/dashboard" replace/>}/><Route path="settings" element={profile?.role==="admin"?<ModuleError><SettingsPage owner={profile.id}/></ModuleError>:<Navigate to="/app/dashboard" replace/>}/><Route path="diagnostics" element={<ModuleError><ConnectionDiagnostics/></ModuleError>}/><Route path="portal" element={<Navigate to="/app/diagnostics" replace/>}/><Route path="*" element={<PendingModule/>}/>
 </>}</Route><Route path="*" element={<Navigate to="/" replace/>}/>
 </Routes></HashRouter>
}
class StartupError extends Component<{children:ReactNode},{failed:boolean}>{
 state={failed:false};
 static getDerivedStateFromError(){return {failed:true}}
 componentDidCatch(error:Error){console.error('ScanSafe startup render error:',error)}
 render(){return this.state.failed?<main><section className="panel" role="alert"><h1>ScanSafe could not open</h1><p>A frontend error interrupted startup. Reload the page or return to sign in.</p><button onClick={()=>{window.location.hash='/';window.location.reload()}}>Return to sign in</button> <button onClick={()=>window.location.reload()}>Reload</button></section></main>:this.props.children}
}
createRoot(document.getElementById('root')!).render(<><ActionDialogHost/><StartupError><ConnectionNotice/><App/></StartupError></>);









if(import.meta.env.PROD&&!nativeBuild&&"serviceWorker" in navigator){
 window.addEventListener("load",()=>{const url=new URL("./service-worker.js",document.baseURI);navigator.serviceWorker.getRegistration(document.baseURI).then(existing=>{if(existing&&existing.active?.scriptURL!==url.href)return;return navigator.serviceWorker.register(url)}).catch(()=>{})});
}







