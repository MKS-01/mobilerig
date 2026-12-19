import type { Build, BuildList, BuildStatus, Device } from "@mml/protocol";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import {
  cancelBuild,
  deviceAction,
  getBuildLog,
  getBuilds,
  installFromBuild,
  startBuild,
  usePoll,
} from "../api.ts";
import { InstallIcon, PlayIcon, RefreshIcon } from "../icons.tsx";
import { useViewer } from "../store.ts";
import { Spinner, StatusIcon } from "./art.tsx";
import b from "./builds.module.css";
import { RigOffline } from "./offline.tsx";
import { openDevice } from "./open.ts";
import s from "./screens.module.css";

/** Lines kept in the page: a long build must not grow it without limit. */
const SHOWN_LINES = 2000;

const isLive = (status: BuildStatus) => status === "queued" || status === "running";

const LOOK = {
  queued: ["off", b.dim],
  running: ["busy", b.running],
  passed: ["ok", b.passed],
  failed: ["bad", b.failed],
  canceled: ["off", b.dim],
} as const;

function Status({ status }: { status: BuildStatus }) {
  const [kind, tone] = LOOK[status];
  return (
    <span className={`${b.status} ${tone}`}>
      <StatusIcon kind={kind} /> {status}
    </span>
  );
}

/** How long it has run, or ran; nothing while it waits. */
function took(build: Build): string {
  if (!build.startedAt) return "";
  const sec = Math.max(0, Math.round(((build.finishedAt ?? Date.now()) - build.startedAt) / 1000));
  return sec < 60 ? `${sec} s` : `${Math.floor(sec / 60)} m ${sec % 60} s`;
}

/** One build's output, fetched in pages and followed while it runs. */
function Log({ id, live, waiting }: { id: number; live: boolean; waiting: string | null }) {
  const [log, setLog] = useState<{ lines: string[]; dropped: number }>({ lines: [], dropped: 0 });
  const [answered, setAnswered] = useState(false);
  const next = useRef(0);
  const box = useRef<HTMLPreElement>(null);
  const atEnd = useRef(true);

  useEffect(() => {
    let stopped = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const more = async () => {
      const page = await getBuildLog(id, next.current).catch(() => null);
      if (stopped) return;
      if (page) setAnswered(true);
      if (page?.lines.length) {
        next.current = page.next;
        setLog((old) => {
          const lines = [...old.lines, ...page.lines];
          const cut = Math.max(0, lines.length - SHOWN_LINES);
          return { lines: lines.slice(cut), dropped: old.dropped + cut };
        });
        timer = setTimeout(more, 100);
      } else if (live || !page) timer = setTimeout(more, 1000);
    };
    void more();
    return () => {
      stopped = true;
      clearTimeout(timer);
    };
  }, [id, live]);

  // Follow the end, unless the reader has scrolled up to look at something.
  // biome-ignore lint/correctness/useExhaustiveDependencies: new lines are the trigger
  useEffect(() => {
    if (atEnd.current && box.current) box.current.scrollTop = box.current.scrollHeight;
  }, [log]);

  return (
    <section aria-label="Build log" className={b.logBox}>
      <pre
        ref={box}
        className={b.log}
        // biome-ignore lint/a11y/noNoninteractiveTabindex: a scroll box must be reachable by keys
        tabIndex={0}
        onScroll={(e) => {
          const el = e.currentTarget;
          atEnd.current = el.scrollHeight - el.scrollTop - el.clientHeight < 24;
        }}
      >
        {log.dropped > 0 && `… ${log.dropped} earlier lines not shown\n`}
        {log.lines.join("\n") ||
          (waiting ?? (!answered ? "Loading log…" : live ? "Waiting for output…" : "No output."))}
      </pre>
    </section>
  );
}

/** How long a boot may take to show up in the device list before it counts as failed. */
const BOOT_SEEN_MS = 20_000;

/** Puts a passed build's APK on an Android device, booting it first when it is stopped. */
function Artifact({ build, devices: all }: { build: Build; devices: Device[] | null }) {
  const setPage = useViewer((st) => st.setPage);
  // A phone can't be booted from here, so only a connected one is offered.
  const usable = (all ?? [])
    .filter((d) => d.platform === "android" && (d.kind !== "usb" || d.state === "running"))
    .sort((x, y) => Number(y.state === "running") - Number(x.state === "running"));
  const [picked, setPicked] = useState("");
  /** What is under way: waiting for a device to boot, or installing on it. */
  const [work, setWork] = useState<{ avd: string; name: string; step: "boot" | "install" } | null>(
    null,
  );
  /** The rig's "boot anyway?" question, waiting for an answer. */
  const [ask, setAsk] = useState<string | null>(null);
  const [done, setDone] = useState<{ ok: boolean; text: string; avd: string } | null>(null);
  const target = usable.find((d) => d.avd === picked) ?? usable[0];
  const state = work ? all?.find((d) => d.avd === work.avd)?.state : undefined;
  const sawBoot = useRef(false);
  const { artifact } = build;

  const install = async (avd: string, name: string) => {
    setWork({ avd, name, step: "install" });
    const r = await installFromBuild(build.id, avd);
    setDone({ ok: r.ok, text: r.text, avd });
    setWork(null);
  };

  const boot = async (d: Device, confirm: boolean) => {
    setAsk(null);
    setDone(null);
    sawBoot.current = false;
    setWork({ avd: d.avd, name: d.name, step: "boot" });
    const r = await deviceAction(d.avd, "boot", confirm);
    if (r.ok) return;
    setWork(null);
    if (r.confirm) setAsk(r.text);
    else setDone({ ok: false, text: r.text, avd: d.avd });
  };

  const go = () => {
    if (!target) return;
    setDone(null);
    if (target.state === "running") void install(target.avd, target.name);
    else if (target.state === "off") void boot(target, false);
    else {
      sawBoot.current = true;
      setWork({ avd: target.avd, name: target.name, step: "boot" });
    }
  };

  // Installs as soon as the device that was asked for is up.
  // biome-ignore lint/correctness/useExhaustiveDependencies: the device's state is the trigger
  useEffect(() => {
    if (work?.step !== "boot") return;
    const failed = () => {
      setWork(null);
      setDone({ ok: false, text: `${work.name} did not finish booting.`, avd: work.avd });
    };
    if (state === "running") void install(work.avd, work.name);
    else if (state === "booting") sawBoot.current = true;
    else if (sawBoot.current) failed();
    else {
      const t = setTimeout(failed, BOOT_SEEN_MS);
      return () => clearTimeout(t);
    }
  }, [state, work]);

  if (!artifact) return null;
  const label =
    work?.step === "boot"
      ? "Booting…"
      : work
        ? "Installing…"
        : target?.state === "off"
          ? "Boot and install"
          : target?.state === "booting"
            ? "Install when ready"
            : "Install";

  return (
    <section aria-label="APK" className={b.artifact}>
      <div className={b.artifactName}>
        <b>{artifact.name}</b>
        <span className={b.dim}>{(artifact.bytes / 1024 / 1024).toFixed(1)} MB</span>
      </div>
      {!target ? (
        <span className={b.dim}>
          {all ? "This rig has no Android device yet." : "Waiting for the device list…"}
        </span>
      ) : (
        <div className={b.row}>
          <label className={b.dim} htmlFor="build-target">
            Install on
          </label>
          <select
            id="build-target"
            className={s.select}
            value={work?.avd ?? target.avd}
            disabled={work !== null}
            onChange={(e) => {
              setPicked(e.target.value);
              setAsk(null);
              setDone(null);
            }}
          >
            {usable.map((d) => (
              <option key={d.avd} value={d.avd}>
                {d.name}
                {d.state === "running" ? "" : ` · ${d.state === "off" ? "stopped" : d.state}`}
              </option>
            ))}
          </select>
          <button
            type="button"
            className={s.primary}
            disabled={work !== null || target.state === "stopping"}
            onClick={go}
          >
            {work ? <Spinner /> : <InstallIcon />} {label}
          </button>
          {done?.ok && (
            <button
              type="button"
              className={s.button}
              onClick={() => {
                setPage("devices");
                void openDevice(done.avd);
              }}
            >
              Open device
            </button>
          )}
        </div>
      )}
      {ask && target && (
        <div className={s.confirm}>
          {ask}
          <div className={b.row}>
            <button type="button" className={s.buttonAccent} onClick={() => boot(target, true)}>
              Boot anyway
            </button>
            <button type="button" className={s.button} onClick={() => setAsk(null)}>
              Cancel
            </button>
          </div>
        </div>
      )}
      {work?.step === "boot" && (
        <span className={s.hint}>Stay on this build: it installs when {work.name} is up.</span>
      )}
      <p role="status" className={done && !done.ok ? b.failed : b.passed}>
        {done && (
          <>
            <StatusIcon kind={done.ok ? "ok" : "bad"} /> {done.text}
          </>
        )}
      </p>
    </section>
  );
}

/** How long Rebuild stays off after a build ends: a second click meant for Cancel is not one. */
const SETTLE_MS = 800;

function Actions(p: { build: Build; off: boolean; cancel: () => void; rebuild: () => void }) {
  const live = isLive(p.build.status);
  const was = useRef(live);
  const [settling, setSettling] = useState(false);
  useLayoutEffect(() => {
    if (!was.current || live) {
      was.current = live;
      return;
    }
    was.current = false;
    setSettling(true);
    const t = setTimeout(() => setSettling(false), SETTLE_MS);
    return () => clearTimeout(t);
  }, [live]);

  return live ? (
    <button key="cancel" type="button" className={s.button} disabled={p.off} onClick={p.cancel}>
      Cancel
    </button>
  ) : (
    <button
      key="rebuild"
      type="button"
      className={s.button}
      disabled={p.off || settling}
      onClick={p.rebuild}
    >
      <RefreshIcon /> Rebuild
    </button>
  );
}

const EXAMPLE = `[project]
name = "my-app"

[android]
debug = "./gradlew :app:assembleDebug"
artifact = "app/build/outputs/apk/debug/*.apk"`;

/** Before the rig has any project: what to add, and the command to run. */
function FirstBuild() {
  return (
    <section className={b.first}>
      <h2 className={b.title}>No project on this rig yet</h2>
      <p>
        Add <code>mml.toml</code> to your project's root:
      </p>
      <pre className={b.recipe}>{EXAMPLE}</pre>
      <p>
        Then run <code>mml build</code> in that folder. It copies the source to the rig and builds
        it there; the build shows up here.
      </p>
    </section>
  );
}

export function BuildsScreen() {
  const devices = useViewer((st) => st.devices);
  const rig = useViewer((st) => st.rig) ?? "the rig";
  const [list, setList] = useState<BuildList | null>(null);
  const [error, setError] = useState<string | null>(null);
  /** The build picked by hand; null follows the newest. */
  const [picked, setPicked] = useState<number | null>(null);
  const [notice, setNotice] = useState("");

  const refresh = useCallback(() => {
    return getBuilds()
      .then((l) => {
        setList(l);
        setError(null);
      })
      .catch((e: Error) => setError(e.message));
  }, []);
  usePoll(refresh, 1500);
  // What is on screen may be old: nothing may be started or canceled from it.
  const stale = list !== null && error !== null;

  const build = list?.builds.find((x) => x.id === picked) ?? list?.builds[0];

  const start = async (project: string) => {
    const r = await startBuild(project);
    setNotice(r.ok ? "" : r.text);
    if (r.ok) setPicked(r.id ?? null);
    refresh();
  };
  const cancel = async (id: number) => {
    const r = await cancelBuild(id);
    setNotice(r.ok ? "" : r.text);
    refresh();
  };

  return (
    <main className={s.page}>
      <div className={s.titleRow}>
        <h1 className={s.label}>BUILDS · ANDROID DEBUG</h1>
        <span role="status" className={b.failed}>
          {stale ? `${rig} is not answering (${error}): this may be out of date.` : notice}
        </span>
      </div>

      {!list ? (
        error ? (
          <RigOffline rig={rig} reason={error} retry={refresh} />
        ) : (
          <p className={b.dim} role="status">
            <Spinner /> Loading builds…
          </p>
        )
      ) : list.projects.length === 0 && list.builds.length === 0 ? (
        <FirstBuild />
      ) : (
        <div className={b.columns}>
          <aside aria-label="Projects and builds" className={b.side}>
            <h2 className={s.label}>PROJECTS ON THE RIG</h2>
            <p className={s.hint}>
              Build uses the copy on the rig. Run <code>mml build</code> in your project's folder to
              send changes or add a project.
            </p>
            <ul className={b.list}>
              {list.projects.map((p) => (
                <li key={p} className={b.project}>
                  <span className={b.name}>{p}</span>
                  <button
                    type="button"
                    className={s.button}
                    disabled={stale}
                    aria-label={`Build ${p}`}
                    onClick={() => start(p)}
                  >
                    <PlayIcon /> Build
                  </button>
                </li>
              ))}
            </ul>
            <h2 className={s.label}>BUILDS</h2>
            {list.builds.length === 0 && <p className={b.dim}>None yet.</p>}
            <ul className={`${b.list} ${b.jobs}`}>
              {list.builds.map((x) => (
                <li key={x.id}>
                  <button
                    type="button"
                    className={`${b.job} ${x.id === build?.id ? b.jobOn : ""}`}
                    aria-pressed={x.id === build?.id}
                    onClick={() => setPicked(x.id)}
                  >
                    <span className={b.name}>
                      #{x.id} · {x.project}
                    </span>
                    <Status status={x.status} />
                  </button>
                </li>
              ))}
            </ul>
          </aside>

          {build && (
            <div className={b.detail}>
              <div className={b.head}>
                <h2 className={b.title}>
                  #{build.id} · {build.project}
                </h2>
                <Status status={build.status} />
                <span className={b.dim}>{took(build)}</span>
                <span className={b.spacer} />
                <Actions
                  key={build.id}
                  build={build}
                  off={stale}
                  cancel={() => cancel(build.id)}
                  rebuild={() => start(build.project)}
                />
              </div>
              {build.error && (
                <p className={`${b.failed} ${b.wrapAny}`}>
                  <StatusIcon kind="bad" /> {build.error}
                </p>
              )}
              <Artifact key={`apk-${build.id}`} build={build} devices={devices} />
              <Log
                key={build.id}
                id={build.id}
                live={isLive(build.status)}
                waiting={
                  build.status === "queued" ? "Waiting: the rig builds one at a time." : null
                }
              />
            </div>
          )}
        </div>
      )}
    </main>
  );
}
