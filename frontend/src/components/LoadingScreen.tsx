import { useEffect, useState, useRef } from 'react';
import { asset } from './UI';

// Startup splash matches the supplied HTML: stationary seal, a single ring,
// 1.4-second development preview, and a 220ms fade. No horizontal bar.
export function LoadingScreen({ onComplete }: { onComplete: () => void }) {
  const [leaving, setLeaving] = useState(false);
  const complete = useRef(onComplete);
  useEffect(() => { complete.current = onComplete; }, [onComplete]);
  useEffect(() => {
    let active = true;
    const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    let minimumTimer: number | undefined;
    let fadeTimer: number | undefined;
    let assetTimer: number | undefined;
    const logo = new Image();
    const assetReady = new Promise<void>(resolve => {
      const done = () => { window.clearTimeout(assetTimer); resolve(); };
      logo.onload = done;
      logo.onerror = done;
      assetTimer = window.setTimeout(done, 5000);
      logo.src = asset('official-logo.png');
      if (logo.complete) done();
    });
    const minimum = import.meta.env.DEV && !reduced ? 1400 : 0;
    const previewReady = new Promise<void>(resolve => {
      minimumTimer = window.setTimeout(resolve, minimum);
    });
    void Promise.all([assetReady, previewReady]).then(() => {
      if (!active) return;
      if (reduced) { complete.current(); return; }
      setLeaving(true);
      fadeTimer = window.setTimeout(() => { if (active) complete.current(); }, 220);
    });
    return () => {
      active = false;
      logo.onload = null;
      logo.onerror = null;
      window.clearTimeout(minimumTimer);
      window.clearTimeout(fadeTimer);
      window.clearTimeout(assetTimer);
    };
  }, []);
  return (
    <div className={`ss-startup ${leaving ? 'ss-startup-leaving' : ''}`} role="status" aria-live="polite">
      <div className="ss-startup-inner">
        <div className="ss-startup-ring">
          <img src={asset('official-logo.png')} alt="Barangay Abangan Norte official seal" />
        </div>
        <h1>Scan<span>Safe</span></h1>
        <p>Preparing interface…</p>
        <small>Evacuation and shelter management system</small>
      </div>
    </div>
  );
}

// Suspense displays this only while a route is being imported.
export function ModuleSkeleton() {
  return (
    <section className="module-loading ss-module-loading" role="status" aria-live="polite" aria-busy="true">
      <div className="ss-module-caption"><span className="ss-module-spinner" aria-hidden="true"/> Opening module…</div>
      <div className="ss-skel-head" aria-hidden="true"><i className="skeleton"/><i className="skeleton"/></div>
      <div className="ss-skel-strip" aria-hidden="true">{[0, 1, 2, 3].map(n => <i className="skeleton" key={n}/>)}</div>
      <div className="ss-skel-card" aria-hidden="true">{[0, 1, 2, 3, 4].map(n => <i className="skeleton" key={n}/>)}</div>
    </section>
  );
}
