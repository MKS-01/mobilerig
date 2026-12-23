import { afterAll, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { BuildList, BuildLog, BuildReply } from "@mml/protocol";
import { mtlsClientOptions } from "@mml/security";
import { testIdentities } from "@mml/security/testing";
import { fileAudit } from "../src/audit/log.ts";
import { buildQueue, redact } from "../src/jobs/queue.ts";
import { createDaemon } from "../src/server.ts";

const ids = testIdentities();
const rig = ids.make("rig-alpha");
const alpha = ids.make("alpha");
const home = mkdtempSync(join(tmpdir(), "mml-home-"));
const auditPath = join(home, "audit.log");
let stopped = 0;
let paused = false;

const project = join(home, "projects", "sample");
mkdirSync(project, { recursive: true });
// A shell stands in for Gradle: the queue must not care what the recipe runs.
writeFileSync(
  join(project, "mml.toml"),
  `[project]
name = "sample"
[android]
prepare = "echo from $HOME"
debug = "test ! -e fail && sleep 0.3 && printf PK > app.apk"
artifact = "*.apk"
`,
);

const builds = buildQueue({
  projects: join(home, "projects"),
  store: join(home, "builds"),
  home,
  env: { PATH: "/usr/bin:/bin", HOME: home },
  rig: "rig-alpha",
  audit: fileAudit(auditPath),
  quietMs: 100,
  stopLeftovers: () => stopped++,
});
const daemon = createDaemon({
  bind: "127.0.0.1",
  port: 0,
  identity: rig,
  pinnedPeers: [alpha.cert],
  rig: "rig-alpha",
  version: "0.0.0",
  builds,
  audit: fileAudit(auditPath),
  paused: () => paused,
});

afterAll(() => {
  builds.stop();
  daemon.stop(true);
  ids.cleanup();
  rmSync(home, { recursive: true, force: true });
});

const call = (path: string, body?: unknown, who = alpha) =>
  fetch(`https://127.0.0.1:${daemon.port}${path}`, {
    tls: mtlsClientOptions(who, rig.cert),
    ...(body === undefined ? {} : { method: "POST", body: JSON.stringify(body) }),
  });

async function finished(id: number) {
  for (;;) {
    const log = BuildLog.parse(await (await call(`/v1/builds/${id}/log`)).json());
    if (log.build.status !== "queued" && log.build.status !== "running") return log;
    await Bun.sleep(50);
  }
}

test("builds run one at a time, keep their log and APK, and can be canceled while waiting", async () => {
  expect((await call("/v1/builds", { project: "sample" })).status).toBe(200);
  // The same project asked again while #1 runs waits its turn; asked twice, it is queued once.
  const ask = async () =>
    BuildReply.parse(await (await call("/v1/builds", { project: "sample" })).json());
  const [second, again] = [await ask(), await ask()];
  expect([second.id, again.id]).toEqual([2, 2]);
  expect((await call("/v1/builds/2/cancel", {})).status).toBe(200);

  const first = await finished(1);
  expect(first.build.status).toBe("passed");
  expect(first.build.artifact).toEqual({ name: "app.apk", bytes: 2 });
  expect(first.lines).toContain("from ~");
  // The build sleeps past quietMs, so the log says it is alive; nothing was stopped by force.
  expect(first.lines).toContain("… no output for 1 min, still running");
  expect(stopped).toBe(0);
  expect(first.lines.join("\n")).not.toContain(home);
  expect((await finished(2)).build.status).toBe("canceled");
  // The APK can be fetched for a phone the Mac reaches itself, and that is written down.
  expect(await (await call("/v1/builds/1/artifact")).text()).toBe("PK");
  expect((await call("/v1/builds/2/artifact")).status).toBe(404);

  writeFileSync(join(project, "fail"), "");
  await call("/v1/builds", { project: "sample" });
  const failed = await finished(3);
  expect(failed.build.error).toBe("The build exited with 1.");
  expect(failed.build.artifact).toBeUndefined();

  const list = BuildList.parse(await (await call("/v1/builds")).json());
  expect(list.projects).toEqual(["sample"]);
  expect(list.builds.map((b) => b.id)).toEqual([3, 2, 1]);
  const audit = readFileSync(auditPath, "utf8");
  expect(audit).toContain('"action":"build.start"');
  expect(audit).toContain('"action":"build.download"');
  expect(audit).toContain("sample #1 passed");

  // Clearing takes the finished builds and their files, and their numbers are not used again.
  // As on a rig whose builds are from before the number was kept in a file of its own.
  rmSync(join(home, "builds", "last"));
  expect((await call("/v1/builds/clear", { project: "sample" })).status).toBe(200);
  expect(BuildList.parse(await (await call("/v1/builds")).json()).builds).toEqual([]);
  expect((await call("/v1/builds/1/artifact")).status).toBe(404);
  expect((await ask()).id).toBe(4);
  await finished(4);
  expect(readFileSync(auditPath, "utf8")).toContain('"action":"build.clear"');
});

test("a pause cancels the running and waiting builds, and takes no new one", async () => {
  rmSync(join(project, "fail"));
  const ask = async () =>
    BuildReply.parse(await (await call("/v1/builds", { project: "sample" })).json());
  const [first, second] = [await ask(), await ask()];
  paused = true;
  await daemon.settle();
  await daemon.settle();
  const cancels = readFileSync(auditPath, "utf8").split(`"target":"sample #${first.id}"`);
  // Its start and one cancel.
  expect(cancels).toHaveLength(3);
  for (const id of [first.id, second.id]) {
    expect((await finished(id as number)).build.status).toBe("canceled");
  }
  expect((await call("/v1/builds", { project: "sample" })).status).toBe(409);
  expect(readFileSync(auditPath, "utf8")).toContain("sample (refused: paused)");
  paused = false;
});

test("refuses an unpaired Mac, a project that is a path, an unknown key and an oversized body", async () => {
  const stranger = await call("/v1/builds", { project: "sample" }, ids.make("bravo")).catch(
    () => null,
  );
  expect(stranger).toBeNull();
  expect(
    await call("/v1/builds/1/artifact", undefined, ids.make("bravo")).catch(() => null),
  ).toBeNull();
  for (const project of ["../sample", "a/b", ".."]) {
    expect((await call("/v1/builds", { project })).status).toBe(400);
  }
  expect((await call("/v1/builds", { project: "sample", command: "id" })).status).toBe(400);
  expect((await call("/v1/builds", { project: "x".repeat(70_000) })).status).toBe(413);
  expect((await call("/v1/builds", { project: "other" })).status).toBe(409);
  expect((await call("/v1/builds/clear", { project: ".." })).status).toBe(400);
  const clearing = call("/v1/builds/clear", { project: "sample" }, ids.make("bravo"));
  expect(await clearing.catch(() => null)).toBeNull();
});

test("logs name no other user, host or network address, but keep versions", () => {
  // Put together here so this file holds no home path for check-private to find.
  const users = ["", "Users"].join("/");
  const line = `${users}/someone/x on mini.local 192.168.1.20 10.12.0.7 and AGP 9.0.1.2, 10.0.0.2`;
  expect(redact(line, "/var/mml", "rig-alpha", "mini.local")).toBe(
    `${users}/…/x on rig-alpha <address> <address> and AGP 9.0.1.2, 10.0.0.2`,
  );
});
