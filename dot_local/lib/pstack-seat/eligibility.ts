// Which repos pstack-seat may send to OpenAI and Google.
// docs/adr/0004-outside-seats-run-through-vendor-clis.md has the reasons.

import { join } from "node:path"
import { environment, git, isNotInstalled } from "./commands.ts"

/** The repo in a GitHub ssh or https URL, or undefined for any other URL. */
function githubRepo(url: string): { owner: string; name: string } | undefined {
  const [, owner, name] = url.match(/^[\w.-]+@github\.com:([\w-]+)\/([\w.-]+?)(?:\.git)?\/?$/) ??
    url.match(/^(?:https|ssh):\/\/(?:[\w.~%:-]+@)?github\.com(?::\d+)?\/([\w-]+)\/([\w.-]+?)(?:\.git)?\/?$/) ?? []
  return owner && name ? { owner: owner.toLowerCase(), name } : undefined
}

/** Whether GitHub says the repo is public. False when gh can't tell, and gh prints why. */
async function isPublic(repo: string): Promise<boolean> {
  try {
    const { success, stdout } = await new Deno.Command("gh", {
      args: ["api", "--hostname", "github.com", `repos/${repo}`, "--jq", ".visibility"],
      clearEnv: true,
      env: environment,
      stderr: "inherit",
    }).output()
    return success && new TextDecoder().decode(stdout).trim() === "public"
  } catch (error) {
    if (isNotInstalled(error)) return false
    throw error
  }
}

/** Whether a repo may be sent to another vendor, and the reason when it may not. */
export type Eligibility = { eligible: true } | { eligible: false; reason: string }

/** Decides whether the repo at `worktree`, a real path, may be sent to another vendor. */
export async function checkEligibility(worktree: string): Promise<Eligibility> {
  // agy's sandbox can write to both, so a seat could change another seat's worktree there.
  for (const shared of ["/tmp", Deno.env.get("TMPDIR") || "/tmp"]) {
    if (`${worktree}/`.startsWith(`${await Deno.realPath(shared)}/`)) {
      return { eligible: false, reason: `another seat could write to a worktree in ${shared}` }
    }
  }
  // git also answers for a folder inside a checkout, which may hold someone else's code.
  if (await git(worktree, "rev-parse", "--show-toplevel") !== worktree) {
    return { eligible: false, reason: `${worktree} is not the top of a git checkout` }
  }
  const repo = githubRepo(await git(worktree, "remote", "get-url", "origin") ?? "")
  if (!repo) return { eligible: false, reason: "the worktree has no origin on GitHub" }
  const { owner, name } = repo
  const list = join(Deno.env.get("HOME") ?? "", ".config/pstack-seat/eligible-owners")
  const owners = await Deno.readTextFile(list).catch(() => "")
  if (owners.toLowerCase().split("\n").includes(owner) || await isPublic(`${owner}/${name}`)) return { eligible: true }
  return { eligible: false, reason: `${owner} is not on ${list}, and gh does not say that ${owner}/${name} is public` }
}
