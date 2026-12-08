import fs from 'node:fs';
for(const name of ['service-worker.js','offline.html','manual-contingency.html','manifest.webmanifest'])fs.rmSync(new URL('../dist-android/'+name,import.meta.url),{force:true});
fs.rmSync(new URL('../dist-android/downloads',import.meta.url),{recursive:true,force:true});
const index=new URL('../dist-android/index.html',import.meta.url);
fs.writeFileSync(index,fs.readFileSync(index,'utf8').replace(/<link rel="manifest"[^>]*>/,''));
