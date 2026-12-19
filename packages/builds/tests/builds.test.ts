import { afterAll, expect, test } from "bun:test";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseRecipe } from "../src/recipe.ts";
import { runStep } from "../src/run.ts";
import { mayLeaveThisMac, PRUNE, sourceFiles } from "../src/sync.ts";

const dir = mkdtempSync(join(tmpdir(), "mml-src-"));
afterAll(() => rmSync(dir, { recursive: true, force: true }));

const recipe = (name: string, extra = "") =>
  `[project]\nname = "${name}"\n[android]\ndebug = "make"\nartifact = "a/*.apk"\n${extra}`;

test("a recipe is refused when its name is a path, it climbs out, or it has an unknown key", () => {
  expect(parseRecipe(recipe("sample")).android.dir).toBe(".");
  expect(() => parseRecipe(recipe("../sample"))).toThrow(/project\.name/);
  expect(() => parseRecipe(recipe("sample", 'dir = "a/../.."'))).toThrow(/android\.dir/);
  expect(() => parseRecipe(recipe("sample", 'release = "x"'))).toThrow(/release/);
});

test("source follows .gitignore and keeps signing keys and local settings on this Mac", () => {
  Bun.spawnSync(["git", "init", "-q"], { cwd: dir });
  mkdirSync(join(dir, "node_modules/dep"), { recursive: true });
  for (const f of [
    ".gitignore",
    "main.kt",
    "debug.keystore",
    "upload.jks",
    ".env",
    "local.properties",
    "node_modules/dep/debug.keystore",
  ]) {
    writeFileSync(join(dir, f), f === ".gitignore" ? "node_modules/\n*.keystore\n" : "x");
  }
  for (const key of ["release.pfx", "upload.pk8", "release.bks", "key.properties"]) {
    expect(mayLeaveThisMac(key)).toBe(false);
  }
  const { files, held } = sourceFiles(dir);
  expect(files.sort()).toEqual([".gitignore", "debug.keystore", "main.kt"]);
  expect(held.sort()).toEqual([".env", "local.properties", "upload.jks"]);
});

test("a command's output is read line by line, and canceling stops its whole group", async () => {
  const lines: string[] = [];
  const stop = new AbortController();
  const started = performance.now();
  const code = await runStep({
    // The background child would hold the pipe open if only the shell were killed.
    command: "echo one; echo two >&2; sleep 30 & wait",
    cwd: dir,
    env: { PATH: "/usr/bin:/bin" },
    signal: stop.signal,
    onLine: (l) => {
      lines.push(l);
      if (l === "two") stop.abort();
    },
  });
  expect(lines).toEqual(["one", "two"]);
  expect(code).not.toBe(0);
  expect(performance.now() - started).toBeLessThan(4000);
});

test("output that never pauses can be stopped, and nothing a command started survives it", async () => {
  const stop = new AbortController();
  setTimeout(() => stop.abort(), 500);
  let lines = 0;
  const env = { PATH: "/usr/bin:/bin" };
  await runStep({ command: "yes", cwd: dir, env, signal: stop.signal, onLine: () => lines++ });
  expect(lines).toBeGreaterThan(0);

  // It exits at once, leaving a child that ignores SIGTERM.
  let pid = 0;
  await runStep({
    command: "(trap '' TERM; exec sleep 30) >/dev/null 2>&1 & echo $!",
    cwd: dir,
    env,
    signal: new AbortController().signal,
    onLine: (l) => (pid = Number(l)),
  });
  await Bun.sleep(100);
  expect(() => process.kill(pid, 0)).toThrow();
}, 15_000);

test("a sync removes only what it sent, through changes of kind and never through a link", () => {
  const root = mkdtempSync(join(tmpdir(), "mml-rig-"));
  const project = join(root, "p");
  const outside = join(root, "outside");
  mkdirSync(join(project, "was-folder"), { recursive: true });
  mkdirSync(outside);
  writeFileSync(join(outside, "keep"), "x");
  symlinkSync(outside, join(project, "link"));
  for (const f of ["was-file", "was-folder/a", "Main.kt", "built.o"]) {
    writeFileSync(join(project, f), "x");
  }
  writeFileSync(`${project}.files`, "Main.kt\nlink/keep\nwas-file\nwas-folder/a\n");
  const next = ["main.kt", "was-file/b", "was-folder"].map((f) => `${f}\0`).join("");
  const r = Bun.spawnSync(["sh", "-c", PRUNE, "sh", project, `${project}.files`], {
    stdin: new TextEncoder().encode(next),
  });
  expect(r.exitCode).toBe(0);
  expect(readdirSync(project).sort()).toEqual(["built.o", "link"]);
  expect(existsSync(join(outside, "keep"))).toBe(true);
  rmSync(root, { recursive: true, force: true });
});
