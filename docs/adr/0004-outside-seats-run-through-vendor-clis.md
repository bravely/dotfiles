# Outside seats run through vendor CLIs on my subscriptions

pstack's review panels (interrogate's adversaries, arena's runners and its cross-judge) are
better when the seats come from different vendors. Each GPT seat runs through OpenAI's
`codex exec`, signed in with my ChatGPT plan. Each Gemini seat runs through Google's
`agy -p`, signed in with the AI Pro plan on my Legacy account. Each vendor's CLI is a full
coding agent with its own sandbox. In a seat, edits stay inside the seat's worktree and
its temp folders and the network is off, so a seat can run most of the repros that
interrogate demands without a permission bypass. `pstack-seat` is the one command that starts a seat.

Both CLIs are installed on every Mac, the Solace one included. `pstack-seat` decides per
repo. It runs a seat only when the repo's `origin` owner on GitHub is on an allowlist, which
starts as `bravely` alone. Any other repo gets an all-Claude panel, including a repo with
no remote, because its code would otherwise reach OpenAI and Google under terms meant for
my own work.

## Considered Options

- **API keys through Simon Willison's `llm`, with `llm-coding-agent` for file and shell
  tools**: rejected. It worked in a test, but it bills per token on top of subscriptions I
  already pay for. Its shell commands also run unsandboxed and can leave the worktree.
- **`agy` with `--dangerously-skip-permissions`**: rejected. The auto-mode classifier
  blocks it, and the agent could write anywhere I can. `--sandbox` with
  `proceed-in-sandbox` lets the same seat run its commands inside Seatbelt.
- **A denylist of employer orgs**: rejected. A new employer's org would be allowed until I
  remembered to add it.
- **Installing the CLIs only on personal Macs**: rejected. The repo is what decides whether
  code may leave, not the machine, and one install everywhere is simpler to keep up.

## Consequences

A seat can run out of quota partway through a panel. `pstack-seat` reports it with its own
exit code, and pstack drops that seat instead of falling back to per-token billing. Each
CLI needs a one-time interactive sign-in on every new Mac before its seats work. Seat
worktrees must live outside `/tmp`, because `agy`'s sandbox lets a command write anywhere
under it, so one seat could reach another's worktree.

Codex's own sandbox modes let a command read any file I can, and what it prints goes to
OpenAI. So a GPT seat runs under a permission profile that `pstack-seat` writes: it can
read the worktree, the `.git` behind it, installed tools and git's settings, and nothing
else of mine. It can't use `/tmp` at all. OpenAI calls these profiles beta, so a Codex
update may change how they're written.

`agy` lets its model ask for a command to run outside the sandbox (`BypassSandbox`), and
approves the ones it thinks safe, such as `curl`, without a prompt. No setting turns that
off, so a hook in `~/.gemini/config/hooks.json` refuses it inside a seat, and
`pstack-seat` won't start a Gemini seat without the hook.

Some commands can't run inside a seat. macOS refuses a sandbox inside a sandbox, so a
test suite that uses `sandbox-exec`, such as this repo's, can't start there. The session
that called the seat runs those. In a jj workspace a seat reads history and diffs with
git, because jj writes to its repo store in the main checkout, outside the worktree.
