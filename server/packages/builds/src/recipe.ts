import { ProjectName } from "@mml/protocol";
import { z } from "zod";

export const RECIPE_FILE = "mml.toml";

/** A path inside the project: relative, and never climbing out of it. */
const Inside = z
  .string()
  .min(1)
  .max(256)
  .refine(
    (p) => !p.startsWith("/") && !p.split("/").includes(".."),
    "must stay inside the project",
  );
const Command = z.string().min(1).max(2000);

// Strict: a key that would be silently ignored (release, tunnels) is better refused.
const Recipe = z.strictObject({
  project: z.strictObject({ name: ProjectName }),
  android: z.strictObject({
    /** Where `debug` runs and `artifact` is looked for. */
    dir: Inside.default("."),
    /** Runs in the project root before the build, e.g. installing dependencies. */
    prepare: Command.optional(),
    debug: Command,
    /** A glob for the APK, relative to `dir`. */
    artifact: Inside,
  }),
});
export type Recipe = z.infer<typeof Recipe>;

export class RecipeError extends Error {}

/** Parses a mml.toml; the error says which key is wrong, never a path on this machine. */
export function parseRecipe(toml: string): Recipe {
  if (toml.length > 16 * 1024) throw new RecipeError(`${RECIPE_FILE} is over 16 KB`);
  let data: unknown;
  try {
    data = Bun.TOML.parse(toml);
  } catch (e) {
    throw new RecipeError(`${RECIPE_FILE} is not valid TOML: ${(e as Error).message}`);
  }
  const r = Recipe.safeParse(data);
  if (r.success) return r.data;
  const issue = r.error.issues[0];
  throw new RecipeError(
    `${RECIPE_FILE}: ${issue?.path.join(".") || "top level"}: ${issue?.message ?? "not valid"}`,
  );
}
