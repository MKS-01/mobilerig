// The TypeScript side of pairing, for PairingTests to pair with: bun peer.ts <rig|liar|mac> <port>
import { openPairing, startPairing } from "../../../../packages/security/src/index.ts";
import { testIdentities } from "../../../../packages/security/src/testing.ts";

const [mode, port] = [process.argv[2], Number(process.argv[3])];
const key = (c: string) => `ssh-ed25519 ${c.repeat(68)}`;
const ids = testIdentities();
process.on("exit", () => ids.cleanup());
const say = (line: string) => console.log(line);

if (mode === "rig") {
  const lines = console[Symbol.asyncIterator]();
  const pairing = openPairing({
    binds: ["127.0.0.1"],
    port,
    throwaway: ids.make("rig-alpha"),
    rig: "rig-alpha",
    account: "alpha",
    hostKey: key("B"),
    askCode: async () => (await lines.next()).value ?? "",
    refused: () => say("wrong"),
    accept: async (mac) => say(`accepted ${mac.name} ${mac.sshKey}`),
  });
  say("open");
  const end = await pairing.done;
  say(end.ok ? "paired" : end.why);
  process.exit(0);
} else if (mode === "liar") {
  // Reveals a nonce it did not commit to.
  const offer = { type: "pair.offer", v: 1, rig: "rig-alpha", account: "alpha", hostKey: key("B") };
  Bun.serve({
    hostname: "127.0.0.1",
    port,
    tls: ids.make("rig-bravo"),
    fetch: (req, s) => (s.upgrade(req) ? undefined : new Response()),
    websocket: {
      message(ws, m) {
        const isHello = JSON.parse(String(m)).type === "pair.hello";
        ws.send(
          JSON.stringify(
            isHello
              ? { ...offer, commit: "0".repeat(64) }
              : { type: "pair.reveal", nonce: "1".repeat(64) },
          ),
        );
      },
    },
  });
  say("open");
} else {
  const mac = { name: "mac-alpha", sshKey: key("A") };
  const session = await startPairing(`wss://127.0.0.1:${port}/v1/pair`, mac);
  say(session.code);
  say((await session.result).ok ? "paired" : "refused");
  process.exit(0);
}
