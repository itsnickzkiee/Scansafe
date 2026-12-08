import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

import tailwindcss from '@tailwindcss/vite'
export default defineConfig(({mode})=>({plugins:[react(),tailwindcss(),{name:'scanner-entry',transformIndexHtml:{order:'pre',handler(html){return mode==='mobile-scanner'?html.replace('/src/main.tsx','/src/mobileScannerMain.tsx').replace(/<link rel="manifest"[^>]*>/,''):html}}},{name:'native-offline-exclusion',generateBundle(_options,bundle){if(mode==='android')for(const key of Object.keys(bundle))if(['service-worker.js','offline.html','manifest.webmanifest'].includes(key))delete bundle[key]},closeBundle(){}}],base:'./',build:mode==='mobile-scanner'||mode==='android'?{}:{rollupOptions:{input:{main:'index.html',scanner:'staff-scanner.html'}}}}))
