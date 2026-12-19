/** One shell command of a recipe, in its own process group so it can be stopped whole. */
export interface Step {
  command: string;
  cwd: string;
  env: Record<string, string>;
  onLine(line: string): void;
  signal: AbortSignal;
}

/** Resolves with the exit code. */
export type RunStep = (step: Step) => Promise<number>;

/** How long output may keep coming after the command exits: a daemon it left can hold the pipe. */
const DRAIN_MS = 1000;
/** How long the group gets to end by itself before it is killed. */
const GRACE_MS = 3000;
/** The abort reason when mmld itself is exiting: there is no time for a polite stop. */
export const SHUTDOWN = "shutdown";
/** A line with no newline is cut here rather than grown without limit. */
const MAX_PENDING = 8 * 1024;

export const runStep: RunStep = async ({ command, cwd, env, onLine, signal }) => {
  if (signal.aborted) return 130;
  const proc = Bun.spawn(["/bin/sh", "-c", `exec 2>&1\n${command}`], {
    cwd,
    env,
    stdin: "ignore",
    stdout: "pipe",
    stderr: "ignore",
    detached: true,
  });
  /** Signals the whole group; false once nothing is left in it. */
  const kill = (sig: NodeJS.Signals | 0) => {
    try {
      process.kill(-proc.pid, sig);
      return true;
    } catch {
      return false;
    }
  };
  let force: ReturnType<typeof setTimeout> | undefined;
  const stop = () => {
    if (signal.reason === SHUTDOWN) return void kill("SIGKILL");
    kill("SIGTERM");
    force = setTimeout(() => kill("SIGKILL"), GRACE_MS);
  };
  signal.addEventListener("abort", stop, { once: true });

  const reader = proc.stdout.getReader();
  const decoder = new TextDecoder();
  let pending = "";
  const read = (async () => {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      pending += decoder.decode(value, { stream: true });
      const lines = pending.split(/\r?\n|\r/);
      pending = lines.pop() ?? "";
      for (const l of lines) onLine(l);
      if (pending.length > MAX_PENDING) {
        onLine(pending);
        pending = "";
      }
      // Output that never pauses would otherwise starve timers, requests and the time limit.
      await new Promise((r) => setImmediate(r));
    }
  })().catch(() => {});

  const code = await proc.exited;
  await Promise.race([read, Bun.sleep(DRAIN_MS)]);
  void reader.cancel().catch(() => {});
  if (pending) onLine(pending);
  signal.removeEventListener("abort", stop);
  clearTimeout(force);
  // Whatever the command left running ends with it, also what ignores SIGTERM.
  if (kill("SIGTERM")) {
    for (let waited = 0; waited < GRACE_MS && kill(0); waited += 100) await Bun.sleep(100);
    kill("SIGKILL");
  }
  return code;
};
