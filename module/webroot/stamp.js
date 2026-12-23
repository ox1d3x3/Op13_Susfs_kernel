/* Kernel Engine stamp. Used by the WebUI and by the kernel build's own check.
   Blob: 0x01 | 12-byte nonce | AES-256-GCM(64-byte signature | JSON).
   The encryption only keeps the text from being readable at a glance: its key comes
   from the public key below. The signature (ECDSA P-256) is what proves the origin,
   and the JSON carries the hash of the kernel's own config, so a stamp cannot be
   moved to a kernel with a different config. */
(function (root) {
  "use strict";
  const KEYS = [
    // OX_PUBKEY (SPKI, base64)
  ];
  const LABEL = "ox-stamp-v1";
  const enc = new TextEncoder();
  const b64 = s => Uint8Array.from(atob(s), c => c.charCodeAt(0));
  const join = (a, b) => { const r = new Uint8Array(a.length + b.length); r.set(a); r.set(b, a.length); return r; };

  // -> {state:"verified", info} | {state:"none"} | {state:"unavailable"}
  async function verify(blob, sha, keys) {
    const subtle = root.crypto && root.crypto.subtle;
    if (!subtle) return { state: "unavailable" };
    let raw;
    try { raw = b64(blob || ""); } catch (_) { return { state: "none" }; }
    if (raw.length < 100 || raw[0] !== 1) return { state: "none" };
    for (const k of keys || KEYS) {
      try {
        const spki = b64(k);
        const aes = await subtle.importKey("raw", await subtle.digest("SHA-256", join(enc.encode(LABEL), spki)), "AES-GCM", false, ["decrypt"]);
        const plain = new Uint8Array(await subtle.decrypt({ name: "AES-GCM", iv: raw.slice(1, 13) }, aes, raw.slice(13)));
        const pub = await subtle.importKey("spki", spki, { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
        const body = plain.slice(64);
        if (!await subtle.verify({ name: "ECDSA", hash: "SHA-256" }, pub, plain.slice(0, 64), join(enc.encode(LABEL + "\n"), body))) continue;
        const info = JSON.parse(new TextDecoder().decode(body));
        if (!sha || info.cfg !== sha) continue;
        return { state: "verified", info };
      } catch (_) { /* wrong key or damaged: try the next key */ }
    }
    return { state: "none" };
  }
  root.OxStamp = { verify, KEYS, LABEL };
})(typeof globalThis !== "undefined" ? globalThis : window);
