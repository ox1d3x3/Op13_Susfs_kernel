#!/usr/bin/env node
// Kernel Engine stamp for the X1 Kernel Manager module.
//   seal  <config file> <out file> key=value...   write the stamp line
//   check <config text from the finished kernel>  exit 1 unless the stamp opens
import fs from "node:fs";
import crypto from "node:crypto";
import "../module/webroot/stamp.js";
const { open, LABEL } = globalThis.OxStamp;

export const sha256 = d => crypto.createHash("sha256").update(d).digest("hex");

export function seal(config, fields) {
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv("aes-256-gcm", crypto.createHash("sha256").update(LABEL).digest(), iv);
  const data = Buffer.concat([c.update(JSON.stringify({ ...fields, cfg: sha256(config) })), c.final(), c.getAuthTag()]);
  return "# " + Buffer.concat([Buffer.from([1]), iv, data]).toString("base64") + "\n";
}

// Same split as the module's shell code: last line = stamp, everything before it = config.
export function split(text) {
  const m = text.match(/^([\s\S]*\n)# ([A-Za-z0-9+/=]{120,})\n?$/);
  return m ? { config: m[1], blob: m[2] } : null;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(new URL(import.meta.url).pathname)) {
  const [cmd, file, out, ...kv] = process.argv.slice(2);
  if (cmd === "seal") {
    fs.writeFileSync(out, seal(fs.readFileSync(file), Object.fromEntries(kv.map(s => [s.slice(0, s.indexOf("=")), s.slice(s.indexOf("=") + 1)]))));
    console.log("Kernel Engine stamp written");
  } else if (cmd === "check") {
    const s = split(fs.readFileSync(file, "utf8"));
    const r = s ? await open(s.blob, sha256(s.config)) : { state: "none" };
    console.log(`Kernel Engine: ${r.state}${r.info ? " " + JSON.stringify(r.info) : ""}`);
    process.exit(r.state === "own" ? 0 : 1);
  } else { console.error("usage: ox-stamp.mjs seal|check ..."); process.exit(2); }
}
