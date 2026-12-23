/**
 * How many Macs one rig serves: one rig and two Macs, three machines in all. A
 * starting point, not a design limit; `mmld` takes `--max-macs`.
 */
export const DEFAULT_MAX_MACS = 2;

/** SHA-256 fingerprint of a PEM certificate, as colon-separated hex. */
export async function fingerprint(pem: string): Promise<string> {
  const der = Buffer.from(pem.replace(/-----[^-]+-----|\s/g, ""), "base64");
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", der));
  return [...hash].map((b) => b.toString(16).padStart(2, "0").toUpperCase()).join(":");
}
