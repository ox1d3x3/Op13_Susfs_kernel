// node --test module/tests/stamp.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { seal, split, sha256 } from "../../scripts/ox-stamp.mjs";
const { open } = globalThis.OxStamp;
const config = "#\n# Linux/arm64 6.6.118 Kernel Configuration\n#\nCONFIG_KSU=y\n".repeat(50);
const text = config + seal(config, { lane: "BakaSU", ver: "v118" });
const check = async t => { const s = split(t); return s ? open(s.blob, sha256(s.config)) : { state: "none" }; };

test("own kernel is recognised and gives its details", async () => { const r = await check(text); assert.equal(r.state, "own"); assert.equal(r.info.ver, "v118"); });
test("nothing readable in the line", () => assert.doesNotMatch(text.trim().split("\n").at(-1), /BakaSU|v118|x1d3/i));
test("no stamp", async () => assert.equal((await check(config)).state, "none"));
test("copied to another kernel", async () => assert.equal((await check("CONFIG_OTHER=y\n" + text)).state, "none"));
test("any edited byte", async () => { const { blob } = split(text), raw = Buffer.from(blob, "base64"); for (const i of [0, 5, 20, 90, raw.length - 1]) { const b = Buffer.from(raw); b[i] ^= 1; assert.equal((await open(b.toString("base64"), sha256(config))).state, "none"); } });
test("junk input", async () => { for (const j of ["", "%%%", "AAAA", null]) assert.equal((await open(j, "x")).state, "none"); });
test("module shell code reads the same stamp", async () => {
  const d = fs.mkdtempSync(path.join(os.tmpdir(), "st")); fs.writeFileSync(d + "/config", text); execFileSync("gzip", [d + "/config"]);
  const run = p => Object.fromEntries(execFileSync("sh", ["-c", `. module/ox/stamp.sh; STAMP_SRC="$1" stamp_read`, "x", p], { cwd: new URL("../..", import.meta.url).pathname }).toString().trim().split("\n").map(l => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1)]));
  const o = run(d + "/config.gz");
  assert.equal(o.read, "1"); assert.equal((await open(o.blob, o.sha)).state, "own");
  assert.equal(run(d + "/missing.gz").read, "0");
  fs.writeFileSync(d + "/plain", config); execFileSync("gzip", [d + "/plain"]);
  const p = run(d + "/plain.gz"); assert.equal(p.read, "1"); assert.equal(p.blob, "");
});
