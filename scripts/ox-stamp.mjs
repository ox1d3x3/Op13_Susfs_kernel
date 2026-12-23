#!/usr/bin/env node
// Kernel Engine stamp for the X1 Kernel Manager module.
//   sign  <config file> <out file> key=value...   private key (PEM) in $OX_STAMP_KEY
//   check <config text from the finished kernel>  exit 1 unless the stamp verifies
import fs from "node:fs";
import crypto from "node:crypto";
import "../module/webroot/stamp.js";
const { verify, KEYS, LABEL } = globalThis.OxStamp;

export const sha256 = d => crypto.createHash("sha256").update(d).digest("hex");
export const publicKeyOf = pem => crypto.createPublicKey(pem).export({ type: "spki", format: "der" });

export function sign(config, fields, pem) {
  const key = crypto.createPrivateKey(pem.replace(/\r/g, "").trim() + "\n");
  if (key.asymmetricKeyDetails?.namedCurve !== "prime256v1") throw new Error("OX_STAMP_KEY must be a P-256 (prime256v1) key");
  const spki = publicKeyOf(key);
  const body = Buffer.from(JSON.stringify({ ...fields, cfg: sha256(config) }));
  const sig = crypto.sign("sha256", Buffer.concat([Buffer.from(LABEL + "\n"), body]), { key, dsaEncoding: "ieee-p1363" });
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv("aes-256-gcm", crypto.createHash("sha256").update(LABEL).update(spki).digest(), iv);
  const data = Buffer.concat([c.update(sig), c.update(body), c.final(), c.getAuthTag()]);
  return "# " + Buffer.concat([Buffer.from([1]), iv, data]).toString("base64") + "\n";
}

// Same split as the module's shell code: last line = stamp, everything before it = config.
export function split(text) {
  const m = text.match(/^([\s\S]*\n)# ([A-Za-z0-9+/=]{200,})\n?$/);
  return m ? { config: m[1], blob: m[2] } : null;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(new URL(import.meta.url).pathname)) {
  const [cmd, file, ...rest] = process.argv.slice(2);
  if (cmd === "sign") {
    const pem = process.env.OX_STAMP_KEY || "";
    const pub = publicKeyOf(pem.replace(/\r/g, "").trim() + "\n").toString("base64");
    if (!KEYS.includes(pub)) {
      console.log(`::error title=Kernel Engine::OX_STAMP_KEY does not match the module. Its public key (safe to share) is ${pub}`);
      process.exit(1);
    }
    const [out, ...kv] = rest;
    const fields = Object.fromEntries(kv.map(s => [s.slice(0, s.indexOf("=")), s.slice(s.indexOf("=") + 1)]));
    fs.writeFileSync(out, sign(fs.readFileSync(file), fields, pem));
    console.log("Kernel Engine stamp written");
  } else if (cmd === "check") {
    const s = split(fs.readFileSync(file, "utf8"));
    const r = s ? await verify(s.blob, sha256(s.config)) : { state: "none" };
    console.log(`Kernel Engine: ${r.state}${r.info ? " " + JSON.stringify(r.info) : ""}`);
    process.exit(r.state === "verified" ? 0 : 1);
  } else { console.error("usage: ox-stamp.mjs sign|check ..."); process.exit(2); }
}
