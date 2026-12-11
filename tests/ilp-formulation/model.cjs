'use strict';
// Bounded exhaustive oracle for the Phase 14A binary ILP, not a production solver.
function solveSmall(households, spaces) {
  const validInt = n => Number.isSafeInteger(n) && n >= 0;
  if (!Array.isArray(households) || !Array.isArray(spaces) || households.length > 8 || spaces.length > 4) throw Error('Oracle bound exceeded');
  if (new Set(households.map(h => h.id)).size !== households.length || new Set(spaces.map(s => s.id)).size !== spaces.length) throw Error('Duplicate identifiers');
  for (const h of households) {
    if (!h.id || !validInt(h.size) || !h.size || !validInt(h.arrivals) || !h.arrivals || h.arrivals > h.size || typeof h.accessible !== 'boolean' || h.eligible !== true || h.reserved !== 0) throw Error('Invalid household snapshot');
    if (h.allowedSpaces && !Array.isArray(h.allowedSpaces)) throw Error('Invalid eligibility');
  }
  for (const s of spaces) {
    if (!s.id || !validInt(s.capacity) || !validInt(s.reserved) || s.reserved > s.capacity || typeof s.accessible !== 'boolean' || typeof s.overflow !== 'boolean' || typeof s.active !== 'boolean') throw Error('Invalid space snapshot');
  }
  const remaining = spaces.map(s => s.capacity - s.reserved);
  const plan = Array(households.length).fill(-1);
  let best = null;
  function score() {
    const v = [0,0,0,0,0];
    for (let i=0;i<plan.length;i++) if (plan[i]>=0) {
      const h=households[i],s=spaces[plan[i]];
      v[0]+=Number(h.accessible);v[1]+=h.arrivals;v[2]++;
      if(s.overflow)v[3]-=h.size;
      if(!h.accessible&&s.accessible)v[4]-=h.size;
    }
    // Input order = queue order; stable sorted space id tie break.
    return v;
  }
  const sorted=spaces.map((s,i)=>i).sort((a,b)=>String(spaces[a].id).localeCompare(String(spaces[b].id)));
  const rank=new Map(sorted.map((j,i)=>[j,i]));
  function better(v,p) {
    if(!best)return true;
    for(let k=0;k<v.length;k++)if(v[k]!==best.score[k])return v[k]>best.score[k];
    for(let k=0;k<p.length;k++){const a=p[k]<0?spaces.length:rank.get(p[k]);const b=best.plan[k]<0?spaces.length:rank.get(best.plan[k]);if(a!==b)return a<b;}
    return false;
  }
  function visit(i) {
    if(i===households.length){const v=score();if(better(v,plan))best={score:v,plan:[...plan]};return;}
    const h=households[i];
    for(const j of sorted){
      const s=spaces[j];
      if(!s.active||remaining[j]<h.size||(h.accessible&&!s.accessible)||(h.allowedSpaces&&!h.allowedSpaces.includes(s.id)))continue;
      plan[i]=j;remaining[j]-=h.size;visit(i+1);remaining[j]+=h.size;
    }
    plan[i]=-1;visit(i+1);
  }
  visit(0);
  return {score:best.score,placements:households.map((h,i)=>({household:h.id,space:best.plan[i]<0?null:spaces[best.plan[i]].id}))};
}
module.exports={solveSmall};