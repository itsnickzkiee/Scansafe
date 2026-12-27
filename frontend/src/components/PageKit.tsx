import { useEffect, useState, type ReactNode } from 'react';
import { ChevronDown } from 'lucide-react';

// Shared building blocks for the premium admin pages.
export function PageHead({ title, sub, children }: { title: string; sub: ReactNode; children?: ReactNode }) {
  return <div className="pg-head"><div><h1>{title}</h1><p>{sub}</p></div>{children && <div className="pg-actions">{children}</div>}</div>;
}
export type StatItem = { label: string; value: ReactNode; hint?: ReactNode; active?: boolean; onClick?: () => void };
export function StatStrip({ items }: { items: StatItem[] }) {
  return <div className="pg-stats">{items.map(item => {
    const body = <><small>{item.label}</small><strong>{item.value}</strong>{item.hint && <span>{item.hint}</span>}</>;
    return item.onClick
      ? <button type="button" key={item.label} className={item.active ? 'active' : ''} aria-pressed={!!item.active} onClick={item.onClick}>{body}</button>
      : <div key={item.label}>{body}</div>;
  })}</div>;
}
// Collapsed secondary panel. It opens by itself when `alert` is true.
export function Collapse({ title, note, alert = false, children }: { title: string; note?: ReactNode; alert?: boolean; children: ReactNode }) {
  const [open, setOpen] = useState(alert);
  useEffect(() => { if (alert) setOpen(true); }, [alert]);
  return <section className={'pg-collapse' + (open ? ' open' : '') + (alert ? ' alert' : '')}>
    <button type="button" className="pg-collapse-head" aria-expanded={open} onClick={() => setOpen(v => !v)}>
      <span><strong>{title}</strong>{note && <small>{note}</small>}</span><em>{open ? 'Hide' : 'Show'} <ChevronDown size={16} aria-hidden="true" /></em>
    </button>
    <div className="pg-collapse-body" hidden={!open}>{children}</div>
  </section>;
}
export const initials = (name: string) => name.split(' ').filter(Boolean).slice(0, 2).map(v => v[0]).join('').toUpperCase();
export const clock = (ms?: number | null) => ms ? new Date(ms).toLocaleTimeString('en-PH', { timeZone: 'Asia/Manila', hour: 'numeric', minute: '2-digit' }) : null;
