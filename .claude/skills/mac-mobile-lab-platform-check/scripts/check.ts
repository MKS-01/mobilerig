// What an Xcode or Android update can break, checked on this Mac. Prints no identifiers or home paths.
// Usage: bun check.ts [--online] [--iphone] [--accept] [--json]
// Exit: 0 all as before, 1 something is broken, 3 only versions moved, 2 the check could not run.
import { existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

type Status = "ok" | "moved" | "broken" | "skipped";
type Result = { name: string; status: Status; detail: string };

const flags = new Set(process.argv.slice(2));
const repo = join(import.meta.dir, "../../../..");
const baselineFile = join(import.meta.dir, "baseline.json");
const coreDevice = "/Library/Developer/PrivateFrameworks/CoreDevice.framework/Versions/A";
const coreSimulator = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework";
const devicectl = join(coreDevice, "Resources/bin/devicectl");
const sdks = [join(homedir(), "Library/Android/sdk"), "/opt/homebrew/share/android-commandlinetools"];

const results: Result[] = [];
const report = (name: string, status: Status, detail: string) => results.push({ name, status, detail });
const check = (name: string, missing: string[], fine: string) =>
  report(name, missing.length ? "broken" : "ok", missing.length ? `missing: ${missing.join(", ")}` : fine);

function run(cmd: string[]): { ok: boolean; out: string } {
  try {
    const p = Bun.spawnSync(cmd, { stdin: "ignore", timeout: 60_000 });
    return { ok: p.success, out: p.stdout.toString() + p.stderr.toString() };
  } catch {
    return { ok: false, out: "" };
  }
}
const read = (path: string) => (existsSync(path) ? readFileSync(path, "utf8") : "");
const bundleVersion = (plist: string) => run(["defaults", "read", plist, "CFBundleVersion"]);

function versions() {
  const xcode = run(["xcodebuild", "-version"]).out.match(/Xcode (\S+)\s+Build version (\S+)/);
  const emulator = sdks.map((s) => read(join(s, "emulator/source.properties"))).find(Boolean);
  const device = bundleVersion(join(coreDevice, "Resources/Info.plist"));
  const simulator = bundleVersion(join(coreSimulator, "Versions/A/Resources/Info.plist"));
  const now: Record<string, string | undefined> = {
    macOS: run(["sw_vers", "-productVersion"]).out.trim() || undefined,
    Xcode: xcode ? `${xcode[1]} (${xcode[2]})` : undefined,
    CoreDevice: device.ok ? device.out.trim() : undefined,
    CoreSimulator: simulator.ok ? simulator.out.trim() : undefined,
    adb: run(["adb", "version"]).out.match(/^Version (\S+)/m)?.[1],
    "Android emulator": emulator?.match(/Pkg\.Revision=(\S+)/)?.[1],
  };
  const before: Record<string, string> = JSON.parse(read(baselineFile) || "{}");
  for (const [name, version] of Object.entries(now)) {
    if (!version) report(name, "skipped", "not on this Mac");
    else if (before[name] === version) report(name, "ok", version);
    else report(name, "moved", `${before[name] ?? "not recorded"} -> ${version}`);
  }
  if (flags.has("--accept")) writeFileSync(baselineFile, `${JSON.stringify({ ...before, ...now }, null, 2)}\n`);
}

function simulators() {
  const developer = run(["xcode-select", "-p"]).out.trim();
  const kit = join(developer, "../SharedFrameworks/SimulatorKit.framework/SimulatorKit");
  const core = join(coreSimulator, "CoreSimulator");
  if (!existsSync(kit)) return report("simulator frameworks", "skipped", "no Xcode selected");
  const exported = run(["dyld_info", "-exports", kit]).out + run(["dyld_info", "-exports", core]).out;
  const wanted = [
    "_IndigoHIDMessageForMouseNSEvent",
    "_IndigoHIDMessageForButton",
    "_IndigoHIDMessageForKeyboardArbitrary",
    "SimDeviceLegacyHIDClient",
    "_OBJC_CLASS_$_SimServiceContext",
  ];
  check("simulator frameworks", wanted.filter((s) => !exported.includes(s)), "SimBridge's symbols are there");
}

type Entry = Record<string, Record<string, unknown> | string>;

function devices(): Entry[] {
  const out = run([devicectl, "list", "devices", "--quiet", "--timeout", "20", "--json-output", "-"]).out;
  try {
    return JSON.parse(out.slice(out.indexOf("{"), out.lastIndexOf("}") + 1)).result.devices;
  } catch {
    return [];
  }
}

function apple() {
  if (!existsSync(devicectl)) return report("devicectl", "skipped", "no Xcode");
  const all = devices();
  const has = (list: Entry[], path: string) => {
    const [group, key] = path.split(".");
    return list.some((d) => (key ? (d[group!] as Record<string, unknown>)?.[key] : d[group!]) !== undefined);
  };
  // What IPhone.swift and the helper's Devicectl.swift read; names only, never values.
  const fields = [
    "identifier",
    "connectionProperties.pairingState",
    "connectionProperties.tunnelState",
    "deviceProperties.osVersionNumber",
    "hardwareProperties.reality",
    "hardwareProperties.platform",
    "hardwareProperties.marketingName",
  ];
  const real = all.filter((d) => (d.hardwareProperties as Record<string, unknown>)?.reality === "physical");
  if (real.length) fields.push("deviceProperties.developerModeStatus", "connectionProperties.tunnelIPAddress");
  if (!all.length) report("devicectl list", "skipped", "nothing listed to read the fields from");
  else check("devicectl list", fields.filter((f) => !has(all, f)), real.length ? "fields read" : "fields read (no real iPhone)");

  const commands = [["device", "install", "app"], ["device", "process", "launch"], ["device", "info", "displays"]];
  const gone = commands.filter((c) => !run([devicectl, "help", ...c]).ok).map((c) => c.join(" "));
  check("devicectl commands", gone, "install, launch and displays are there");

  const hub = run(["mdfind", "kMDItemCFBundleIdentifier == 'com.apple.dt.Devices'"]).out.trim();
  report("Device Hub", hub ? "ok" : "broken", hub ? "installed" : "not found by its bundle id");

  const chrome = "/Library/Developer/DeviceKit/Chrome";
  const bodies = existsSync(chrome) && readdirSync(chrome).some((n) => existsSync(join(chrome, n, "Contents/Resources/chrome.json")));
  report("Apple device bodies", bodies ? "ok" : "broken", bodies ? "chrome.json found" : "DeviceArt finds no chrome.json");
}

function android() {
  const sdk = sdks.find((s) => existsSync(join(s, "emulator/lib/emulator_controller.proto")));
  if (!sdk) report("emulator", "skipped", "no SDK with an emulator");
  else {
    const proto = read(join(sdk, "emulator/lib/emulator_controller.proto"));
    const rpcs = ["streamScreenshot", "getStatus", "sendTouch", "sendKey", "setPhysicalModel", "setPosture"];
    check("emulator gRPC", rpcs.filter((r) => !new RegExp(`\\brpc ${r}\\b`).test(proto)), "the calls mmld makes are there");
    const help = run([join(sdk, "emulator/emulator"), "-help"]).out;
    check("emulator flags", ["-grpc-use-token", "-no-window", "-grpc <port>"].filter((f) => !help.includes(f)), "as mmld starts it");
  }

  const adb = run(["adb", "help"]).out;
  if (!adb) report("adb commands", "skipped", "no adb");
  else check("adb commands", ["pair", "mdns"].filter((c) => !new RegExp(`^\\s*${c}\\b`, "m").test(adb)), "pair and mdns are there");

  const swift = read(join(repo, "apps/mac/Sources/LabSetup/RigSetup.swift")).match(/static let scrcpy = "([^"]+)"/)?.[1];
  const server = read(join(repo, "server/packages/stream/src/scrcpy.ts")).match(/SCRCPY_VERSION = "([^"]+)"/)?.[1];
  const same = !!swift && swift === server;
  report("scrcpy pin", same ? "ok" : "broken", same ? swift : `the app has ${swift}, the rig ${server}`);
}

async function online() {
  const get = (url: string, method = "GET") =>
    fetch(url, { method, headers: { "User-Agent": "platform-check" }, signal: AbortSignal.timeout(20_000) }).catch(() => null);
  const pinned = results.find((r) => r.name === "scrcpy pin")?.detail;
  const latest = (await get("https://api.github.com/repos/Genymobile/scrcpy/releases/latest"))?.json();
  const tag = ((await latest?.catch(() => null)) as { tag_name?: string } | null)?.tag_name?.replace(/^v/, "");
  if (!tag) report("scrcpy releases", "skipped", "GitHub did not answer");
  else report("scrcpy releases", tag === pinned ? "ok" : "moved", tag === pinned ? "pinned is the latest" : `pinned ${pinned}, latest ${tag}`);

  const terms = read(join(repo, "apps/mac/Sources/LabSetup/AndroidTerms.swift")).match(/https:[^"]+\.xml/g) ?? [];
  const gone: string[] = [];
  for (const url of terms) if (!(await get(url, "HEAD"))?.ok) gone.push(url.split("/").pop()!);
  check("Android licence files", gone, "Google still serves them");
}

// Asks the paired iPhone for its screen for 15 seconds, counts the pictures and keeps none. No input.
async function iphone() {
  const name = "iPhone screen";
  const helper = [
    "apps/mac/dist/mac-mobile-lab.app/Contents/MacOS/mml-iphone",
    "native/mml-helper/.build/release/mml-iphone",
  ].map((p) => join(repo, p)).find((p) => existsSync(p));
  const phone = devices().find((d) => (d.hardwareProperties as Record<string, unknown>)?.reality === "physical");
  if (!helper) return report(name, "skipped", "no mml-iphone: run make app (needs Xcode 27)");
  if (!phone) return report(name, "skipped", "no iPhone paired");
  if (run(["pgrep", "-x", "mml-iphone"]).ok) return report(name, "skipped", "the app has it open: close its window");

  const process = Bun.spawn([helper, phone.identifier as string], { stdin: "pipe", stdout: "pipe", stderr: "pipe" });
  const stop = setTimeout(() => process.stdin.end(), 15_000);
  const kill = setTimeout(() => process.kill(), 35_000);
  const said = new Response(process.stderr).text();
  const bytes = Buffer.from(await new Response(process.stdout).arrayBuffer());
  clearTimeout(stop);
  clearTimeout(kill);
  // scrcpy framing: a 68-byte start, then 12-byte headers, each with its length unless it is a size.
  let pictures = 0;
  for (let at = 68; at + 12 <= bytes.length; ) {
    const header = bytes.readUInt32BE(at);
    if (header & 0x80000000) at += 12;
    else {
      if (!((header >>> 24) & 0x40)) pictures += 1;
      at += 12 + bytes.readUInt32BE(at + 8);
    }
  }
  const sentences = (await said).split("\n").filter((l) => l.endsWith(".")).map((l) => l.replace("mml-iphone: ", ""));
  report(name, pictures ? "ok" : "broken", pictures ? `${pictures} pictures in 15 s` : sentences.at(-1) ?? "no picture, and it said nothing");
}

try {
  versions();
  simulators();
  apple();
  android();
  if (flags.has("--online")) await online();
  if (flags.has("--iphone")) await iphone();
} catch (error) {
  console.error(`The check could not run: ${(error as Error).name}`);
  process.exit(2);
}

if (flags.has("--json")) console.log(JSON.stringify(results, null, 2));
else for (const r of results) console.log(`${r.status.padEnd(8)}${r.name}: ${r.detail}`);
process.exit(results.some((r) => r.status === "broken") ? 1 : results.some((r) => r.status === "moved") ? 3 : 0);
