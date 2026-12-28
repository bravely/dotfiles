// How pstack-seat and its modules run other commands. The command itself is
// dot_local/bin/executable_pstack-seat, whose first line lists what Deno lets it run and read.

/** The environment of every command run here. Only what they need, so no API key is billed. */
export const environment = Object.fromEntries(
  ["HOME", "PATH", "USER", "LOGNAME", "SHELL", "LANG", "TMPDIR"]
    .map((name) => [name, Deno.env.get(name)])
    .filter(([, value]) => value !== undefined),
)

/** Whether a command failed to start because it isn't on PATH. With --allow-run, Deno says it may not run. */
export const isNotInstalled = (error: unknown): boolean =>
  error instanceof Deno.errors.NotFound || error instanceof Deno.errors.NotCapable

/** What git prints for a command run in `folder`, or undefined when it fails. */
export async function git(folder: string, ...args: string[]): Promise<string | undefined> {
  const { success, stdout } = await new Deno.Command("git", {
    args: ["-C", folder, ...args],
    clearEnv: true,
    env: environment,
    stderr: "null",
  }).output()
  return success ? new TextDecoder().decode(stdout).trim() : undefined
}
