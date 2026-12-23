import {
  appendFileSync,
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  realpathSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { hostname } from "node:os";
import { basename, join, sep } from "node:path";
import {
  parseRecipe,
  RECIPE_FILE,
  RecipeError,
  type RunStep,
  runStep,
  SHUTDOWN,
} from "@mml/builds";
import {
  type ActionReply,
  Build,
  type BuildList,
  type BuildLog,
  type BuildReply,
  ProjectName,
} from "@mml/protocol";
import type { Audit } from "../audit/log.ts";

export interface BuildOptions {
  /** Where the app puts each project's source. */
  projects: string;
  /** Where build records, logs and APKs are kept (0700). */
  store: string;
  /** The build user's home; it is cut from logs. */
  home: string;
  /** What a recipe's commands see. mmld's own environment is never passed on. */
  env: Record<string, string>;
  /** The rig's callsign, written over its hostname in logs. */
  rig: string;
  audit?: Audit | undefined;
  run?: RunStep;
  /** Reads an APK's application id, so an install can open the app. */
  appId?: (apk: string) => Promise<string | undefined>;
  /** Ends what a stopped build left outside its process group, such as Gradle's daemon. */
  stopLeftovers?: () => void;
  /** How long a build may print nothing before the log says it is still running. */
  quietMs?: number;
  timeoutMs?: number;
}

export interface BuildQueue {
  list(): BuildList;
  start(project: string, by?: string): BuildReply;
  cancel(id: number, by?: string): BuildReply;
  /** Deletes a project's finished builds, with their output and APKs. */
  clear(project: string, by?: string): ActionReply;
  log(id: number, from: number): BuildLog | null;
  /** The APK of a passed build. */
  artifact(id: number): { path: string; build: Build } | null;
  /** Stops the running build, for when mmld exits. */
  stop(): void;
  /** Ends what builds leave behind in memory, when none is running. */
  rest(): void;
}

/** Finished builds kept, and builds that may wait. Together they fit BuildList. */
const KEEP = 20;
const MAX_WAITING = 10;
const MAX_LINES = 50_000;
const PAGE = 500;
const TIMEOUT_MS = 60 * 60_000;
const QUIET_MS = 60_000;

const PRIVATE_IP =
  /\b(?:(?:192\.168|169\.254|172\.(?:1[6-9]|2\d|3[01]))(?:\.\d{1,3}){2}|10(?!\.0\.0\.)(?:\.\d{1,3}){3})\b/g;

/** Logs name no user, host, home folder or network address. */
export function redact(line: string, home: string, rig: string, host = hostname()): string {
  let out = line
    // biome-ignore lint/suspicious/noControlCharactersInRegex: terminal colour codes
    .replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "")
    .replaceAll(`/private${home}`, "~")
    .replaceAll(home, "~")
    .replace(/\/Users\/(?!Shared\b)[^/\s:'"]+/g, "/Users/…")
    // Private ranges only, so version numbers survive; the bridge's own 10.0.0.x may stay.
    .replace(PRIVATE_IP, "<address>");
  const short = host.split(".")[0] ?? "";
  for (const name of [host, short]) if (name.length > 3) out = out.replaceAll(name, rig);
  return out.slice(0, 1000);
}

export function buildQueue(o: BuildOptions): BuildQueue {
  const run = o.run ?? runStep;
  const builds = new Map<number, Build>();
  const logs = new Map<number, string[]>();
  let running: { id: number; stop: AbortController } | null = null;
  let closed = false;

  const dir = (id: number) => join(o.store, String(id));
  // A full disk must not leave the queue stuck: the build still ends in memory.
  const save = (b: Build) => {
    try {
      writeFileSync(join(dir(b.id), "build.json"), JSON.stringify(b));
    } catch (e) {
      console.error(`mmld: could not save build #${b.id}: ${(e as NodeJS.ErrnoException).code}`);
    }
  };

  mkdirSync(o.store, { recursive: true, mode: 0o700 });
  for (const name of readdirSync(o.store)) {
    try {
      const b = Build.parse(JSON.parse(readFileSync(join(o.store, name, "build.json"), "utf8")));
      // Whatever was under way died with the last mmld.
      if (b.status === "queued" || b.status === "running") {
        Object.assign(b, {
          status: "failed",
          finishedAt: Date.now(),
          error: "mmld restarted before it finished.",
        });
        save(b);
        o.audit?.({
          action: "build.end",
          target: `${b.project} #${b.id} failed`,
          ok: false,
          ...(b.by ? { by: b.by } : {}),
        });
      }
      builds.set(b.id, b);
    } catch {} // a half-written record is not a build
  }

  // A cleared build's number is not given out again: the audit log still names it.
  const lastFile = join(o.store, "last");
  let last = existsSync(lastFile) ? Number(readFileSync(lastFile, "utf8")) || 0 : 0;

  const newest = () => [...builds.values()].sort((a, b) => b.id - a.id);
  const isDone = (b: Build) => b.status !== "queued" && b.status !== "running";

  function prune() {
    for (const b of newest().filter(isDone).slice(KEEP)) {
      builds.delete(b.id);
      logs.delete(b.id);
      rmSync(dir(b.id), { recursive: true, force: true });
    }
  }

  function linesOf(id: number): string[] {
    let lines = logs.get(id);
    if (!lines) {
      const file = join(dir(id), "log.txt");
      lines = existsSync(file) ? readFileSync(file, "utf8").split("\n").slice(0, -1) : [];
      // Only the running build and the one being read stay in memory.
      for (const other of logs.keys()) if (other !== running?.id) logs.delete(other);
      logs.set(id, lines);
    }
    return lines;
  }

  function write(id: number, line: string) {
    const lines = linesOf(id);
    if (lines.length > MAX_LINES) return;
    const text =
      lines.length === MAX_LINES
        ? "… log cut: too long to keep"
        : redact(line, o.home, o.rig).replace(/\n/g, " ");
    lines.push(text);
    try {
      appendFileSync(join(dir(id), "log.txt"), `${text}\n`);
    } catch {} // kept in memory while it is read
  }

  /** Runs one queued build to its end; returns the error, or null when it passed. */
  async function build(b: Build, signal: AbortSignal): Promise<string | null> {
    const root = join(o.projects, b.project);
    const recipe = parseRecipe(readFileSync(join(root, RECIPE_FILE), "utf8"));
    const cwd = join(root, recipe.android.dir);
    const step = async (command: string, at: string) => {
      write(b.id, `$ ${command}`);
      // A big download prints nothing for minutes: say so, or it looks stuck.
      const every = o.quietMs ?? QUIET_MS;
      let heard = Date.now();
      const quiet = setInterval(() => {
        const silent = Date.now() - heard;
        if (silent < every) return;
        write(
          b.id,
          `… no output for ${Math.max(1, Math.round(silent / 60_000))} min, still running`,
        );
      }, every);
      try {
        return await run({
          command,
          cwd: at,
          env: o.env,
          signal,
          onLine: (l) => {
            heard = Date.now();
            write(b.id, l);
          },
        });
      } finally {
        clearInterval(quiet);
      }
    };
    if (recipe.android.prepare) {
      const code = await step(recipe.android.prepare, root);
      if (code !== 0) return `prepare exited with ${code}.`;
    }
    const code = await step(recipe.android.debug, cwd);
    if (code !== 0) return `The build exited with ${code}.`;

    const found = [...new Bun.Glob(recipe.android.artifact).scanSync({ cwd, onlyFiles: true })]
      .map((f) => ({ path: join(cwd, f), at: statSync(join(cwd, f)).mtimeMs }))
      .sort((x, y) => y.at - x.at)[0];
    if (!found) return `No file matches artifact "${recipe.android.artifact}".`;
    // A link in the project must not hand out a file from elsewhere on the rig.
    if (!realpathSync(found.path).startsWith(realpathSync(root) + sep)) {
      return "The artifact is outside the project.";
    }
    const name = basename(found.path);
    if (!name.endsWith(".apk")) return `The artifact is not an .apk: ${name}`;
    const kept = join(dir(b.id), name);
    copyFileSync(found.path, kept);
    const appId = await o.appId?.(kept).catch(() => undefined);
    b.artifact = {
      name: name.slice(0, 128),
      bytes: statSync(kept).size,
      ...(appId ? { appId } : {}),
    };
    write(b.id, `Built ${name}`);
    return null;
  }

  /** One at a time: a Gradle build takes several GB. */
  function next() {
    if (running || closed) return;
    const b = newest()
      .filter((x) => x.status === "queued")
      .pop();
    if (!b) return;
    const stop = new AbortController();
    running = { id: b.id, stop };
    Object.assign(b, { status: "running", startedAt: Date.now() });
    save(b);
    const limit = AbortSignal.timeout(o.timeoutMs ?? TIMEOUT_MS);
    void build(b, AbortSignal.any([stop.signal, limit]))
      .catch((e) =>
        e instanceof RecipeError ? e.message : redact((e as Error).message, o.home, o.rig),
      )
      .then((error) => {
        if (closed) return;
        const why = stop.signal.aborted
          ? "Canceled."
          : limit.aborted
            ? "Stopped: it ran for too long."
            : error;
        b.status = stop.signal.aborted ? "canceled" : why ? "failed" : "passed";
        b.finishedAt = Date.now();
        if (why) {
          b.error = why.slice(0, 200);
          delete b.artifact;
          write(b.id, why);
        }
        save(b);
        // Before the next build: a daemon stuck in a download would hold it up too.
        if (stop.signal.aborted || limit.aborted) o.stopLeftovers?.();
        o.audit?.({
          action: "build.end",
          target: `${b.project} #${b.id} ${b.status}`,
          ok: b.status === "passed",
          ...(b.by ? { by: b.by } : {}),
        });
      })
      .catch((e) => console.error(`mmld: build #${b.id}: ${(e as Error).name}`))
      .finally(() => {
        if (closed) return;
        running = null;
        prune();
        next();
      });
  }

  const allProjects = () =>
    existsSync(o.projects)
      ? readdirSync(o.projects)
          .filter((n) => ProjectName.safeParse(n).success)
          .filter((n) => existsSync(join(o.projects, n, RECIPE_FILE)))
          .sort()
      : [];

  return {
    list() {
      // What is waiting or running is always listed: the app checks it before copying.
      const all = newest();
      const active = all.filter((b) => !isDone(b));
      const done = all.filter(isDone).slice(0, KEEP + MAX_WAITING - active.length);
      return {
        projects: allProjects().slice(0, 32),
        builds: [...active, ...done].sort((a, b) => b.id - a.id),
      };
    },

    start(project, by) {
      if (!allProjects().includes(project)) {
        return {
          ok: false,
          text: `No project ${project} on this rig: add its folder in the app, then build again.`,
        };
      }
      const waiting = newest().filter((b) => b.status === "queued");
      const same = waiting.find((b) => b.project === project);
      if (same) return { ok: true, text: `Already queued as #${same.id}.`, id: same.id };
      if (waiting.length >= MAX_WAITING) return { ok: false, text: "The build queue is full." };
      const id = Math.max(last, ...builds.keys()) + 1;
      last = id;
      writeFileSync(lastFile, String(id));
      const b: Build = { id, project, status: "queued", queuedAt: Date.now() };
      if (by) b.by = by;
      rmSync(dir(id), { recursive: true, force: true });
      mkdirSync(dir(id), { recursive: true, mode: 0o700 });
      builds.set(id, b);
      save(b);
      o.audit?.({
        action: "build.start",
        target: `${project} #${id}`,
        ok: true,
        ...(by ? { by } : {}),
      });
      next();
      return { ok: true, text: `Build #${id} of ${project}.`, id };
    },

    cancel(id, by) {
      const b = builds.get(id);
      if (!b || isDone(b))
        return { ok: false, text: `Build #${id} is not waiting or running.`, id };
      // A stopped build takes a moment to end: asking again is not a second cancel.
      if (running?.id === id && running.stop.signal.aborted)
        return { ok: true, text: `Canceling #${id}.`, id };
      o.audit?.({
        action: "build.cancel",
        target: `${b.project} #${id}`,
        ok: true,
        ...(by ? { by } : {}),
      });
      if (running?.id === id) running.stop.abort();
      else {
        Object.assign(b, { status: "canceled", finishedAt: Date.now(), error: "Canceled." });
        save(b);
        prune();
      }
      return { ok: true, text: `Canceling #${id}.`, id };
    },

    clear(project, by) {
      const done = [...builds.values()].filter((b) => b.project === project && isDone(b));
      if (done.length === 0) return { ok: false, text: `No finished builds of ${project}.` };
      // A store from before this file has no number yet: keep it before the builds go.
      last = Math.max(last, ...builds.keys());
      writeFileSync(lastFile, String(last));
      for (const b of done) {
        builds.delete(b.id);
        logs.delete(b.id);
        rmSync(dir(b.id), { recursive: true, force: true });
      }
      const count = `${done.length} build${done.length === 1 ? "" : "s"}`;
      o.audit?.({
        action: "build.clear",
        target: `${project} (${count})`,
        ok: true,
        ...(by ? { by } : {}),
      });
      return { ok: true, text: `Cleared ${count} of ${project}.` };
    },

    log(id, from) {
      const b = builds.get(id);
      if (!b) return null;
      const all = linesOf(id);
      const start = Math.min(Math.max(0, from), all.length);
      const lines = all.slice(start, start + PAGE);
      return { build: b, from: start, next: start + lines.length, lines };
    },

    artifact(id) {
      const b = builds.get(id);
      if (b?.status !== "passed" || !b.artifact) return null;
      const path = join(dir(id), b.artifact.name);
      return existsSync(path) ? { path, build: b } : null;
    },

    stop() {
      closed = true;
      if (!running) return;
      running.stop.abort(SHUTDOWN);
      o.stopLeftovers?.();
    },

    rest() {
      if (!running) o.stopLeftovers?.();
    },
  };
}

/** aapt2 ships in every build-tools version, so a rig that has built an APK can read it. */
export function aapt2AppId(sdk: string): (apk: string) => Promise<string | undefined> {
  return async (apk) => {
    const root = join(sdk, "build-tools");
    if (!existsSync(root)) return undefined;
    const version = readdirSync(root)
      .sort((a, b) => a.localeCompare(b, undefined, { numeric: true }))
      .pop();
    if (!version) return undefined;
    const proc = Bun.spawn([join(root, version, "aapt2"), "dump", "packagename", apk], {
      stdout: "pipe",
      stderr: "ignore",
      // A hung tool must not hold the queue.
      timeout: 30_000,
    });
    const id = (await new Response(proc.stdout).text()).trim();
    return /^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$/.test(id) && id.length <= 128 ? id : undefined;
  };
}
