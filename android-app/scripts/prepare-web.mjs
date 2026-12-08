import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawnSync} from 'node:child_process';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
const frontend=path.resolve(root,'../frontend');
const result=spawnSync(process.platform==='win32'?'npm.cmd':'npm',['run','build:android'],{cwd:frontend,stdio:'inherit',shell:process.platform==='win32'});
if(result.status!==0)throw Error('React Android build failed.');
const src=path.join(frontend,'dist-android'),dst=path.join(root,'www');
if(!fs.existsSync(path.join(src,'index.html'))||!fs.existsSync(path.join(src,'assets','vendor','JsBarcode.all.min.js')))throw Error('Incomplete native bundle.');
if(fs.existsSync(path.join(src,'service-worker.js')))throw Error('Native bundle must not contain a service worker.');
fs.mkdirSync(dst,{recursive:true});
for(const entry of fs.readdirSync(dst)){fs.rmSync(path.join(dst,entry),{recursive:true,force:true})}
fs.cpSync(src,dst,{recursive:true});
console.log('Prepared React evacuee-only native bundle.');

