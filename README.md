# dotfiles

Managed with [chezmoi](https://chezmoi.io). Source of truth lives here; `chezmoi apply`
renders it into `$HOME`.

## New machine

In order. Each step depends on the ones before it.

1. **Sign in to the App Store.** `brew bundle` installs Mac App Store apps through
   `mas`, which can't sign in for you.

2. **Install Homebrew**, then put it on `PATH` for this shell. The rendered `.zshrc`
   does that for later shells. The installer also installs the Xcode command line
   tools (git, compilers) if they're missing.

   ```sh
   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
   eval "$(/opt/homebrew/bin/brew shellenv)"
   ```

3. **Install oh-my-zsh and its one third-party plugin** *before* chezmoi. Running the
   installer after chezmoi fails, because chezmoi has already created `~/.oh-my-zsh/custom`.
   `--keep-zshrc` stops it writing a `.zshrc` that chezmoi would then overwrite.

   ```sh
   sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended --keep-zshrc
   git clone https://github.com/zsh-users/zsh-autosuggestions ~/.oh-my-zsh/custom/plugins/zsh-autosuggestions
   ```

4. **Install mise.** It isn't in the Brewfile. It installs to `~/.local/bin/mise`, which
   the oh-my-zsh `mise` plugin activates.

   ```sh
   curl https://mise.run | sh
   ```

5. **Apply the dotfiles.** No SSH keys exist yet, so clone over HTTPS (the repo is public):

   ```sh
   brew install chezmoi
   chezmoi init --apply bravely/dotfiles
   ```

   `init` asks two questions and writes the answers to `~/.config/chezmoi/chezmoi.toml`:

   - **Email address**: used for `user.email` and as the principal in
     `~/.config/git/allowed_signers`.
   - **Work or personal machine**: personal machines also get `Brewfile.personal`,
     work machines `Brewfile.work`.

   `--apply` then renders everything in one pass. That includes cloning
   [jake-mode](https://github.com/bravely/jake-mode) to `~/dev/jake-mode` over HTTPS and
   linking its skills and rules into `~/.claude/`. Without that config, the first apply
   fails with `map has no entry for key "email"`. The `.chezmoi.toml.tmpl` in this repo
   exists to prevent that.

6. **Install everything else** (formulae, casks, Mac App Store apps):

   ```sh
   brew bundle --file=~/Brewfile
   ```

7. **Set up 1Password.** Sign in to the desktop app and turn on its SSH agent
   (Settings → Developer). Until step 10 gives this machine its own key, commit
   signing and pushing go through it: `.gitconfig` points `gpg.ssh.program` at its
   `op-ssh-sign`, and `~/.ssh/config` sends every host to its agent.

8. **Restore the age key and apply again.** The SoundSource settings in this repo are
   encrypted with age (see [SoundSource](#soundsource)), so the first apply, which had
   neither age nor the key, skipped them and said so. `brew bundle` has installed age
   and `op`, the 1Password CLI; `op` needs the desktop app's CLI integration (Settings
   → Developer). Pull the key out of 1Password, then apply again:

   ```sh
   mkdir -p ~/.config/chezmoi && op document get "dotfiles chezmoi age key" --out-file ~/.config/chezmoi/key.txt
   chezmoi apply
   ```

   `op document get` writes the file with mode 600, so no `chmod` is needed. The second
   apply decrypts the settings and merges them into SoundSource.

9. **Switch the dotfiles and jake-mode remotes to SSH** now that keys are available, and
   log in to `gh` over SSH:

   ```sh
   chezmoi git -- remote set-url origin git@github.com:bravely/dotfiles.git
   git -C ~/dev/jake-mode remote set-url origin git@github.com:bravely/jake-mode.git
   gh auth login -p ssh
   ```

   From then on, every `chezmoi apply` keeps gh's `git_protocol` on SSH
   (`run_after_gh-git-protocol.sh`).

10. **Give this machine its own key**, so it signs and pushes without anyone at it:

    ```sh
    machine-key add
    ```

    It asks for a browser sign-in to `gh` twice, once to grant the scopes for adding
    keys and once to drop them. Then apply, so this machine starts using the key:

    ```sh
    chezmoi apply
    ```

    The entry it wrote in the chezmoi source's `.chezmoidata/machine-keys.toml` is
    uncommitted. Land it with a pull request like any other change, so the other
    machines' `allowed_signers` trust the key too.

    See [Signing keys](#signing-keys) for revoking and replacing one.

11. **Grant permissions** when macOS asks: Karabiner-Elements needs Input Monitoring
    and its driver extension approved under Privacy & Security.

12. **Open a new terminal** so the rendered `.zshrc` loads, then run `chezmoi diff`. It
    should print nothing.

13. **Install Claude Code and let it fetch its plugins.** chezmoi has already written
    `~/.claude/settings.json`, which declares the plugins every machine gets. Claude Code
    installs them in the background during its first session, so launch it once, quit,
    and check:

    ```sh
    curl -fsSL https://claude.ai/install.sh | bash
    claude
    claude plugin list
    ```

    The list should show `mattpocock-skills@claude-plugins-official` and
    `pstack@cursor-plugins`. My own Promoted skills come from jake-mode, which step 5
    already cloned and wired; `ls -l ~/.claude/skills` should show links into
    `~/dev/jake-mode`. If one is missing, jake-mode's `wire-skills` skill has the
    troubleshooting order.

    Some entries there are real directories, not links. One is `todoist-cli`, the Todoist
    CLI's own skill for driving `td`. Every `chezmoi apply` installs it once `td` is
    on `PATH` (`run_after_td-claude-skill.sh`), and `td` rewrites it after its own
    upgrades. jake-mode's `todoist-access` skill says when a session uses it.
    `playwright-cli` is another, the Playwright CLI's skill for driving a browser
    and recording video. Every apply reinstalls it, so it matches the installed
    CLI after an upgrade (`run_after_playwright-cli-skill.sh`). jake-mode's
    `browser-automation` rule says when a session uses it.

    `~/.claude/mods/` holds my own mods, which are plugins that change how Claude Code
    looks or behaves. `cozy-cabin` is a theme for the desktop app's Code tab, with cool
    blue colors and a snowy cabin behind the chat. `CLAUDE_CODE_PLUGIN_DIRS` in
    `settings.json` names the folder, so every session loads each mod in it. After editing
    one, apply, then run `claude plugin test ~/.claude/mods/cozy-cabin`, which CI can't do.

    Claude sessions in this repo also get `~/dev/jake-mode` as an additional working
    directory, from `.claude/settings.json`, so a change that spans both repos needs
    no `/add-dir`. The path is written from `~` rather than as `../jake-mode` because
    relative entries resolve against the session's directory, and a session in a
    worktree under `.claude/worktrees/` would miss it. The entry grants file access
    only; it doesn't load jake-mode's CLAUDE.md. chezmoi skips the repo's `.claude/`,
    so none of it is installed into `~/.claude`.

14. **Sign in to Codex and Antigravity**, so pstack's review panels can give a seat to
    GPT and one to Gemini. Each sign-in opens a browser once:

    ```sh
    codex login
    agy
    ```

    Sign in to Codex with the ChatGPT account. Sign in to `agy` with the Legacy account,
    the one that holds the AI Pro plan, then quit it. chezmoi has already set Codex to
    keep its login in the keychain (`dot_codex/modify_config.toml`). Until both are
    signed in, `pstack-seat` fails those seats and names the command to run.

mise's global tool list, `~/.config/mise/config.toml`, is in this repo too, so `chezmoi apply`
writes it. On the apply after that file changes, `run_onchange_after_mise-install.sh.tmpl`
runs `mise install` to fetch the runtimes it names. A failed install fails the apply, and the
next apply tries again. On a new machine, step 4 has to come before step 5 for this to
happen; if mise isn't installed, the script skips the install. Every tool is pinned to an
exact version, so an apply installs something only when this file changes, never because a
new version came out. To upgrade a tool, change its version here, or run `mise use -g
TOOL@VERSION` and then `chezmoi re-add ~/.config/mise/config.toml`.

When another machine adds a package to the Brewfile, this one hears about it on its next
apply. `run_after_brewfile-check.sh` lists what `~/Brewfile` names and this Mac doesn't have,
on every apply until it's installed, and prints the `brew bundle` command that installs it. It
never installs anything itself. For the other direction, what is installed but in no list, run
`brewfile-sync`.

## Day to day

```sh
chezmoi diff      # what would change in $HOME
chezmoi apply     # apply it
chezmoi re-add    # pull edits made directly to a target file back into the source
```

Beware: `chezmoi apply` overwrites targets from the source, so installers that append to
`~/.zshrc` get erased. Run `chezmoi diff` after installing anything that edits dotfiles,
and fold what you want to keep back into the source.

The same goes for Claude Code: `/plugin`, `/config` and `/model` write to the live
`~/.claude/settings.json`. To keep a plugin or setting on every machine, run
`chezmoi re-add ~/.claude/settings.json` and commit; otherwise the next apply reverts it.

Claude Code ignores a declared marketplace, and stops loading every plugin from it, when
it was registered from a different source than settings.json declares, even another
spelling of the same repo (a git URL for a GitHub `owner/repo`). `claude plugin list`
then shows the plugin as "failed to load" with "added but ignored". To avoid it, declare
marketplaces as `"source": "github"` with `"repo"`, the form the CLI writes itself, and
add them with `/plugin marketplace add owner/repo`, never a URL. Don't edit the
declaration to match a stray registration; re-register instead:

```sh
claude plugin marketplace remove cursor-plugins   # also uninstalls its plugins
claude plugin marketplace add cursor/plugins
claude plugin install pstack@cursor-plugins
```

`chezmoi apply` also keeps jake-mode current: at most once an hour it updates
`~/dev/jake-mode`, then relinks its skills and rules, pruning links to any that were
removed. A plain git checkout gets `git pull --ff-only`. If it has diverged from `origin`,
is on a branch with no upstream, or has uncommitted edits to files the pull would change,
the pull fails and so does the whole apply. Sort out jake-mode's main checkout and apply
again.

A checkout jj has taken over (`jjw` and the worktree hooks colocate repos, and git then
sits on a detached HEAD, where `git pull` fails) gets `jj git fetch` instead. It moves
onto `main@origin` only while its working copy is empty and has no description. Otherwise
it stays where it is, the apply prints one line saying jake-mode wasn't moved, and the
apply goes on.

To update now instead of waiting out the hour, run the update script by hand. Don't use
`chezmoi apply --refresh-externals`, which still runs `git pull` and fails on a jj
checkout.

```sh
chezmoi execute-template <"$(chezmoi source-path)/run_onchange_after_jake-mode-update.sh.tmpl" | sh
```

## Signing keys

Each machine signs commits and pushes to GitHub with its own key, with no prompt. On
a Mac the key lives in the Secure Enclave and can't be copied off; on WSL it is a key
file. `.chezmoidata/machine-keys.toml` lists every machine's key, the gitconfig, jj and
`~/.ssh/config` templates take this machine's, and `allowed_signers` trusts them all.
A machine with no key of its own signs through 1Password as before. The reasoning is
in `docs/adr/0003-commit-signing.md.age`, encrypted (see `docs/agents/domain.md`).

```sh
machine-key add               # give this machine its key; commit the entry it writes
machine-key revoke MACHINE    # from any machine: delete its keys from GitHub, date its entry
machine-key check             # warn if this Mac's key is near the date sc_auth gives it
```

`revoke` keeps the entry, dated, so commits the machine signed before that day still
verify. To replace a key, revoke it and add again. Every `chezmoi apply` runs `check`
(`run_after_machine-key-check.sh`), so a key nearing its date says so.

## Scripts

`~/.local/bin/gh-repo-profile` applies my standard GitHub repo settings profile —
squash-only merges with auto-merge on, no wiki, Dependabot alerts on, and a "Safe
Main" ruleset that makes the default branch PR-only, signed, linear and CI-gated with
no bypass for anyone, admins included.

```sh
gh-repo-profile OWNER/REPO            # apply it
gh-repo-profile --dry-run OWNER/REPO  # show what would change
gh-repo-profile --help                # flags, and what is deliberately out of scope
```

It is idempotent, so re-running it updates in place rather than failing on the
existing ruleset. The profile came from auditing every non-default setting on one of
my own repos.

Two sharp edges the ruleset creates, both with an escape hatch:

- The required status check defaults to `ci`, which is a check *context* — for an
  ordinary workflow job, its job id. A repo with no job by that id can never merge to
  its default branch. The script warns when it can't find one; `--ci-check NAME` and
  `--no-status-check` change or drop it.
- Signed commits are required with no bypass, so an agent that commits unsigned gets
  stuck until the commits are re-signed. `--no-signatures` drops that rule.

Settings only. Workflow files, `.github/dependabot.yml` and labels are repo content
rather than settings, and are not copied.

`~/.local/bin/claude-rc` keeps a `claude remote-control` server running for a repo,
so I can start sessions in it from claude.ai/code or the Claude mobile app while this
Mac is awake. Each server is a LaunchAgent that starts at login and is restarted if it
dies. The script writes the agents on demand rather than chezmoi writing them, because
which repos get one differs per machine and they often aren't cloned when chezmoi runs.
The exception is jake-mode, which every machine has: every `chezmoi apply` runs
`claude-rc ensure ~/dev/jake-mode` (`run_after_claude-rc-jake-mode.sh`). Until the
one-time steps below are done, it prints what `ensure` refused with and lets the
apply finish.

```sh
claude-rc ensure [DIR]           # set up or update the server for the repo at DIR (default: here); no-op if current
claude-rc status                 # every server and the updater, and what's wrong with each
claude-rc restart [DIR | --all]  # restart one server, or all of them
claude-rc remove [DIR]           # stop it and delete its LaunchAgent, even if the repo is gone
```

A worktree resolves to its main checkout, so running it from a session's worktree
sets up the repo itself; a submodule is served as itself. `ensure` rewrites and
reloads a server whose LaunchAgent differs from what the script writes now, so
rerunning it after the script changes picks the change up. Everything exits 1
when it couldn't do what was asked, so another session can rely on the status. Each remote session gets its own worktree
(`--spawn=worktree`) and runs in auto permission mode. The servers use whichever
Claude account this Mac is logged in to, so a work machine serves the work account.
Logs are in `~/Library/Logs/claude-rc-<path>.log`. The servers run the native
installer's `~/.local/bin/claude` when it exists, and otherwise whichever `claude` is
on PATH, such as Homebrew's `/opt/homebrew/bin/claude`.

`ensure` also installs one updater agent per machine, because Claude's updater
prunes old versions, and a server still running a pruned version reports Ready
while every session it starts fails. An update installs the new version and
repoints the `claude` symlink at it, and launchd's WatchPaths never fires for a
repointed symlink. So the updater watches the folder holding `claude` and runs
`claude-rc restart --if-updated`, which restarts every server only when `claude`
resolves to a different file than at the last restart
(`~/.local/state/claude-rc/restarted-onto`).

A server has no terminal to answer prompts, so two one-time steps come first, and
`ensure` refuses until they're done:

1. Run `claude` in the repo and accept the folder-trust prompt.
2. Once per Mac, run `claude remote-control` in a terminal, answer `y`, wait for
   Ready, then Ctrl+C. That terminal run keeps the folder registered for a few
   minutes after it stops. A server started meanwhile fails with "already served
   by a terminal `claude remote-control`" and launchd retries it every minute
   until the registration expires. A server restarted by launchd doesn't hit this.

Each start registers a new environment rather than reusing the last one, so every
restart, including the updater's, leaves a grayed-out entry for that repo in the
Claude app. The live one is the one that isn't grayed out.

`~/.local/bin/jjw-cmd` is a Deno script that makes, lists, removes and picks jj workspaces
under `~/jj-workspaces`, and `jjw` is the zsh function (`~/.oh-my-zsh/custom/jjw.zsh`) that
runs it and then `cd`s into a new or picked workspace, which a script can't do for the shell
that started it. The `deno` it runs on comes from mise. It's adapted from David Crespo's
[`jjw`](https://github.com/david-crespo/dotfiles/blob/main/bin/jjw.ts).

```sh
jjw                                # or jjw cd: pick one from a list
jjw create [--reuse] [-r REVSET]... [--] [NAME]   # alias: jjw c
jjw ls
jjw rm [--discard] [--missing-ok] NAME-OR-PATH...
```

The workspace is `~/jj-workspaces/<repo>-NAME`, or `<repo>-N` for the lowest N that no folder
and no workspace of the repo has, so a number whose folder was deleted by hand stays taken
until the workspace is removed. A NAME that is taken is refused. With `--reuse`, a NAME whose
workspace of this repo is already there gets that workspace's path, and one whose path
anything else holds, such as another repo's workspace or a stray folder, gets the first free
`-2`, `-3` and so on. After `--`, a NAME may start with a dash. Each `-r` becomes a parent of
the new working copy, as in `jj workspace add -r`. A git repo with no jj repo is colocated
first, at its main checkout, which a linked git worktree leads to through git's common dir.
The repo's ignored files that its `.worktreeinclude` lists are copied in, a symlink as a
symlink, and `.claude/settings.local.json`, `.claude/notes` and `CLAUDE.local.md` are linked
to the originals when they exist and are ignored. It takes git to tell which files those are,
so a jj repo with no git beside it gets none, with a line that says so. Run from inside
another workspace, it names and links relative to the repo's main checkout. One `create` runs
at a time in a repo, since jj and git can't make two workspaces at once: the next waits up to
two minutes for a lock that the kernel drops when its holder exits, however it exits. A
create that fails partway deletes the folder and forgets the workspace, so the same command
can run again. `jjw-cmd` alone prints the path instead of changing
directory.

`jjw ls` prints a row for each of the repo's workspaces, from the default workspace or any
other: a star on the one you're in, its name, the change id of its working copy and the first
line of that change's description. A working copy that is empty and has no description shows
its parent instead, since that's where the work is. `jjw` passes `ls` through to `jjw-cmd`
unchanged.

`jjw rm` takes any number of workspaces, each by name or by the path of its folder. The path
form matters for a workspace whose name isn't its folder's, such as one made with
`jj workspace add --name`. It runs `jj workspace remove`, which records each working copy in
a commit, forgets the workspace and deletes its folder, so only the files git ignores are
lost. With `--discard` it deletes the folder and then runs `jj workspace forget` instead, so
edits that no jj command has recorded yet are lost; anything one has recorded stays in the repo.
A delete that fails leaves the workspace listed, so the same command can finish it later.
Both forms then run `git worktree prune`, so git lists no worktree for the workspace. A
workspace whose folder is already gone has nothing to record, so only `--discard` takes it.
The main checkout is refused under any name. It's the workspace whose `.jj/repo` is the repo
itself, where every other workspace's `.jj/repo` is a file naming it. The workspace you run it
in is refused too, and so is one whose folder is still there but isn't a workspace of this
repo, such as another repo's workspace made at the same path after the folder was deleted. The
whole call is refused when any argument is one of these or isn't a workspace. Nothing is
removed in those cases. With `--missing-ok`, an argument that isn't a workspace and has no
folder is skipped with a note instead, since nothing of it is left. Run outside any jj
workspace, `rm` acts on the repo whose workspace folder the first argument is. `jjw` passes
`rm` through to `jjw-cmd` unchanged.

`jjw` alone, or `jjw cd`, shows the `ls` rows as a list, starting on the workspace you're in.
j, k, the arrow keys and Page Up and Down move. Enter `cd`s into the highlighted workspace,
and `n` asks for a name (empty for the next number), makes a workspace as `create` does and
`cd`s into it. `o` opens the highlighted workspace in a new tab of the Rex terminal you're in,
right after this one. It runs `rex`, which Rex puts on the `PATH` of the terminals it opens,
and says so when it isn't there. `l` shows `jj log` from the highlighted workspace. `d` removes
it as `rm` does, after asking, and refuses what `rm` refuses without asking. q, Esc and Ctrl+C
quit without changing directory. With no terminal on stdin, `jjw-cmd` fails with its usage
instead of waiting for keys. The list is drawn with Inquirer, an npm package
that Deno fetches the first time the list opens, so `create`, `ls` and `rm` need no network and no
cached packages.

`~/.local/bin/claude-worktree-create` and `claude-worktree-remove` are Claude Code's
`WorktreeCreate` and `WorktreeRemove` hooks, registered in `~/.claude/settings.json`. They run
every worktree session (the desktop app, `--worktree`, subagent isolation) in a jj workspace
instead of a git worktree, so `jj` in a session acts on that session's own working copy and
not the main checkout's. Each reads the JSON Claude Code sends on stdin and hands the work to
`jjw-cmd`:

- **Create** runs `jjw-cmd create --reuse` from the session's `cwd` and prints the
  workspace's path, the one thing on its stdout, as Claude Code expects. A name Claude Code
  has seen before gets the workspace it had, which Claude Code resumes. A `/` in the name
  becomes a `+`, as in Claude Code's own worktree folders. The workspace starts from
  `trunk()`. A repo with no remote default bookmark has no trunk, and jj's `trunk()` is then
  the empty root commit, so the workspace starts from the commit the checkout is on (git's
  `HEAD`) instead. `jjw-cmd` colocates a git-only repo first, and sessions started at once,
  as parallel subagents are, take turns. A hook turns off Claude Code's own
  `.worktreeinclude` handling, which `jjw-cmd create` does itself. A jj workspace has no
  branch, so Claude Code has none to clean up.
- **Remove** runs `jjw-cmd rm --discard` on the worktree's path, from `/`, so `jjw-cmd` finds
  the repo from the folder's own `.jj` and not from `cwd`, which may be the worktree, another
  repo, or gone. The desktop app doesn't ask before it archives a jj workspace with edits, and
  it calls the hook with the edits still on disk, so edits no jj command has recorded are
  discarded. A worktree from before the hooks were installed is a plain git worktree, and the
  hook removes it with `git worktree remove --force`, as Claude Code does without a hook. A
  folder that is already gone leaves only jj's or git's record of it, which the hook drops in
  the repo it finds from `cwd`, or the nearest folder above it that is still there. With no
  repo there, it says so on stderr and exits 0, since nothing is left on disk.

Both fail on input without the fields they need, and a failed create fails the session's
start. They put `~/.local/bin` first on `PATH` and Homebrew's `bin` last, because a hook may
start without Homebrew, and `jjw-cmd` needs `deno`, `jj` and `git` (the hooks themselves
need `jq`). The `deno` comes from mise when mise has one, but not through mise's shim, which
reads the `mise.toml` of the folder it runs in and fails on one that isn't trusted: the hook
runs the shim once from `HOME` to ask where its `deno` is, and puts that folder first. To go
back to git worktrees, delete the two entries from `private_dot_claude/private_settings.json`
and apply.

## SoundSource

[SoundSource](https://rogueamoeba.com/soundsource/) has no export feature, so its settings
travel as copies of the preference files it keeps, in `soundsource/` here. The repo is
public and those files carry device serial numbers and Bluetooth and AirPlay addresses,
so every copy is encrypted with [age](https://age-encryption.org) and only the
ciphertext is committed: `soundsource/*.plist.age`, plus `soundsource/recipient.txt`,
the public key they are encrypted to. The private key is the 1Password document
"dotfiles chezmoi age key", kept at `~/.config/chezmoi/key.txt`. (chezmoi has its own age
support; this doesn't use it, so chezmoi's config stays as `chezmoi init` writes it.)
chezmoi doesn't deploy the folder. `run_after_soundsource.sh.tmpl` decrypts and merges it
into the live settings on an apply.

What's synced:

- **Main preferences**, from an allowlist of keys in `soundsource-export`: device groups,
  hotkeys, latency mode, menu bar icon, input and output priorities, audio exclusions and
  the update preferences.
- **Device overrides**, whole: nicknames, icons, maximum volumes, sort priority.
- **Presets**: the Quick Configs and the EQ presets.

What isn't: the license key, which must never enter this repo, even encrypted, so enter it
once per Mac. Window frames, launch counts, update-check times, version stamps and the
Bluetooth devices seen stay out because they belong to one Mac. `Models.v2.plist` and
`hpeq_profiles/` aren't touched.

After changing settings on this Mac, refresh the copies and commit:

```sh
soundsource-export
chezmoi git -- status soundsource/
```

It needs `age` and `~/.config/chezmoi/key.txt`. It builds the plaintext in a private
temporary folder that it removes on the way out, never in the repo. age's output differs on
every run, so a copy whose settings haven't changed is left byte for byte as it was, and
the commit holds only the ones that changed. A diff of ciphertext says nothing about what
changed; to read a stored copy:

```sh
age -d -i ~/.config/chezmoi/key.txt soundsource/com.rogueamoeba.device-overrides.plist.age | less
```

To change the key, put the new key at `~/.config/chezmoi/key.txt` first, write its public
half to `soundsource/recipient.txt` (`age-keygen -y ~/.config/chezmoi/key.txt`), then run
`soundsource-export`: it seals every copy to the new recipient. Copies sealed to the old
one stay in git history, readable with the old key.

`run_after_soundsource.sh.tmpl` runs on every apply and decides for itself, because chezmoi
would not run a changed-only script again after the key arrives. With no `age` or no key it
prints one line saying the settings were skipped and changes nothing, so a new Mac's first
apply passes; apply again once both are there (step 8 above). Otherwise it applies the
stored copies once per change: `~/.local/state/soundsource/applied` holds the hash of the
copies last applied, written only after everything worked, so a failed apply is tried
again and an unchanged repo leaves SoundSource alone. `soundsource-export` writes it too,
since the Mac that exported already has those settings: its next apply leaves SoundSource,
and anything changed there since, alone. Delete that file to merge the stored settings
again.

An apply merges, it doesn't replace. Each stored key overwrites the same key in the live
settings, and every other live key stays, so the license key and any device the repo
doesn't list survive. The presets file is the exception: it is replaced whole. If
SoundSource is running, the script quits it first (macOS may ask whether the terminal can
control SoundSource), because a running SoundSource would write its own settings back
over the merge, and starts it again afterwards, even when the apply fails after asking
it to quit. On a new Mac the settings arrive with the second apply (step 8); if you haven't
opened SoundSource by then, it first launches with them in place.

## Tests

```sh
bats --jobs "$(sysctl -n hw.ncpu)" --no-parallelize-within-files test/
```

That runs a test file per core at once, and takes about a minute on a Mac. Inside a
file, bats would run tests in parallel too, but it waits a second for each free slot,
so the slow files are split by subject instead. `bats test/` runs them one at a time.
The suite needs `bats-core`, `parallel`, `chezmoi`, `jq`, `jj`, `deno` and `age` (all in
the Brewfile) and nothing else. `deno`
has to be one outside your home folder, such as the Brewfile's, because the tests' sandbox
closes the home folder and so can't run the copy mise installs there. The network is used
once, before any test runs, for `deno cache` to fetch the modules `jjw-cmd` imports into
the throwaway home that every test starts from; no test has it. No secrets, no
GitHub token. CI runs the same command for every pull request and every push to `main`,
on four `macos-latest` runners at once, each given a share of the test files. The job
that passes when all four did is called `ci`, which is the check `gh-repo-profile`
requires by default.

Each script and template is tested the way it is installed. `chezmoi apply` puts the
scripts in a throwaway home, and the real `plutil`, `jq`, `git` and `chezmoi` run
against it, and so does `age`, with a throwaway key each test makes for itself.
`launchctl`, `claude`, `codex`, `agy`, `gh`, `brew`, `starship`, `sleep`, `defaults`, `osascript`, `pgrep`,
`open` and `rex` are stubs in `test/stubs/`. `launchctl` remembers what is loaded, `gh` answers
from a route table and records what it was sent, and `defaults` keeps each preferences
domain in a file.

No test can touch this Mac. Every command a test runs gets an empty environment, a
home inside the test's own temporary directory, and a `PATH` that lists only the real
tools in `test/harness.bash` and the stubs. On top of that, macOS's sandbox refuses it
any write outside that directory, any access to your real home (the repo under test
excepted), the network, and the real `launchctl`, `defaults`, `osascript` and `open`.
The live LaunchAgents, `~/.claude.json`, SoundSource's preferences and your GitHub
settings are out of reach by construction. One allowance: chezmoi stats every entry of
its source, so a file the repo links to elsewhere in your home, as a jj workspace links
`.claude/settings.local.json` to the main checkout's, can be stat'ed. It still can't be
read.
`test/isolation.bats` tests those promises. If it fails, trust no other result.

To test a new script, add `test/<name>.bats` (`test/repo.bats` fails until you do),
start it with `load harness`, and call the script by name:

```bash
@test "--no-signatures drops only the signed-commits rule" {
  run gh-repo-profile --no-signatures bravely/example
  [ "$status" -eq 0 ]
  [[ $(stub gh sent | jq -r '[.rules[].type] | join(" ")') != *required_signatures* ]] || false
}
```

A script that reads keys runs under `on_terminal STEPS CMD...`, which gives it a terminal that
`/usr/bin/expect` drives with STEPS, such as `expect Workspaces; send j\r`. expect runs outside
macOS's sandbox, which lets nothing inside it open a terminal, and the command runs inside it
as usual.

`stub TOOL VERB` configures a stub or reads back what it saw (`calls`, `sent`, `fail`,
plus the verbs listed at the top of each file in `test/stubs/`). A stub exits 99 on a
call it does not model, so a script that starts using a new subcommand fails the test
instead of passing by luck.

Write every `[[ ]]` assertion as `[[ ... ]] || false`. Bats runs on macOS's bash 3.2,
which ignores a failing `[[ ]]` that is not a test's last command, so the test would
pass without checking anything. `test/repo.bats` fails on a line that starts with `[[`
or `!` and does not end in `|| false`. For a negated command, use `run` and check
`$status`. Bash 3.2 also ignores a failing command inside `$(...)`, so a fixture that
tests call that way ends each step in `|| return 1`.
