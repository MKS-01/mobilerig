// mmld entry point. Runs on the rig as _mml.
//   bun server/daemon/src/index.ts --bind 10.0.0.1 [--port 7412] [--source test-pattern]
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { homedir, userInfo } from "node:os";
import { join } from "node:path";
import { parseArgs } from "node:util";
import {
  androidDevices,
  combineDevices,
  iosDevices,
  macmonSampler,
  type RawFrame,
  usbDevices,
} from "@mml/devices";
import { DEFAULT_MAX_MACS } from "@mml/security";
import {
  encoderArgs,
  ffmpegFrames,
  helperFrames,
  repeatWhenIdle,
  testPatternInput,
} from "@mml/stream";
import { fileAudit, recentAudit } from "./audit/log.ts";
import { aapt2AppId, buildQueue } from "./jobs/queue.ts";
import { createDaemon } from "./server.ts";

// build-app.sh puts the app's version and the server's last commit here.
declare const MML_VERSION: string | undefined;

const { values } = parseArgs({
  options: {
    // May be repeated; only Thunderbolt and loopback addresses are accepted.
    bind: { type: "string", multiple: true },
    // One rig and two Macs by default; raise it to serve more.
    "max-macs": { type: "string", default: String(DEFAULT_MAX_MACS) },
    // The old name for --max-macs, still accepted.
    "max-primaries": { type: "string" },
    port: { type: "string", default: "7412" },
    // A device nothing is done on is shut down after this long; 0 never. The rig's window overrides it.
    "idle-minutes": { type: "string", default: "30" },
    home: { type: "string", default: join(homedir(), ".mml") },
    rig: { type: "string", default: "rig-alpha" },
    source: { type: "string", default: "test-pattern" },
    ffmpeg: { type: "string", default: "/opt/homebrew/bin/ffmpeg" },
    sdk: { type: "string", default: "/opt/homebrew/share/android-commandlinetools" },
    // Builds get their own SDK, which Gradle may write to; --sdk stays read-only to them.
    "build-sdk": { type: "string", default: join(homedir(), "android-sdk") },
    "java-home": {
      type: "string",
      default: "/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home",
    },
    // macmon feeds the Activity page's CPU, GPU and power; absent means those parts stay empty.
    macmon: { type: "string", default: "/opt/homebrew/bin/macmon" },
    // The Swift helper the app puts beside the server encodes emulators, and shows iOS simulators,
    // which also need Xcode: without it the rig lists none.
    "developer-dir": { type: "string", default: "/Applications/Xcode.app/Contents/Developer" },
    helper: {
      type: "string",
      default: join(import.meta.dir, "../../../native/mml-helper/.build/release/mml-helper"),
    },
    // The pinned scrcpy-server that the app's setup installs, for real phones over USB.
    scrcpy: { type: "string", default: "/opt/homebrew/share/mml/scrcpy-server-v5.1.jar" },
  },
});

if (!values.bind?.length) {
  console.error("mmld: --bind <bridge address> is required (never a wildcard)");
  process.exit(2);
}

// "30m" must not quietly mean never.
if (!/^\d{1,4}$/.test(values["idle-minutes"])) {
  console.error("mmld: --idle-minutes takes whole minutes, or 0 for never");
  process.exit(2);
}

const peersDir = join(values.home, "peers");
const peerFiles = readdirSync(peersDir).filter((f) => f.endsWith(".crt"));
const pinnedPeers = peerFiles.map((f) => readFileSync(join(peersDir, f), "utf8"));

// The emulator renders 1080x2400; fitting it in a 1600 box keeps the shape (720x1600, or
// 1600x720 turned) at under half the pixels.
const EMU_BOX = 1600;

/** Raw device pictures to H.264. A still one is repeated at 2 fps, for a Mac that fell behind. */
const encode = (pictures: AsyncIterable<RawFrame>) =>
  helperFrames(values.helper, repeatWhenIdle(pictures, 500), EMU_BOX);

// "emulator" means the rig's devices: AVDs, USB phones and, with Xcode, iOS simulators.
// None runs until a viewer boots one.
const devices =
  values.source === "emulator"
    ? {
        manager: combineDevices(
          androidDevices({ home: homedir(), sdk: values.sdk, box: EMU_BOX }),
          {
            "usb-": usbDevices({ sdk: values.sdk, jar: values.scrcpy, box: EMU_BOX }),
            "ios-": iosDevices({
              developerDir: values["developer-dir"],
              helper: values.helper,
              box: EMU_BOX,
            }),
          },
        ),
        encode,
        uploads: join(values.home, "uploads"),
      }
    : undefined;

const auditPath = join(values.home, "audit.log");
const audit = fileAudit(auditPath);
// The app sends each project here over SSH, as this user.
const builds = buildQueue({
  projects: join(homedir(), "projects"),
  store: join(values.home, "builds"),
  home: homedir(),
  env: {
    HOME: homedir(),
    PATH: "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
    JAVA_HOME: values["java-home"],
    ANDROID_HOME: values["build-sdk"],
    ANDROID_SDK_ROOT: values["build-sdk"],
    LANG: "en_US.UTF-8",
    TERM: "dumb",
  },
  rig: values.rig,
  audit,
  appId: aapt2AppId(values["build-sdk"]),
  // Only as the build user: run by hand as yourself, this would end your own Gradle daemons.
  ...(userInfo().username === "_mml"
    ? {
        stopLeftovers: () => {
          Bun.spawnSync(["pkill", "-9", "-u", "_mml", "-f", "GradleDaemon|KotlinCompileDaemon"]);
        },
      }
    : {}),
});

// Read each time, so a change in the rig's window needs no restart.
function idleMinutes(): number {
  let chosen = "";
  try {
    chosen = readFileSync(join(values.home, "idle-minutes"), "utf8").trim();
  } catch {}
  return Number(/^\d{1,4}$/.test(chosen) ? chosen : values["idle-minutes"]) || 0;
}

const server = createDaemon({
  bind: values.bind,
  port: Number(values.port),
  identity: {
    key: readFileSync(join(values.home, "identity.key"), "utf8"),
    cert: readFileSync(join(values.home, "identity.crt"), "utf8"),
  },
  pinnedPeers,
  maxMacs: Number(values["max-primaries"] ?? values["max-macs"]),
  idle: { minutes: idleMinutes },
  // The rig's window writes it, and Resume removes it.
  paused: () => existsSync(join(values.home, "paused")),
  stateFile: join(values.home, "state.json"),
  peerNames: peerFiles.map((f) => f.slice(0, -".crt".length)),
  rig: values.rig,
  namesFile: join(values.home, "names.json"),
  computer: Bun.spawnSync(["/usr/sbin/scutil", "--get", "ComputerName"]).stdout.toString().trim(),
  version: typeof MML_VERSION === "string" ? MML_VERSION : "0.0.0-dev",
  source: values.source,
  ...(values.source === "test-pattern"
    ? { video: ffmpegFrames(encoderArgs(testPatternInput()), values.ffmpeg) }
    : {}),
  ...(devices ? { devices, sampler: macmonSampler(values.macmon) } : {}),
  audit,
  builds,
  recentAudit: (n) => recentAudit(auditPath, n),
});

// A deploy stops mmld with SIGTERM: take the running build with it.
for (const signal of ["SIGTERM", "SIGINT"] as const) {
  process.on(signal, () => {
    builds.stop();
    process.exit(0);
  });
}

// Callsign and counts only: no usernames, hostnames or paths in logs.
console.log(
  `mmld ${values.rig}: ${server.ports.length} listener(s), port ${server.port}, ${pinnedPeers.length} pinned peer(s), source ${values.source}`,
);
