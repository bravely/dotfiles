# jake-mode is a chezmoi external, wired by its own bin/link

Every machine gets jake-mode by declaring it in `.chezmoiexternal.toml` as a git-repo
external at `~/dev/jake-mode`, which chezmoi clones and never pulls. A `run_onchange_after_`
script keeps the checkout current, at most hourly, and a `run_after_` script then runs
jake-mode's `bin/link --prune`. jake-mode is where every skill of my own
lives, so tracking `main` automatically is what we want. Linking stays in `bin/link` so jake-mode
remains the one place that knows how its skills and rules flatten into a harness.

The update is a script and not chezmoi's own pull because the checkout may be a jj one.
`jjw` and the worktree hooks colocate every repo a session starts in, jake-mode included,
and jj keeps git on a detached HEAD, where chezmoi's `git pull --ff-only` exits 1 and
fails the whole apply. The script fast-forwards a plain git checkout, as the pull did. A
colocated jj checkout it fetches, then moves onto `main@origin` only while its working
copy is empty and has no description, so work in progress is never moved off. When it
isn't moved, the script says so in one line and the apply goes on.

Dropping `refreshPeriod` from the external is what stops chezmoi pulling: an external with
none is cloned when it is missing and left alone after (checked on chezmoi 2.70). The script takes over the rate
limit. chezmoi runs a `run_onchange_` script again when its text changes, and the script
has a line that names the current hour, so it runs on the first apply of each hour.

## Considered Options

- **chezmoi-managed symlinks** (`symlink_` entries per skill): rejected. They duplicate
  `bin/link`'s logic and go stale whenever a skill is added or renamed in jake-mode.
- **A hand-run clone step in the README**: rejected. It is one more thing a new machine
  forgets, and it never keeps existing machines current.
- **A run script that clones, pulls, and only warns when the pull fails**: rejected in
  favour of the declared external, accepting the consequence below.
- **Keeping chezmoi's hourly pull and leaving a repo uncolocated**: rejected. I want every
  repo I work in to be a jj repo, and a rule that jake-mode alone stays git-only is
  one more thing to remember.

## Consequences

A failed update fails the whole `chezmoi apply`, not just jake-mode. For a plain git
checkout that happens when `~/dev/jake-mode` has diverged, is on a branch with no
upstream, or has uncommitted edits the pull would overwrite. jake-mode's own
conventions keep its main checkout clean on `main` (work happens in worktrees), so this
should be rare, and when it happens it is loud rather than silent. A colocated jj checkout
with work in it is the exception: it isn't moved and the apply goes on, because that is
work in progress, not a broken checkout. A fetch that fails, offline say, fails the apply
either way.

`chezmoi apply --refresh-externals` still runs chezmoi's own `git pull --ff-only`, which
fails on a colocated checkout. The README says to run the update script by hand instead.

The hourly limit is once per clock hour, not one hour after the last run, and
`--refresh-externals` no longer resets it.

The clone is pinned to HTTPS with a repo-local `insteadOf`, because the rendered
`.gitconfig` rewrites GitHub HTTPS URLs to SSH and lands before the clone on a new machine,
when no SSH keys exist yet.
