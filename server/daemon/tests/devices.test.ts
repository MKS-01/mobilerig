import { afterAll, expect, test } from "bun:test";
import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import tls from "node:tls";
import type { DeviceManager } from "@mml/devices";
import { Activity, type Device, DeviceList, LIMITS, RigStatus } from "@mml/protocol";
import { mtlsClientOptions } from "@mml/security";
import { testIdentities } from "@mml/security/testing";
import { fileAudit, recentAudit } from "../src/audit/log.ts";
import type { BuildQueue } from "../src/jobs/queue.ts";
import { createDaemon } from "../src/server.ts";

const ids = testIdentities();
const rig = ids.make("rig-alpha");
const alpha = ids.make("alpha");
const dir = mkdtempSync(join(tmpdir(), "mml-devices-"));
const auditPath = join(dir, "audit.log");
const uploads = join(dir, "uploads");
const installed: string[] = [];

const state: Record<string, Device["state"]> = { Pixel_8: "off" };
// An install waits on this, so a test can hold one open.
let gate = Promise.resolve();
let installing = () => {};
const manager: DeviceManager = {
  list: async () =>
    Object.entries(state).map(([avd, s]) => ({
      avd,
      name: avd.replace("_", " "),
      platform: "android",
      api: 36,
      abi: "arm64-v8a",
      state: s,
    })),
  boot: async (avd) => {
    state[avd] = "running";
    return { ok: true, text: `Booting ${avd}.` };
  },
  stop: async (avd) => {
    state[avd] = "off";
    return { ok: true, text: `Stopping ${avd}.` };
  },
  open: async (avd) =>
    state[avd] === "running"
      ? {
          pictures: (async function* () {})(),
          logs: (async function* () {})(),
          input: { touch() {}, key() {} },
          actions: {
            rotate: async () => ({ ok: true, text: "" }),
            openUrl: async () => ({ ok: true, text: "" }),
            app: async () => ({ ok: true, text: "" }),
          },
          close() {},
        }
      : null,
  install: async (avd, path) => {
    installed.push(readFileSync(path, "latin1").slice(0, 2));
    installing();
    await gate;
    return { ok: true, text: `Installed on ${avd}.` };
  },
};

let clock = 0;
let idle = 30;
let paused = false;
const stateFile = join(dir, "state.json");
const daemon = createDaemon({
  computer: "Spare mini",
  idle: { minutes: () => idle, now: () => clock },
  paused: () => paused,
  stateFile,
  // Just enough of a queue to have one passed build to install.
  builds: {
    list: () => ({ projects: [], builds: [] }),
    rest() {},
    artifact: () => ({
      path: "",
      build: { id: 1, project: "sample", status: "passed", queuedAt: 0 },
    }),
  } as unknown as BuildQueue,
  bind: "127.0.0.1",
  port: 0,
  identity: rig,
  pinnedPeers: [alpha.cert],
  peerNames: ["primary"],
  rig: "rig-alpha",
  version: "0.0.0",
  source: "emulator",
  devices: { manager, encode: async function* () {}, uploads },
  audit: fileAudit(auditPath),
  recentAudit: (n) => recentAudit(auditPath, n),
});
const base = `https://127.0.0.1:${daemon.port}/v1`;
const tlsRaw = { key: alpha.key, cert: alpha.cert, ca: rig.cert, minVersion: "TLSv1.3" as const };
const tlsOpts = mtlsClientOptions(alpha, rig.cert);
const post = (path: string, body?: Uint8Array) =>
  fetch(`${base}/devices/${path}`, { method: "POST", tls: tlsOpts, ...(body ? { body } : {}) });

afterAll(() => {
  daemon.stop(true);
  ids.cleanup();
  rmSync(dir, { recursive: true, force: true });
});

test("nothing runs until booted; open shows it on the stream; stop takes it away", async () => {
  const list = async () =>
    DeviceList.parse(await (await fetch(`${base}/devices`, { tls: tlsOpts })).json());
  expect(await list()).toEqual({
    devices: [expect.objectContaining({ state: "off" })],
    active: null,
  });
  expect((await post("Pixel_8/select")).status).toBe(409); // not running yet

  const ws = new WebSocket(`wss://127.0.0.1:${daemon.port}/v1/stream`, { tls: tlsOpts });
  const shown: (string | null)[] = [];
  ws.onmessage = (e) => {
    const m = JSON.parse(String(e.data));
    if (m.type === "device") shown.push(m.avd);
  };
  await new Promise((r) => (ws.onopen = r));

  expect((await post("Pixel_8/boot")).status).toBe(200);
  expect((await post("Pixel_8/select")).status).toBe(200);
  expect((await list()).active).toBe("Pixel_8");
  expect((await post("Pixel_8/stop")).status).toBe(200);
  expect((await list()).active).toBeNull();
  await Bun.sleep(50);
  expect(shown).toEqual([null, "Pixel_8", null]);
  expect((await post("Nope/boot")).status).toBe(404);
  ws.close();
});

test("install takes an APK only, onto a running device", async () => {
  state.Pixel_8 = "running";
  expect((await post("Pixel_8/install", new TextEncoder().encode("#!/bin/sh\nid"))).status).toBe(
    415,
  );
  const apk = new Uint8Array([0x50, 0x4b, 3, 4, 0, 0]);
  expect((await post("Pixel_8/install", apk)).status).toBe(200);
  expect(installed).toEqual(["PK"]);
  // fetch rewrites Content-Length, so the over-limit claim goes over a raw TLS socket.
  const sock = tls.connect({
    host: "127.0.0.1",
    port: daemon.port,
    ...tlsRaw,
    servername: "rig-alpha",
  });
  const answer = new Promise<string>((r) => {
    let text = "";
    sock.on("data", (d) => {
      text += d;
      r(text);
    });
    sock.on("close", () => r(text));
  });
  sock.write(
    `POST /v1/devices/Pixel_8/install HTTP/1.1\r\nHost: rig\r\nContent-Length: ${LIMITS.installBytes + 1}\r\n\r\nPK`,
  );
  expect(await answer).toMatch(/^HTTP\/1\.1 413/);
  sock.destroy();
  expect(installed).toEqual(["PK"]);
  expect(readdirSync(uploads)).toEqual([]); // the upload never outlives the install
});

test("rig status names machines by callsign, key and their own names, with audited actions", async () => {
  const status = RigStatus.parse(await (await fetch(`${base}/rig`, { tls: tlsOpts })).json());
  expect(status.peers.map((p) => p.name)).toEqual(["primary"]);
  expect(status.computer).toBe("Spare mini");
  // A pinned Mac says its own name; control characters are dropped.
  const headers = { "x-mml-from": "primary", "x-mml-computer": encodeURIComponent("Alpha\nBook") };
  const named = await (await fetch(`${base}/rig`, { tls: tlsOpts, headers })).json();
  expect(RigStatus.parse(named).peers[0]?.computer).toBe("AlphaBook");
  // Cut without leaving half an emoji, and a name nobody is pinned under is ignored.
  const say = async (from: string, name: string) => {
    const said = { "x-mml-from": from, "x-mml-computer": encodeURIComponent(name) };
    return RigStatus.parse(
      await (await fetch(`${base}/rig`, { tls: tlsOpts, headers: said })).json(),
    );
  };
  expect((await say("primary", `${"a".repeat(63)}\u{1F600}`)).peers[0]?.computer).toBe(
    `${"a".repeat(63)}\uFFFD`,
  );
  expect((await say("mac-zulu", "Zulu")).peers.map((p) => p.computer)).not.toContain("Zulu");
  expect(status.activity.map((a) => a.action)).toContain("device.boot");
  expect(status.activity.find((a) => a.action === "install")?.target).toMatch(/^Pixel_8 \(/);
});

test("an idle device is warned about, then shut down and audited, even when the time was just cut", async () => {
  state.Pixel_8 = "running";
  const after = async (minutes: number) => {
    clock += minutes * 60_000;
    await daemon.sweep();
    return state.Pixel_8 as string;
  };
  await after(0);
  // However long it takes, an install holds the timer.
  const reached = new Promise<void>((resolve) => {
    installing = resolve;
  });
  let finish = () => {};
  gate = new Promise<void>((resolve) => {
    finish = resolve;
  });
  const upload = post("Pixel_8/install", new Uint8Array([0x50, 0x4b, 3, 4]));
  await reached;
  expect(await after(60)).toBe("running");
  expect(await after(5)).toBe("running");
  finish();
  await upload;
  expect(await after(29)).toBe("running");
  // Made shorter than it has already been idle: warned first, never stopped on the spot.
  idle = 15;
  expect(await after(0.5)).toBe("running");
  expect(await after(1)).toBe("running");
  expect(await after(1)).toBe("off");
  expect(recentAudit(auditPath, 1)[0]).toMatchObject({
    action: "device.stop",
    target: "Pixel_8 (idle)",
  });
});

test("a paused rig ends what runs, refuses to start more, and says who is connected", async () => {
  state.Pixel_8 = "running";
  paused = true;
  await daemon.settle();
  expect(state.Pixel_8 as string).toBe("off");
  expect(recentAudit(auditPath, 1)[0]).toMatchObject({ target: "Pixel_8 (paused)" });
  const boot = await post("Pixel_8/boot");
  expect(boot.status).toBe(409);
  expect(await boot.json()).toMatchObject({ text: expect.stringContaining("paused") });
  expect((await post("Pixel_8/install", new Uint8Array([0x50, 0x4b, 3, 4]))).status).toBe(409);
  expect((await post("Pixel_8/select")).status).toBe(409);
  const built = await fetch(`${base}/builds/1/install/Pixel_8`, { method: "POST", tls: tlsOpts });
  expect(await built.json()).toMatchObject({ text: expect.stringContaining("paused") });
  expect(state.Pixel_8 as string).toBe("off");
  const activity = async () =>
    Activity.parse(
      await (
        await fetch(`${base}/activity`, { tls: tlsOpts, headers: { "x-mml-from": "primary" } })
      ).json(),
    );
  expect((await activity()).paused).toBe(true);
  await daemon.settle();
  expect(JSON.parse(readFileSync(stateFile, "utf8"))).toEqual({
    linked: ["primary"],
    building: false,
  });
  paused = false;
  expect((await activity()).paused).toBeUndefined();
  expect((await post("Pixel_8/boot")).status).toBe(200);
});
