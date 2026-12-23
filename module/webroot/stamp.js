/* Kernel Engine stamp. Used by the WebUI and by the kernel build's own check.
   Blob: 0x01 | 12-byte nonce | AES-256-GCM(JSON). This keeps the line unreadable to
   anything that does not look for it; it is a badge, not proof of origin, because the
   key is in this file. The JSON carries the hash of the kernel's own config, so a line
   copied to a kernel with a different config is not accepted. */
(function (root) {
  "use strict";
  const LABEL = "ox-kernel-engine-v1";

  // -> {state:"own", info} | {state:"none"} | {state:"unavailable"}
  async function open(blob, sha) {
    const subtle = root.crypto && root.crypto.subtle;
    if (!subtle) return { state: "unavailable" };
    try {
      const raw = Uint8Array.from(atob(blob || ""), c => c.charCodeAt(0));
      if (raw[0] !== 1) return { state: "none" };
      const key = await subtle.importKey("raw", await subtle.digest("SHA-256", new TextEncoder().encode(LABEL)), "AES-GCM", false, ["decrypt"]);
      const info = JSON.parse(new TextDecoder().decode(await subtle.decrypt({ name: "AES-GCM", iv: raw.slice(1, 13) }, key, raw.slice(13))));
      return sha && info.cfg === sha ? { state: "own", info } : { state: "none" };
    } catch (_) { return { state: "none" }; }
  }
  root.OxStamp = { open, LABEL };
})(typeof globalThis !== "undefined" ? globalThis : window);
