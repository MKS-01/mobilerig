import { resolve } from "node:path";
import { readRecipe, sourceFiles, syncSource } from "@mml/builds";
import { type Build, BuildList, BuildLog, BuildReply } from "@mml/protocol";
import { runTasks } from "../ui/tasks.tsx";
import { AS_MML, pinnedLink, thisMac } from "./link.ts";

/** Where each project's source lives on the rig, in _mml's home. */
const PROJECTS = "/var/mml/projects";

/** mml build [folder]: copy the source to the rig, build it there, and follow the log. */
export async function buildCommand(rig: string, folder: string): Promise<number> {
  const dir = resolve(folder);
  const { rigUrl, tls } = await pinnedLink(rig);
  const api = async (path: string, body?: unknown): Promise<unknown> => {
    const res = await fetch(`${rigUrl}/v1/${path}`, {
      tls,
      signal: AbortSignal.timeout(10_000),
      headers: { "x-mml-from": thisMac(), "content-type": "application/json" },
      ...(body ? { method: "POST", body: JSON.stringify(body) } : {}),
    });
    if (res.status === 404) throw new Error(`mmld on ${rig} is too old: run mml rig deploy.`);
    return res.json();
  };

  let name = "";
  let id = 0;
  let files: string[] = [];
  const code = await runTasks(
    { command: "build", right: rig },
    [
      {
        title: "Read mml.toml",
        run: async () => {
          name = readRecipe(dir).project.name;
          const source = sourceFiles(dir);
          files = source.files;
          const held = source.held.length ? `, ${source.held.length} kept here` : "";
          const nested = source.nested.length
            ? `, submodules not copied: ${source.nested.join(" ")}`
            : "";
          return `${name}: ${files.length} files${held}${nested}`;
        },
      },
      {
        title: "Copy the source to the rig",
        run: async () => {
          // A copy under a running build would change the files it is reading.
          const busy = BuildList.parse(await api("builds")).builds.find(
            (b) => b.project === name && (b.status === "queued" || b.status === "running"),
          );
          if (busy) {
            throw new Error(
              `Build #${busy.id} of ${name} is ${busy.status}. Wait for it, or cancel it in the Builds tab.`,
            );
          }
          syncSource(dir, name, files, { host: rig, root: PROJECTS, as: AS_MML });
          return "changed files only";
        },
      },
      {
        title: "Start the build",
        run: async () => {
          const r = BuildReply.parse(await api("builds", { project: name }));
          if (!r.ok || !r.id) throw new Error(r.text);
          id = r.id;
          return `#${id}`;
        },
      },
    ],
    async () => ({
      tone: "success",
      title: `Build #${id} of ${name}`,
      lines: ["Its log follows. Ctrl+C stops following; the build carries on on the rig."],
    }),
  );
  if (code !== 0) return code;

  let from = 0;
  let build: Build;
  let misses = 0;
  for (;;) {
    try {
      const log = BuildLog.parse(await api(`builds/${id}/log?from=${from}`));
      misses = 0;
      for (const line of log.lines) console.log(line);
      from = log.next;
      build = log.build;
      const done = build.status !== "queued" && build.status !== "running";
      if (done && log.lines.length === 0) break;
      if (log.lines.length === 0) await Bun.sleep(700);
    } catch (e) {
      // A dropped poll is not a failed build.
      if (++misses > 10) throw e;
      await Bun.sleep(1000);
    }
  }
  const took = Math.round(((build.finishedAt ?? 0) - (build.startedAt ?? 0)) / 1000);
  if (build.status !== "passed") {
    console.log(`\n✕ Build #${id} ${build.status}: ${build.error ?? ""}`);
    return 1;
  }
  console.log(`\n✓ Build #${id} passed in ${took} s: ${build.artifact?.name ?? ""}`);
  console.log("Install it from the Builds tab (mml open).");
  return 0;
}
