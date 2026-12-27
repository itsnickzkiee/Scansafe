import { useEffect, useRef, useState } from 'react';
import { NavLink, Outlet, useLocation, useNavigate } from 'react-router-dom';
import { LayoutDashboard, ClipboardList, Users, ScanBarcode, Map, Package, ShieldCheck, MessageSquare, Megaphone, BarChart3, UserCog, Settings, Globe, PanelLeftClose, PanelLeftOpen, Bell, ChevronDown, LogOut, ArrowLeft } from 'lucide-react';
import { Brand } from './UI';
import { useSidebarBadges } from './SidebarBadges';
import { useNotifications,NotificationList } from './NotificationCenter';
import type { Profile } from '../services/supabase';
import './sidebar-edge.css';
import './dashboard-return.css';
import './communications-layout.css';

const groups: [string, [string, string, typeof LayoutDashboard][]][] = [
  ['OVERVIEW', [['dashboard', 'Dashboard', LayoutDashboard]]],
  ['EVACUATION OPERATIONS', [
    ['registrations', 'Registration Requests', ClipboardList],
    ['evacuees', 'Evacuees', Users],
    ['scanner', 'Barcode Scanner', ScanBarcode],
    ['accommodation', 'Accommodation Map', Map],
    ['needs', 'Needs Requests', Package],
    ['operations', 'Evacuation Operations', ShieldCheck],
  ]],
  ['COMMUNICATION & REPORTS', [['messages', 'Messages', MessageSquare], ['announcements','Announcements',Megaphone], ['reports', 'Reports & Analytics', BarChart3]]],
  ['ADMINISTRATION', [['users', 'User Management', UserCog], ['settings', 'Settings', Settings], ['diagnostics', 'Connection Diagnostics', Globe]]],
];
const mobileQuery = '(max-width: 760px)';
// Pages that render their own title and actions.
const premiumPages = ['/app/evacuees', '/app/registrations', '/app/accommodation', '/app/needs', '/app/operations', '/app/messages', '/app/announcements', '/app/reports', '/app/users', '/app/settings', '/app/dashboard'];

export function Layout({ onExit, profile }: { onExit: () => Promise<void>; profile: Profile }) {
  const [hidden, setHidden] = useState(false);
  const [mobileOpen, setMobileOpen] = useState(false);
  const [mobile, setMobile] = useState(() => window.matchMedia(mobileQuery).matches);
  const [menu, setMenu] = useState('');
  const [exitBusy,setExitBusy]=useState(false);
  const notifications=useNotifications();
  const badges=useSidebarBadges();
  const loc = useLocation();
  const navigate = useNavigate();
  const toggle = useRef<HTMLButtonElement>(null);
  const side = useRef<HTMLElement>(null);
  const expanded = mobile ? mobileOpen : !hidden;

  function closeMobile() {
    setMobileOpen(false);
    requestAnimationFrame(() => toggle.current?.focus());
  }
  function toggleSidebar() {
    setMenu('');
    if (mobile) {
      if (mobileOpen) closeMobile();
      else setMobileOpen(true);
    } else {
      setHidden(value => !value);
    }
  }

  useEffect(() => {
    const q = window.matchMedia(mobileQuery);
    const change = () => {
      setMobile(q.matches);
      setMobileOpen(false);
      if (side.current?.contains(document.activeElement)) {
        requestAnimationFrame(() => toggle.current?.focus());
      }
    };
    q.addEventListener('change', change);
    return () => q.removeEventListener('change', change);
  }, []);
  useEffect(() => {
    setMobileOpen(false);
    setMenu('');
    window.scrollTo(0, 0);
  }, [loc.pathname]);
  useEffect(() => {
    if (!mobileOpen) return;
    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    toggle.current?.focus();
    return () => { document.body.style.overflow = previousOverflow; };
  }, [mobileOpen]);
  useEffect(() => {
    const handleKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && (mobileOpen || menu)) {
        setMobileOpen(false);
        setMenu('');
        requestAnimationFrame(() => toggle.current?.focus());
      }
      if (e.key !== 'Tab' || !mobileOpen) return;
      // The edge toggle is deliberately outside the drawer so it never disappears.
      const controls = [toggle.current, ...Array.from(side.current?.querySelectorAll<HTMLElement>('a[href],button:not([disabled])') ?? [])].filter((el): el is HTMLElement => el !== null);
      if (!controls.length) return;
      const first = controls[0];
      const last = controls[controls.length - 1];
      if (!controls.includes(document.activeElement as HTMLElement)) {
        e.preventDefault();
        (e.shiftKey ? last : first).focus();
      } else if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    };
    document.addEventListener('keydown', handleKey);
    return () => document.removeEventListener('keydown', handleKey);
  }, [mobileOpen, menu]);

  const isDashboard = loc.pathname.replace(/\/+$/, '') === '/app/dashboard' || loc.pathname.replace(/\/+$/, '') === '/app';
  const name = loc.pathname.replace(/\/+$/, '') === '/app/notifications' ? 'Notifications' : groups.flatMap(([, entries]) => entries).find(([path]) => loc.pathname.replace(/\/+$/, '').endsWith('/' + path))?.[1] ?? 'Dashboard';
  return (
    <div className={`shell ss-edge-shell ${hidden ? 'nav-hidden' : ''} ${mobileOpen ? 'mobile-open' : ''}`}>
      <button type="button" className="backdrop" aria-label="Close navigation" tabIndex={-1} hidden={!mobileOpen} onClick={closeMobile} />
      <button
        type="button"
        ref={toggle}
        className="ss-sidebar-edge"
        aria-label={expanded ? 'Hide sidebar' : 'Show sidebar'}
        aria-expanded={expanded}
        aria-controls="sidebar"
        title={expanded ? 'Hide sidebar' : 'Show sidebar'}
        onClick={toggleSidebar}
      >
        {expanded ? <PanelLeftClose size={20} aria-hidden="true" /> : <PanelLeftOpen size={20} aria-hidden="true" />}
      </button>
      <aside ref={side} id="sidebar" inert={!expanded} aria-hidden={!expanded}>
        <div className="ss-side-brand"><Brand /><small>Evacuation system</small></div>
        <nav aria-label="Main navigation">
          {groups.map(([group, entries]) => (
            <div key={group}>
              <p className="nav-group">{group}</p>
              {entries.filter(([path]) => profile.role === "admin" || !["users","settings","operations"].includes(path)).map(([path, label, Icon]) => (
                <NavLink key={path} to={`/app/${path}`} className={({ isActive }) => isActive ? 'active' : ''} onClick={() => { if (mobile) closeMobile(); }}>
                  <Icon size={18} aria-hidden="true" /><span>{label}</span>{badges[path]>0&&<em className="ss-nav-badge" aria-label={`${badges[path]} ${path==='messages'?'unread':'pending'}`}>{badges[path]>99?'99+':badges[path]}</em>}
                </NavLink>
              ))}
            </div>
          ))}
        </nav>
        <div className="sidebar-foot"><b>Barangay Abangan Norte</b>Marilao, Bulacan</div>
      </aside>
      <div className="workspace" inert={mobile && mobileOpen}>
        <header>
          <div className="breadcrumb">{name}</div>
          <div className="header-right">
            <span className="connection"><span /> Connected account</span>
            <div className="relative">
              <button className="icon-btn" aria-label="Notifications" aria-expanded={menu === 'notifications'} onClick={() => setMenu(menu === 'notifications' ? '' : 'notifications')}><Bell size={20} />{!notifications.error&&Number(notifications.data?.unread_count)>0&&<span className="unread-pill">{notifications.data?.unread_count}</span>}</button>
              {menu === 'notifications' && <div className="popover ss-notification-popover" role="region" aria-label="Notification inbox"><div className="ss-notification-heading"><strong>Notifications</strong><button type="button" className="ss-notification-close" aria-label="Close notifications" onClick={()=>setMenu("")}>×</button></div><NotificationList state={notifications} owner={profile.id} compact onNavigate={()=>setMenu('')}/><button className="ss-notification-all" onClick={()=>{setMenu("");navigate("/app/notifications")}}>View all notifications</button></div>}
            </div>
            <div className="relative">
              <button className="profile" aria-expanded={menu === 'profile'} onClick={() => setMenu(menu === 'profile' ? '' : 'profile')}><span className="avatar">{(profile.full_name||profile.role).charAt(0).toUpperCase()}</span><span className="profile-label">{profile.full_name||profile.role}<small>{profile.role==="admin"?"Administrator":"Shelter Staff"}</small></span><ChevronDown size={16} /></button>
              {menu === 'profile' && <div className="popover"><button disabled={exitBusy} onClick={async () => { setExitBusy(true); try{await onExit()}finally{setExitBusy(false)} }}><LogOut size={16} /> Sign out</button></div>}
            </div>
          </div>
        </header>
        <main key={loc.pathname} className={premiumPages.includes(loc.pathname)?'page-enter pg-main':loc.pathname==="/app/notifications"?"page-enter registration-page":loc.pathname==="/app/scanner"?"page-enter scanner-page":"page-enter"}>{!premiumPages.includes(loc.pathname)&&<><div className="ss-dashboard-return-row" hidden={isDashboard}><button type="button" className="ss-dashboard-return" onClick={()=>navigate('/app/dashboard')}><ArrowLeft size={17} aria-hidden="true"/> Back to Dashboard</button></div><h1>{name === 'Dashboard' ? 'Operations Dashboard' : name === 'Evacuees' ? 'Evacuee Management' : name}</h1></>}<Outlet context={notifications}/></main>
      </div>
    </div>
  );
}















