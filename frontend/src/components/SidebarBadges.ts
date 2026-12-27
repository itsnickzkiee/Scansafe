import { useEffect, useState } from 'react';
import { readDashboardSnapshot } from '../services/dashboard';
import { readContacts } from '../services/communications';

// Count badges in the sidebar. A failed read only hides that badge.
export function useSidebarBadges() {
  const [badges, setBadges] = useState<Record<string, number>>({});
  useEffect(() => {
    let active = true, busy = false;
    const read = async () => {
      if (busy || document.hidden || !navigator.onLine) return;
      busy = true;
      const [snapshot, contacts] = await Promise.allSettled([readDashboardSnapshot(), readContacts()]);
      if (active) setBadges({
        registrations: snapshot.status === 'fulfilled' ? Number(snapshot.value.pending) || 0 : 0,
        messages: contacts.status === 'fulfilled' ? contacts.value.reduce((n, c) => n + (Number(c.unread_count) || 0), 0) : 0,
      });
      busy = false;
    };
    void read();
    const timer = window.setInterval(() => void read(), 30000);
    const wake = () => void read();
    document.addEventListener('visibilitychange', wake);
    return () => { active = false; window.clearInterval(timer); document.removeEventListener('visibilitychange', wake); };
  }, []);
  return badges;
}
