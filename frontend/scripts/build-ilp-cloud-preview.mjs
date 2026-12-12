import { mkdir, writeFile, readFile, readdir } from "node:fs/promises";
import { resolve } from "node:path";
if (process.env.VERCEL && (process.env.VERCEL_ENV !== "preview" || process.env.VERCEL_GIT_COMMIT_REF !== "ilp-cloud-preview")) {
  throw new Error("ILP fixture-only branch cannot build outside its protected preview");
}
const key=process.env.SCANSAFE_ILP_STAGING_PUBLISHABLE_KEY;
if (!/^sb_publishable_[A-Za-z0-9_-]+$/.test(key??"")) throw new Error("Staging publishable key required");
const dir=resolve("dist");
await mkdir(dir,{recursive:true});
const prior=await readdir(dir);
if(prior.some(name=>!["index.html","fixture-test.js"].includes(name))) throw new Error("Refusing existing frontend build");
const html=await readFile(resolve("scripts/ilp-fixture-test.html"),"utf8");
const js=await readFile(resolve("scripts/ilp-fixture-test.js"),"utf8");
await writeFile(resolve(dir,"index.html"),html);
await writeFile(resolve(dir,"fixture-test.js"),js.replace("__STAGING_PUBLISHABLE_KEY__",JSON.stringify(key)));