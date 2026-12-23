import { afterAll, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { androidDevices, iosDevices } from "../src/index.ts";

const root = mkdtempSync(join(tmpdir(), "mml-stop-"));
afterAll(() => rmSync(root, { recursive: true, force: true }));

function tool(path: string, script: string) {
  mkdirSync(join(root, path, ".."), { recursive: true });
  writeFileSync(join(root, path), `#!/bin/sh\n${script}\n`);
  chmodSync(join(root, path), 0o755);
}

test("an emulator that ignores its shutdown is killed, so its memory comes back", async () => {
  tool("sdk/platform-tools/adb", "exit 0"); // says yes, and nothing happens
  const hung = Bun.spawn(["sleep", "60"]);
  const dir = join(root, "Library/Caches/TemporaryItems/avd/running");
  mkdirSync(dir, { recursive: true });
  const ini = "avd.name=alpha\ngrpc.port=8554\ngrpc.token=t\nport.serial=5554\n";
  writeFileSync(join(dir, `pid_${hung.pid}.ini`), ini);

  const rig = androidDevices({ home: root, sdk: join(root, "sdk"), box: 100, stopTimeoutMs: 50 });
  expect((await rig.stop("alpha")).ok).toBe(true);
  await hung.exited;
  expect(hung.signalCode).toBe("SIGKILL");
});

test("a simulator can be stopped while it is still booting", async () => {
  const udid = "00000000-AAAA-4BBB-8CCC-000000000001";
  const devices = {
    "com.apple.CoreSimulator.SimRuntime.iOS-27-0": [
      { udid, name: "iPhone 17e", state: "Booting", isAvailable: true },
    ],
  };
  writeFileSync(join(root, "list.json"), JSON.stringify({ devices }));
  tool(
    "xcode/usr/bin/simctl",
    `[ "$1" = list ] && cat "${root}/list.json"\n[ "$1" = shutdown ] && touch "${root}/$2"\nexit 0`,
  );
  const rig = iosDevices({ developerDir: join(root, "xcode"), helper: "/none", box: 100 });
  expect((await rig.stop("ios-iphone-17e-27.0")).ok).toBe(true);
  for (let i = 0; i < 40 && !existsSync(join(root, udid)); i++) await Bun.sleep(25);
  expect(existsSync(join(root, udid))).toBe(true);
});
