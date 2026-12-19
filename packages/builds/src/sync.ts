import { existsSync, lstatSync, readFileSync } from "node:fs";
import { basename, join } from "node:path";
import { parseRecipe, RECIPE_FILE, type Recipe } from "./recipe.ts";

// Mac side: which files of a project go to the rig, and the commands that put them there.

/** Signing keys never leave this Mac. Android's debug keystore is not a secret. */
const SECRET =
  /\.(jks|keystore|bks|p12|pfx|p8|pk8|pem|key|mobileprovision)$|^\.env(\..*)?$|^(keystore|key|signing)\.properties$/i;
/** local.properties names this Mac's SDK, which the rig does not have. */
const LOCAL_ONLY = /^local\.properties$/;

export function mayLeaveThisMac(path: string): boolean {
  const name = basename(path);
  if (name === "debug.keystore") return true;
  return !SECRET.test(name) && !LOCAL_ONLY.test(name);
}

export function readRecipe(dir: string): Recipe {
  const file = join(dir, RECIPE_FILE);
  if (!existsSync(file)) {
    throw new Error(`No ${RECIPE_FILE} here. Add one to the project's root, then run mml build.`);
  }
  return parseRecipe(readFileSync(file, "utf8"));
}

function gitFiles(dir: string, args: string[]): string[] {
  const git = Bun.spawnSync(["git", "ls-files", "-z", "--exclude-standard", ...args], {
    cwd: dir,
    stdout: "pipe",
    stderr: "pipe",
  });
  if (git.exitCode !== 0) {
    throw new Error("mml build needs the project in a git repository (it follows .gitignore).");
  }
  return git.stdout.toString().split("\0").filter(Boolean);
}

/**
 * Projects usually ignore debug.keystore, yet a debug build signs with it. Its password is
 * Android's public default, so it is the one ignored file that goes.
 */
const debugKeys = (dir: string) =>
  gitFiles(dir, ["--others", "--ignored", "--", ":(glob)**/debug.keystore"]).filter(
    (f) => !/(^|\/)(node_modules|build)\//.test(f),
  );

/** Tracked and untracked files git does not ignore, minus what must not be copied. */
export function sourceFiles(dir: string): { files: string[]; held: string[]; nested: string[] } {
  const listed = [...gitFiles(dir, ["--cached", "--others"]), ...debugKeys(dir)];
  const files: string[] = [];
  const held: string[] = [];
  const nested: string[] = [];
  for (const f of new Set(listed)) {
    // A deleted but still tracked file has nothing to send; a submodule shows as a folder.
    let stat: ReturnType<typeof lstatSync>;
    try {
      stat = lstatSync(join(dir, f));
    } catch {
      continue;
    }
    if (stat.isDirectory()) {
      nested.push(f.replace(/\/$/, ""));
      continue;
    }
    (mayLeaveThisMac(f) ? files : held).push(f);
  }
  return { files, held, nested };
}

export interface RigTarget {
  /** SSH alias of the rig. */
  host: string;
  /** The folder on the rig holding all projects, e.g. /var/mml/projects. */
  root: string;
  /** Prefix that runs a command as the build user, e.g. "sudo -n -u _mml". */
  as: string;
}

/**
 * Removes what the last sync sent and this one does not, then records this one. It runs
 * before the copy: a file may have become a folder, or changed only the case of its name.
 * Only files we sent are removed, so node_modules and build folders on the rig stay, and
 * nothing is removed through a link. $1 is the project, $2 its list; the new list is stdin.
 */
export const PRUNE = `cd "$1" && new=$(mktemp) && tr "\\0" "\\n" | LC_ALL=C sort > "$new" &&
if [ -f "$2" ]; then LC_ALL=C comm -23 "$2" "$new" | while IFS= read -r f; do
  case "$f" in /*|..|../*|*/..|*/../*) continue;; esac
  d=$f; while case $d in */*) true;; *) false;; esac; do d=\${d%/*}; [ -L "$d" ] && continue 2; done
  if [ -d "$f" ] && [ ! -L "$f" ]; then continue; fi
  rm -f -- "$f"
  d=$f; while case $d in */*) true;; *) false;; esac; do d=\${d%/*}; rmdir -- "$d" 2>/dev/null || break; done
done; fi && mv "$new" "$2"`;

const quote = (s: string) => `'${s.replace(/'/g, `'\\''`)}'`;

/** Sends a project's source to the rig. `name` comes from its recipe, so it is a safe folder. */
export function syncSource(dir: string, name: string, files: string[], rig: RigTarget): void {
  const project = `${rig.root}/${name}`;
  const list = new TextEncoder().encode(files.map((f) => `${f}\0`).join(""));
  const run = (cmd: string[], stdin?: Uint8Array) => {
    const r = Bun.spawnSync(cmd, {
      cwd: dir,
      ...(stdin ? { stdin } : {}),
      stdout: "pipe",
      stderr: "pipe",
    });
    if (r.exitCode !== 0) {
      throw new Error(`${cmd[0]}: ${r.stderr.toString().trim().split("\n").pop() ?? "failed"}`);
    }
  };
  const ssh = ["ssh", "-T", "-o", "BatchMode=yes", rig.host];
  // The build user can't read the owner's home, where an SSH command starts.
  const as = `cd /tmp && ${rig.as}`;
  run([...ssh, `${as} mkdir -p ${quote(project)}`]);
  run(
    [...ssh, `${as} sh -c ${quote(PRUNE)} sh ${quote(project)} ${quote(`${project}.files`)}`],
    list,
  );
  run(
    [
      "rsync",
      "-a",
      // A folder that became a file or a link is replaced, whatever the rig left in it.
      "--force",
      "--from0",
      "--files-from=-",
      `--rsync-path=${as} /opt/homebrew/bin/rsync`,
      "./",
      `${rig.host}:${project}/`,
    ],
    list,
  );
}
