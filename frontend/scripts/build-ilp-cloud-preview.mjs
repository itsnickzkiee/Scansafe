import { mkdir, writeFile, readdir } from "node:fs/promises";
import { resolve } from "node:path";
if (process.env.VERCEL && process.env.VERCEL_ENV !== "preview") {
  throw new Error("ILP smoke-only branch cannot build for production");
}
const dir = resolve("dist");
await mkdir(dir, { recursive: true });
const prior = await readdir(dir);
if (prior.some(name => name !== "index.html")) {
  throw new Error("Refusing to publish a pre-existing frontend build");
}
await writeFile(resolve(dir, "index.html"), '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow"><title>ScanSafe ILP Preview</title><body><h1>ScanSafe ILP runtime preview</h1><p>Synthetic test only. No resident data or database access.</p><p><a href="/api/ilp-health">Run fixed solver health check</a></p></body></html>');