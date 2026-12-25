#!/usr/bin/env bats
#
# Tests for dot_local/bin/executable_pstack-seat, which runs one outside review seat (a
# non-Claude model, through its vendor's own CLI) in a worktree, and only in a repo whose
# origin owner is on the allowlist chezmoi renders into ~/.config/pstack-seat. The script
# runs as chezmoi installs it, with the real git, jj and jq against fixture repos in the
# sandbox (harness.bash).
#
# Usage, then the eligibility gate. Each later section is a runner or a failure.

bats_require_minimum_version 1.5.0
load harness

setup() {
  sandbox_init
  echo 'Break this change.' >"$HOME/brief.md"
  owners bravely
}

# owners OWNER...: the allowlist chezmoi deploys, as these owners.
owners() {
  mkdir -p "$HOME/.config/pstack-seat"
  printf '%s\n' "$@" >"$HOME/.config/pstack-seat/eligible-owners"
}

# checkout PATH [ORIGIN-URL]: a git checkout at ~/PATH, with that origin when given.
# Prints its path.
checkout() {
  mkdir -p "$HOME/$1"
  in_sandbox git -C "$HOME/$1" init -q || return 1
  [ -z "${2-}" ] || in_sandbox git -C "$HOME/$1" remote add origin "$2" || return 1
  echo "$HOME/$1"
}

# jj_workspace PATH [ORIGIN-URL]: a jj repo at ~/PATH with no .git beside its .jj, with that
# origin when given. Prints its path.
jj_workspace() {
  mkdir -p "$HOME/$1"
  (cd "$HOME/$1" && in_sandbox jj git init --no-colocate >/dev/null 2>&1) || return 1
  [ ! -e "$HOME/$1/.git" ] || return 1
  [ -z "${2-}" ] || in_sandbox jj -R "$HOME/$1" git remote add origin "$2" || return 1
  echo "$HOME/$1"
}

# seat WORKTREE [ARGS...]: one gpt seat on WORKTREE, briefed by ~/brief.md.
seat() {
  pstack-seat gpt-6.2-sol "$1" "$HOME/brief.md" "$HOME/report.md" "${@:2}"
}

# A call that got past the gate. This commit has no runner behind it, so it stops there.
passes_the_gate() {
  [ "$status" -eq 1 ]
  [[ $output == *"eligible, but no runner is wired up yet"* ]] || false
}

@test "usage: no arguments prints usage on stderr and exits 2" {
  run --separate-stderr pstack-seat
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [[ $stderr == "Usage: pstack-seat MODEL WORKTREE BRIEF-FILE REPORT-FILE"* ]] || false
}

@test "usage: --help prints usage on stdout and exits 0" {
  run --separate-stderr pstack-seat --help
  [ "$status" -eq 0 ]
  [[ $output == "Usage: pstack-seat MODEL WORKTREE BRIEF-FILE REPORT-FILE"* ]] || false
  [ -z "$stderr" ]
}

@test "usage: an unknown option exits 2" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo" --read-write
  [ "$status" -eq 2 ]
  [[ $output == *"unknown option: --read-write"* ]] || false
}

@test "usage: a fifth positional argument exits 2" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo" extra
  [ "$status" -eq 2 ]
}

@test "usage: a worktree that is not a directory exits 2" {
  run seat "$HOME/nowhere"
  [ "$status" -eq 2 ]
  [[ $output == *"not a directory: $HOME/nowhere"* ]] || false
}

@test "usage: a brief file that is not there exits 2" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  rm "$HOME/brief.md"
  run seat "$repo"
  [ "$status" -eq 2 ]
  [[ $output == *"no brief file: $HOME/brief.md"* ]] || false
}

@test "eligible: an ssh remote whose owner is on the list passes the gate" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  passes_the_gate
}

@test "eligible: an https remote passes" {
  repo=$(checkout dev/x https://github.com/bravely/x.git)
  run seat "$repo"
  passes_the_gate
}

@test "eligible: an https remote with a token and no .git suffix passes" {
  repo=$(checkout dev/x https://x-access-token:abc@github.com/bravely/x)
  run seat "$repo"
  passes_the_gate
}

@test "eligible: an ssh:// remote with a port passes" {
  repo=$(checkout dev/x ssh://git@github.com:22/bravely/x.git)
  run seat "$repo"
  passes_the_gate
}

@test "eligible: the owner matches whatever its case" {
  repo=$(checkout dev/x git@github.com:Bravely/x.git)
  run seat "$repo"
  passes_the_gate
}

@test "eligible: every owner on a list of several passes, and blank lines and comments are ignored" {
  owners '# who may have a seat' '' 'acme' '  bravely  ' ''
  run seat "$(checkout dev/x git@github.com:bravely/x.git)"
  passes_the_gate
  run seat "$(checkout dev/y git@github.com:acme/y.git)"
  passes_the_gate
}

@test "eligible: the allowlist can be moved with PSTACK_SEAT_OWNERS_FILE" {
  rm "$HOME/.config/pstack-seat/eligible-owners"
  printf 'acme\n' >"$HOME/elsewhere"
  repo=$(checkout dev/x git@github.com:acme/x.git)
  run in_sandbox PSTACK_SEAT_OWNERS_FILE="$HOME/elsewhere" "$SUITE_HOME/.local/bin/pstack-seat" \
    gpt-6.2-sol "$repo" "$HOME/brief.md" "$HOME/report.md"
  passes_the_gate
}

@test "not eligible: another owner exits 3 and runs nothing" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  [[ $output == *"not eligible: owner someone-else is not on $HOME/.config/pstack-seat/eligible-owners"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "not eligible: an owner that only starts with a listed one exits 3" {
  repo=$(checkout dev/x git@github.com:bravely-evil/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
}

@test "not eligible: a checkout with no origin exits 3" {
  repo=$(checkout dev/x)
  run seat "$repo"
  [ "$status" -eq 3 ]
  [[ $output == *"not eligible: no origin remote in $repo"* ]] || false
}

@test "not eligible: an origin that is not on GitHub exits 3" {
  repo=$(checkout dev/x git@gitlab.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  [[ $output == *"not eligible: origin is not a GitHub remote: git@gitlab.com:bravely/x.git"* ]] || false
}

@test "not eligible: a token in a remote that is not GitHub's is not echoed" {
  repo=$(checkout dev/x https://tok:s3cret@gitlab.com/bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  [[ $output == *"origin is not a GitHub remote: https://gitlab.com/bravely/x.git"* ]] || false
  [[ $output != *s3cret* ]] || false
}

@test "not eligible: a host that only looks like GitHub exits 3" {
  for url in https://github.com.evil.test/bravely/x https://github.com@evil.test/bravely/x \
             https://evil.test/github.com/bravely/x git@github.com.evil.test:bravely/x.git; do
    repo=$(checkout dev/x "$url")
    run seat "$repo"
    [ "$status" -eq 3 ]
    in_sandbox rm -rf "$repo"
  done
}

@test "not eligible: a plain-http or file remote exits 3" {
  for url in http://github.com/bravely/x.git file:///github.com/bravely/x.git; do
    repo=$(checkout dev/x "$url")
    run seat "$repo"
    [ "$status" -eq 3 ]
    in_sandbox rm -rf "$repo"
  done
}

@test "not eligible: with no allowlist, nobody is" {
  rm "$HOME/.config/pstack-seat/eligible-owners"
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  [[ $output == *"not eligible: no allowlist at $HOME/.config/pstack-seat/eligible-owners"* ]] || false
}

@test "not eligible: an empty allowlist lets nobody in" {
  : >"$HOME/.config/pstack-seat/eligible-owners"
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
}

@test "not eligible: a GIT_DIR in the environment does not lend its repo's origin" {
  good=$(checkout dev/good git@github.com:bravely/good.git)
  bad=$(checkout dev/bad git@github.com:someone-else/bad.git)
  run in_sandbox GIT_DIR="$good/.git" "$SUITE_HOME/.local/bin/pstack-seat" \
    gpt-6.2-sol "$bad" "$HOME/brief.md" "$HOME/report.md"
  [ "$status" -eq 3 ]
  [[ $output == *"owner someone-else is not on"* ]] || false
}

@test "not eligible: a folder inside an eligible checkout is not a checkout of its own" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  mkdir "$repo/sub"
  run seat "$repo/sub"
  [ "$status" -eq 3 ]
  [[ $output == *"not eligible: no origin remote in $repo/sub"* ]] || false
}

@test "jj: a workspace with no .git is eligible by its jj remote" {
  repo=$(jj_workspace dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  passes_the_gate
}

@test "jj: a workspace with another owner exits 3" {
  repo=$(jj_workspace dev/x git@github.com:someone-else/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  [[ $output == *"not eligible: owner someone-else"* ]] || false
}

@test "jj: a workspace with no origin exits 3" {
  repo=$(jj_workspace dev/x)
  run seat "$repo"
  [ "$status" -eq 3 ]
  [[ $output == *"not eligible: no origin remote in $repo"* ]] || false
}

@test "jj: asking does not snapshot the working copy" {
  repo=$(jj_workspace dev/x git@github.com:bravely/x.git)
  before=$(in_sandbox jj -R "$repo" --ignore-working-copy op log --no-graph -T 'id.short()')
  echo late >"$repo/new-file"
  run seat "$repo"
  passes_the_gate
  after=$(in_sandbox jj -R "$repo" --ignore-working-copy op log --no-graph -T 'id.short()')
  [ "$before" = "$after" ]
}

@test "tmp: a worktree under TMPDIR exits 3, however it is reached" {
  mkdir -p "$SANDBOX/tmp/x"
  in_sandbox git -C "$SANDBOX/tmp/x" init -q
  in_sandbox git -C "$SANDBOX/tmp/x" remote add origin git@github.com:bravely/x.git
  run seat "$SANDBOX/tmp/x"
  [ "$status" -eq 3 ]
  [[ $output == *"refusing a worktree under $SANDBOX/tmp"* ]] || false
  ln -s "$SANDBOX/tmp/x" "$HOME/link-to-x"
  run seat "$HOME/link-to-x"
  [ "$status" -eq 3 ]
  [[ $output == *"refusing a worktree under $SANDBOX/tmp"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "tmp: a worktree under /tmp exits 3, even through a link" {
  ln -s /tmp "$HOME/link-to-tmp"
  run seat "$HOME/link-to-tmp"
  [ "$status" -eq 3 ]
  [[ $output == *"refusing a worktree under /private/tmp"* ]] || false
}

@test "tmp: a folder whose name only starts with TMPDIR's is not refused for it" {
  mkdir -p "$SANDBOX/tmp-sibling/x"
  in_sandbox git -C "$SANDBOX/tmp-sibling/x" init -q
  in_sandbox git -C "$SANDBOX/tmp-sibling/x" remote add origin git@github.com:bravely/x.git
  run seat "$SANDBOX/tmp-sibling/x"
  passes_the_gate
}

@test "the allowlist template renders one owner per line from .chezmoidata/outside-seats.toml" {
  chezmoi_config
  run render dot_config/pstack-seat/eligible-owners.tmpl
  [ "$status" -eq 0 ]
  [ "$(grep -v '^#' <<<"$output")" = bravely ]
}

@test "chezmoi deploys the allowlist where the script looks, and it passes a bravely repo" {
  rm "$HOME/.config/pstack-seat/eligible-owners"
  chezmoi_config
  run chezmoi_apply "$HOME/.config/pstack-seat/eligible-owners"
  [ "$status" -eq 0 ]
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  passes_the_gate
  repo=$(checkout dev/y git@github.com:someone-else/y.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
}
