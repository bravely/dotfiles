#!/usr/bin/env bats
#
# Tests for dot_local/bin/executable_pstack-seat, which runs one outside review seat (a
# non-Claude model, through its vendor's own CLI) in a worktree, and only in a repo whose
# origin owner is on the allowlist chezmoi renders into ~/.config/pstack-seat. The script
# runs as chezmoi installs it, with the real git, jj and jq against fixture repos in the
# sandbox (harness.bash).
#
# Usage, the eligibility gate, then a section for each runner.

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

# passes_the_gate WORKTREE: the last call got past the gate, so codex was run in WORKTREE.
passes_the_gate() {
  [[ $(stub codex calls | tail -n 1) == "exec -C $1 "* ]] || false
}

# A call that was refused: no CLI was run and no report was written.
ran_nothing() {
  [ -z "$(stub codex calls)" ]
  [ -z "$(stub agy calls)" ]
  [ ! -e "$HOME/report.md" ]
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

@test "usage: a report path that cannot be written exits 2 before anything runs" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for model in gpt-6.2-sol gemini-4-neon-medium; do
    for bad in "$HOME/nowhere/report.md" "$HOME" ''; do
      run pstack-seat "$model" "$repo" "$HOME/brief.md" "$bad"
      [ "$status" -eq 2 ]
      [[ $output == *"cannot write a report to"* ]] || false
      ran_nothing
    done
  done
}

@test "usage: a report that would replace the brief exits 2 and keeps the brief" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run pstack-seat gpt-6.2-sol "$repo" "$HOME/brief.md" "$HOME/../$(basename "$HOME")/brief.md"
  [ "$status" -eq 2 ]
  [ "$(cat "$HOME/brief.md")" = 'Break this change.' ]
  ran_nothing
}

@test "a seat that never starts leaves no report from an earlier one" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  other=$(checkout dev/y git@github.com:someone-else/y.git)
  for args in "gpt-6.2-sol $other 3" "claude-opus-5-5 $repo 2" "gpt-6.2-sol $HOME/nowhere 2"; do
    read -r model worktree expected <<<"$args"
    echo 'stale findings' >"$HOME/report.md"
    run pstack-seat "$model" "$worktree" "$HOME/brief.md" "$HOME/report.md"
    [ "$status" -eq "$expected" ]
    ran_nothing
  done
  hide codex
  echo 'stale findings' >"$HOME/report.md"
  run seat "$repo"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/report.md" ]
}

@test "eligible: an ssh remote whose owner is on the list passes the gate" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  passes_the_gate "$repo"
}

@test "eligible: an https remote passes" {
  repo=$(checkout dev/x https://github.com/bravely/x.git)
  run seat "$repo"
  passes_the_gate "$repo"
}

@test "eligible: an https remote with a token and no .git suffix passes" {
  repo=$(checkout dev/x https://x-access-token:abc@github.com/bravely/x)
  run seat "$repo"
  passes_the_gate "$repo"
}

@test "eligible: an ssh:// remote with a port passes" {
  repo=$(checkout dev/x ssh://git@github.com:22/bravely/x.git)
  run seat "$repo"
  passes_the_gate "$repo"
}

@test "eligible: the owner matches whatever its case" {
  repo=$(checkout dev/x git@github.com:Bravely/x.git)
  run seat "$repo"
  passes_the_gate "$repo"
}

@test "eligible: every owner on a list of several passes, and blank lines and comments are ignored" {
  owners '# who may have a seat' '' 'acme' '  bravely  ' ''
  run seat "$(checkout dev/x git@github.com:bravely/x.git)"
  passes_the_gate "$HOME/dev/x"
  run seat "$(checkout dev/y git@github.com:acme/y.git)"
  passes_the_gate "$HOME/dev/y"
}

@test "eligible: the allowlist can be moved with PSTACK_SEAT_OWNERS_FILE" {
  rm "$HOME/.config/pstack-seat/eligible-owners"
  printf 'acme\n' >"$HOME/elsewhere"
  repo=$(checkout dev/x git@github.com:acme/x.git)
  run in_sandbox PSTACK_SEAT_OWNERS_FILE="$HOME/elsewhere" "$SUITE_HOME/.local/bin/pstack-seat" \
    gpt-6.2-sol "$repo" "$HOME/brief.md" "$HOME/report.md"
  passes_the_gate "$repo"
}

@test "not eligible: another owner exits 3 and runs nothing" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"not eligible: owner someone-else is not on $HOME/.config/pstack-seat/eligible-owners"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "not eligible: an owner that only starts with a listed one exits 3" {
  repo=$(checkout dev/x git@github.com:bravely-evil/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
}

@test "not eligible: a checkout with no origin exits 3" {
  repo=$(checkout dev/x)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"not eligible: no origin remote in $repo"* ]] || false
}

@test "not eligible: an origin that is not on GitHub exits 3" {
  repo=$(checkout dev/x git@gitlab.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"not eligible: origin is not a GitHub remote: git@gitlab.com:bravely/x.git"* ]] || false
}

@test "not eligible: a token in a remote that is not GitHub's is not echoed" {
  repo=$(checkout dev/x https://tok:s3cret@gitlab.com/bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"origin is not a GitHub remote: https://gitlab.com/bravely/x.git"* ]] || false
  [[ $output != *s3cret* ]] || false
}

@test "not eligible: a host that only looks like GitHub exits 3" {
  for url in https://github.com.evil.test/bravely/x https://github.com@evil.test/bravely/x \
             https://evil.test/github.com/bravely/x git@github.com.evil.test:bravely/x.git; do
    repo=$(checkout dev/x "$url")
    run seat "$repo"
    [ "$status" -eq 3 ]
    ran_nothing
    in_sandbox rm -rf "$repo"
  done
}

@test "not eligible: a plain-http or file remote exits 3" {
  for url in http://github.com/bravely/x.git file:///github.com/bravely/x.git; do
    repo=$(checkout dev/x "$url")
    run seat "$repo"
    [ "$status" -eq 3 ]
    ran_nothing
    in_sandbox rm -rf "$repo"
  done
}

@test "not eligible: with no allowlist, nobody is" {
  rm "$HOME/.config/pstack-seat/eligible-owners"
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"not eligible: no allowlist at $HOME/.config/pstack-seat/eligible-owners"* ]] || false
}

@test "not eligible: an empty allowlist lets nobody in" {
  : >"$HOME/.config/pstack-seat/eligible-owners"
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
}

@test "not eligible: a GIT_DIR in the environment does not lend its repo's origin" {
  good=$(checkout dev/good git@github.com:bravely/good.git)
  bad=$(checkout dev/bad git@github.com:someone-else/bad.git)
  run in_sandbox GIT_DIR="$good/.git" "$SUITE_HOME/.local/bin/pstack-seat" \
    gpt-6.2-sol "$bad" "$HOME/brief.md" "$HOME/report.md"
  [ "$status" -eq 3 ]
  [[ $output == *"owner someone-else is not on"* ]] || false
  ran_nothing
}

@test "not eligible: a folder inside an eligible checkout is not a checkout of its own" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  mkdir "$repo/sub"
  run seat "$repo/sub"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"not eligible: no origin remote in $repo/sub"* ]] || false
}

@test "jj: a workspace with no .git is eligible by its jj remote" {
  repo=$(jj_workspace dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  passes_the_gate "$repo"
}

@test "jj: a workspace with another owner exits 3" {
  repo=$(jj_workspace dev/x git@github.com:someone-else/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"not eligible: owner someone-else"* ]] || false
}

@test "jj: a workspace with no origin exits 3" {
  repo=$(jj_workspace dev/x)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"not eligible: no origin remote in $repo"* ]] || false
}

@test "jj: asking does not snapshot the working copy" {
  repo=$(jj_workspace dev/x git@github.com:bravely/x.git)
  before=$(in_sandbox jj -R "$repo" --ignore-working-copy op log --no-graph -T 'id.short()')
  echo late >"$repo/new-file"
  run seat "$repo"
  passes_the_gate "$repo"
  after=$(in_sandbox jj -R "$repo" --ignore-working-copy op log --no-graph -T 'id.short()')
  [ "$before" = "$after" ]
}

@test "tmp: a worktree under TMPDIR exits 3, however it is reached" {
  mkdir -p "$SANDBOX/tmp/x"
  in_sandbox git -C "$SANDBOX/tmp/x" init -q
  in_sandbox git -C "$SANDBOX/tmp/x" remote add origin git@github.com:bravely/x.git
  run seat "$SANDBOX/tmp/x"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"refusing a worktree under $SANDBOX/tmp"* ]] || false
  ln -s "$SANDBOX/tmp/x" "$HOME/link-to-x"
  run seat "$HOME/link-to-x"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"refusing a worktree under $SANDBOX/tmp"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "tmp: a worktree under /tmp exits 3, even through a link" {
  ln -s /tmp "$HOME/link-to-tmp"
  run seat "$HOME/link-to-tmp"
  [ "$status" -eq 3 ]
  ran_nothing
  [[ $output == *"refusing a worktree under /private/tmp"* ]] || false
}

@test "tmp: a folder whose name only starts with TMPDIR's is not refused for it" {
  mkdir -p "$SANDBOX/tmp-sibling/x"
  in_sandbox git -C "$SANDBOX/tmp-sibling/x" init -q
  in_sandbox git -C "$SANDBOX/tmp-sibling/x" remote add origin git@github.com:bravely/x.git
  run seat "$SANDBOX/tmp-sibling/x"
  passes_the_gate "$SANDBOX/tmp-sibling/x"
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
  passes_the_gate "$repo"
  repo=$(checkout dev/y git@github.com:someone-else/y.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  [ "$(stub codex calls | grep -c .)" -eq 1 ]
}

# gpt seats: codex exec

# codex_paths: what the last codex seat may touch, one `"path"="access"` per line.
codex_paths() {
  stub codex args | sed -n 's/^permissions\.pstack-seat\.filesystem={\(.*\)}$/\1/p' | tr , '\n'
}

@test "gpt: a seat runs codex exec in the worktree on the brief and writes the report" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex answer <<<'The off-by-one is in slug.py.'
  run seat "$repo"
  [ "$status" -eq 0 ]
  [ "$(stub codex args | grep -v '^permissions.pstack-seat.filesystem=')" = "exec
-C
$repo
-m
gpt-6.2-sol
-c
default_permissions=\"pstack-seat\"
-c
-c
permissions.pstack-seat.network.enabled=false
--skip-git-repo-check
-o
$HOME/report.md
-" ]
  [ "$(stub codex sent)" = 'Break this change.' ]
  [ "$(cat "$HOME/report.md")" = 'The off-by-one is in slug.py.' ]
}

# Codex ignores a permission profile when it is also given --sandbox, and its older
# sandbox modes let a command read every file I can.
@test "gpt: a seat may read its worktree and the tools it runs, and nothing else of mine" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 0 ]
  [ "$(codex_paths)" = '":minimal"="read"
":slash_tmp"="deny"
":tmpdir"="write"
":workspace_roots"={"."="write"
".git"="read"}
"/System"="read"
"/Library/Developer"="read"
"/opt/homebrew"="read"
"/usr/local"="read"
"~/.local/bin"="read"
"~/.local/share/mise"="read"
"~/.config/mise"="read"
"~/.config/git"="read"
"~/.gitconfig"="read"
"~/.gitignore"="read"' ]
  [ -z "$(stub codex args | grep -x -e -s -e --sandbox || true)" ]
}

@test "gpt: --read-only closes the worktree to writes, and changes nothing else" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 0 ]
  read_only=$(codex_paths | sed 's/"."="write"/"."="read"/')
  run seat "$repo" --read-only
  [ "$status" -eq 0 ]
  [ "$(codex_paths)" = "$read_only" ]
  [[ $(codex_paths) != *'"."="write"'* ]] || false
}

# A linked worktree's history and index are in the main checkout's .git.
@test "gpt: a linked worktree's seat may read the .git behind it, whatever its path" {
  main=$(checkout 'dev/a b"c' git@github.com:bravely/x.git)
  in_sandbox git -C "$main" -c user.name=T -c user.email=t@dotfiles.test commit -q --allow-empty -m first
  in_sandbox git -C "$main" worktree add -q "$HOME/dev/linked"
  run seat "$HOME/dev/linked"
  [ "$status" -eq 0 ]
  [ "$(codex_paths | tail -n 1)" = "\"$HOME/dev/a b\\\"c/.git\"=\"read\"" ]
}

@test "gpt: a jj workspace with no .git is a fine place for a seat" {
  repo=$(jj_workspace dev/j https://github.com/bravely/j)
  run seat "$repo"
  [ "$status" -eq 0 ]
  [ "$(codex_paths | tail -n 1)" = '"~/.gitignore"="read"' ]
}

@test "gpt: --read-only may come before the other arguments" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run pstack-seat --read-only gpt-6.2-sol "$repo" "$HOME/brief.md" "$HOME/report.md"
  [ "$status" -eq 0 ]
  [[ $(codex_paths) == *'"."="read"'* ]] || false
}

@test "gpt: a seat's temp folder is its own, and /tmp is closed to it" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 0 ]
  [[ $(codex_paths) == *'":slash_tmp"="deny"'* ]] || false
  { read -r first; read -r prefix; read -r writable; } <<<"$(stub codex temp)"
  [[ $first == "$SANDBOX/tmp/"* ]] || false
  [[ $prefix == "$first/"* ]] || false
  [ "$writable" = writable ]
  run seat "$repo"
  [ "$(stub codex temp | head -n 1)" != "$first" ]
  [ -z "$(ls -A "$SANDBOX/tmp")" ]
}

@test "gpt: the model is passed through as given" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run pstack-seat gpt-5.5-high "$repo" "$HOME/brief.md" "$HOME/report.md"
  [ "$status" -eq 0 ]
  [[ $(stub codex calls) == *" -m gpt-5.5-high "* ]] || false
}

@test "gpt: the worktree is given to codex by its real path" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  ln -s "$repo" "$HOME/link-to-x"
  run seat "$HOME/link-to-x"
  [ "$status" -eq 0 ]
  [[ $(stub codex calls) == "exec -C $repo "* ]] || false
}

@test "gpt: the seat's own stdout stays empty, and what codex prints goes to stderr" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex answer <<<'Found it.'
  run --separate-stderr seat "$repo"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ $stderr == *"Found it."* ]] || false
}

@test "gpt: a failing codex fails the seat with 1, whatever codex exited with" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex fail exec 3 'codex: something broke'
  run seat "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"codex: something broke"* ]] || false
  [[ $output == *"codex exec failed (exit 3)"* ]] || false
}

@test "gpt: a codex that exits 0 without a report fails the seat" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex writes-nothing
  run seat "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"codex exec wrote no report to $HOME/report.md"* ]] || false
}

@test "gpt: a report left by an earlier seat is not left standing when this one fails" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  echo 'stale findings' >"$HOME/report.md"
  stub codex fail exec 1 'codex: boom'
  run seat "$repo"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/report.md" ]
}

@test "gpt: with no codex installed the seat fails with 1 and says so" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  hide codex
  run seat "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"codex is not installed"* ]] || false
}

@test "gpt: the seat does not run for a repo that is not eligible" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  run seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
}

@test "a model that is neither gpt-* nor gemini-* is an unknown family: exit 2, and nothing runs, eligible repo or not" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run pstack-seat claude-opus-5-5 "$repo" "$HOME/brief.md" "$HOME/report.md"
  [ "$status" -eq 2 ]
  [[ $output == *"unknown model family: claude-opus-5-5"* ]] || false
  repo=$(checkout dev/y git@github.com:someone-else/y.git)
  run pstack-seat claude-opus-5-5 "$repo" "$HOME/brief.md" "$HOME/report.md"
  [ "$status" -eq 2 ]
  ran_nothing
}

# gemini seats: agy -p

# gemini_seat WORKTREE [ARGS...]: one gemini seat on WORKTREE, briefed by ~/brief.md.
gemini_seat() {
  pstack-seat gemini-4-neon-medium "$1" "$HOME/brief.md" "$HOME/report.md" "${@:2}"
}

@test "gemini: a seat runs agy -p in the worktree, sandboxed, and writes the final response as the report" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy answer <<<'The off-by-one is in slug.py.'
  run gemini_seat "$repo"
  [ "$status" -eq 0 ]
  [ "$(stub agy args)" = "-p
Break this change.
--model
gemini-4-neon-medium
--sandbox
--settings
{\"enableTerminalSandbox\":true,\"toolPermission\":\"proceed-in-sandbox\",\"permissions\":{\"allow\":[\"read_file($repo)\"]}}
--output-format
stream-json" ]
  [ "$(stub agy cwd)" = "$repo" ]
  [ "$(cat "$HOME/report.md")" = 'The off-by-one is in slug.py.' ]
}

@test "gemini: --read-only denies writes to the worktree, for agy's tools and its sandboxed shell, and nothing else changes" {
  repo=$(checkout 'dev/a b"c' git@github.com:bravely/x.git)
  run gemini_seat "$repo" --read-only
  [ "$status" -eq 0 ]
  [ "$(stub agy settings | jq -r '.permissions.deny | join("|")')" = "write_file($repo)" ]
  [ "$(stub agy settings | jq -c 'del(.permissions)')" = '{"enableTerminalSandbox":true,"toolPermission":"proceed-in-sandbox"}' ]
  [ "$(stub agy args | head -n 6)" = "$(printf '%s\n' -p 'Break this change.' --model gemini-4-neon-medium --sandbox --settings)" ]
  [ -z "$(stub agy args | grep -x -e --mode || true)" ]
}

# agy asks before it reads a .git, and print mode ends the whole run on a question.
@test "gemini: the seat may read all of its worktree, .git included, read-only or not" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run gemini_seat "$repo"
  [ "$status" -eq 0 ]
  [ "$(stub agy settings | jq -c .permissions)" = "{\"allow\":[\"read_file($repo)\"]}" ]
  run gemini_seat "$repo" --read-only
  [ "$status" -eq 0 ]
  [ "$(stub agy settings | jq -c .permissions.allow)" = "[\"read_file($repo)\"]" ]
}

# A linked worktree's history and index are in the main checkout's .git.
@test "gemini: a linked worktree's seat may read the .git behind it, and still not write there" {
  main=$(checkout dev/x git@github.com:bravely/x.git)
  in_sandbox git -C "$main" -c user.name=T -c user.email=t@dotfiles.test commit -q --allow-empty -m first
  in_sandbox git -C "$main" worktree add -q "$HOME/dev/linked"
  run gemini_seat "$HOME/dev/linked" --read-only
  [ "$status" -eq 0 ]
  [ "$(stub agy settings | jq -r '.permissions.allow[]')" = "read_file($HOME/dev/linked)
read_file($main/.git)" ]
  [ "$(stub agy settings | jq -r '.permissions.deny[]')" = "write_file($HOME/dev/linked)" ]
}

@test "gemini: a seat agy ended because it could not ask permission says which action it was" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy denied <<<write_file
  run gemini_seat "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"agy stopped at an action it may not take: write_file"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "gemini: nothing is auto-approved outside the sandbox" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run gemini_seat "$repo"
  [ "$status" -eq 0 ]
  [[ $(stub agy args) != *dangerously* ]] || false
  [[ $(stub agy args) != *always-proceed* ]] || false
}

# agy_hook PSTACK_SEAT ARGS-JSON: the decision the deployed hook gives agy on a command.
agy_hook() {
  local command
  command=$(jq -r '.[].PreToolUse[] | select(.matcher == "run_command") | .hooks[].command' \
    "$HOME/.gemini/config/hooks.json")
  jq -cn --argjson args "$2" '{toolCall: {name: "run_command", args: $args}}' |
    in_sandbox PSTACK_SEAT="$1" sh -c "$command" | jq -r .decision
}

@test "gemini: a seat may not run a command outside the sandbox, and my own agy still may" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run gemini_seat "$repo"
  [ "$status" -eq 0 ]
  seat=$(stub agy env | sed -n 's/^PSTACK_SEAT=//p')
  [ "$(agy_hook "$seat" '{"CommandLine":"curl x","BypassSandbox":true}')" = deny ]
  [ "$(agy_hook "$seat" '{"CommandLine":"ls","BypassSandbox":false}')" = allow ]
  [ "$(agy_hook "$seat" '{"CommandLine":"ls"}')" = allow ]
  [ "$(agy_hook '' '{"CommandLine":"curl x","BypassSandbox":true}')" = allow ]
}

@test "gemini: without the hook that keeps it sandboxed, a seat does not start" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  echo '{}' >"$HOME/.gemini/config/hooks.json"
  run gemini_seat "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"run: chezmoi apply"* ]] || false
  ran_nothing
  rm "$HOME/.gemini/config/hooks.json"
  run gemini_seat "$repo"
  [ "$status" -eq 1 ]
  ran_nothing
}

@test "gemini: a multi-line brief with quotes and a leading dash reaches agy as -p's value, whole" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  printf -- '- find bugs in "slug.py"\nand $HOME `x` stay literal\n\nlast line' >"$HOME/brief.md"
  run gemini_seat "$repo"
  [ "$status" -eq 0 ]
  [ "$(stub agy prompt)" = "$(cat "$HOME/brief.md")" ]
}

@test "gemini: the seat runs in the worktree's real path" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  ln -s "$repo" "$HOME/link-to-x"
  run gemini_seat "$HOME/link-to-x"
  [ "$status" -eq 0 ]
  [ "$(stub agy cwd)" = "$repo" ]
}

@test "gemini: a relative brief is the caller's file, not the worktree's" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  echo 'A different file that shares the name.' >"$repo/brief.md"
  cd "$HOME"
  run pstack-seat gemini-4-neon-medium "$repo" brief.md report.md
  [ "$status" -eq 0 ]
  [ "$(stub agy prompt)" = 'Break this change.' ]
  [ "$(cat "$HOME/report.md")" = 'Gemini found nothing.' ]
}

@test "gemini: a report is the last result event, and a line that is not JSON is ignored" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy noisy
  stub agy answer <<<$'Line one.\nLine two.'
  run gemini_seat "$repo"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/report.md")" = $'Line one.\nLine two.' ]
}

@test "gemini: the seat's own stdout stays empty: the stream agy prints is read, not passed on" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run --separate-stderr gemini_seat "$repo"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "gemini: an agy that fails fails the seat with 1, and says why" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy error <<<'invalid model selection: model nope is not recognized'
  run gemini_seat "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"agy failed (exit 1): invalid model selection: model nope is not recognized"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "gemini: an empty response fails the seat" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy empty
  run gemini_seat "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"agy sent no response"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "gemini: a report left by an earlier seat is not left standing when this one fails" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  echo 'stale findings' >"$HOME/report.md"
  stub agy error <<<'boom'
  run gemini_seat "$repo"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/report.md" ]
}

@test "gemini: with no agy installed the seat fails with 1 and says so" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  hide agy
  run gemini_seat "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"agy is not installed"* ]] || false
}

@test "gemini: the seat does not run for a repo that is not eligible" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  run gemini_seat "$repo"
  [ "$status" -eq 3 ]
  ran_nothing
}

@test "gemini: a jj workspace with no .git is a fine place for a seat" {
  repo=$(jj_workspace dev/x git@github.com:bravely/x.git)
  run gemini_seat "$repo"
  [ "$status" -eq 0 ]
  [ "$(stub agy cwd)" = "$repo" ]
}

# Failures that mean something: a usage limit (4) and a CLI that is not signed in (5).
#
# The text each test feeds the stubs is the text the CLIs print, from their own sources:
#   codex  openai/codex codex-rs/protocol/src/error.rs (the usage-limit messages),
#          codex-rs/exec/src/lib.rs ("Not logged in. Run `codex login` or set
#          CODEX_API_KEY."), codex-rs/login/src/auth/manager.rs (the refresh-token
#          messages), and a run of codex 0.174.0 with an empty CODEX_HOME (the 401
#          lines, which that release prints instead of "Not logged in").
#   agy    1.5.25: `agy changelog`, the strings in its binary, and a run with an empty
#          HOME (the result event's "authentication failed or timed out").

@test "codex: a usage limit exits 4 and says what codex said" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex error <<'EOF'
OpenAI Codex v0.174.0
--------
user
Break this change.

ERROR: You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro), visit https://chatgpt.com/settings/usage to purchase more credits or try again at Dec 8th, 2026 9:15 AM.
EOF
  run seat "$repo"
  [ "$status" -eq 4 ]
  [[ $output == *"codex usage limit hit: ERROR: You’ve hit your usage limit. Upgrade to Pro"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "codex: every other way the plan or key is out of quota exits 4" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for message in \
    'ERROR: You’ve hit your usage limit for GPT-6.2-Sol. Switch to another model now, or try again later.' \
    'ERROR: You’ve hit your usage limit. To get more access now, send a request to your admin or try again later.' \
    'ERROR: Your workspace is out of credits. Add credits to continue.' \
    'ERROR: You hit your spend cap set in your workspace. Increase your spend cap to continue.' \
    'ERROR: Quota exceeded. Check your plan and billing details.' \
    'ERROR: Your API key has reached its spend limit.' \
    'ERROR: To use Codex with your ChatGPT plan, upgrade to Plus: https://chatgpt.com/explore/plus.'; do
    stub codex error <<<"$message"
    run seat "$repo"
    [ "$status" -eq 4 ]
  done
}

@test "codex: not logged in exits 5 and names codex login" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex error <<<'Error: Not logged in. Run `codex login` or set CODEX_API_KEY.'
  run seat "$repo"
  [ "$status" -eq 5 ]
  [[ $output == *"codex is not signed in; run: codex login"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "codex: the 401 codex 0.174.0 prints when it has no login exits 5" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex error <<'EOF'
2026-12-06T17:33:24.353303Z ERROR codex_api::endpoint::responses_websocket: failed to connect to Responses WebSocket stage=Unknown
warning: Falling back from WebSockets to HTTPS transport. unexpected status 401 Unauthorized: Missing bearer or basic authentication in header, url: wss://api.openai.com/v1/responses, cf-ray: a65d09132a2275f8-SEA
ERROR: Reconnecting... 5/5
ERROR: unexpected status 401 Unauthorized: Missing bearer or basic authentication in header, url: https://api.openai.com/v1/responses, cf-ray: a65d09450da4ec13-SEA, request id: req_f4114dd328f1485e916921131f3dd548
EOF
  run seat "$repo"
  [ "$status" -eq 5 ]
  [[ $output == *"run: codex login"* ]] || false
}

@test "codex: a login that can no longer refresh exits 5" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex error <<<'ERROR: Your access token could not be refreshed because your refresh token was revoked. Please log out and sign in again.'
  run seat "$repo"
  [ "$status" -eq 5 ]
}

@test "codex: any failure leaves no report behind, not even the empty file codex writes first" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex error <<<'ERROR: stream disconnected before completion'
  run seat "$repo"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/report.md" ]
}

@test "codex: a failure that only quotes those words exits 1" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex error <<'EOF'
the diff adds: "You’ve hit your usage limit" and "Not logged in"
ERROR: stream disconnected before completion
EOF
  run seat "$repo"
  [ "$status" -eq 1 ]
}

@test "codex: a failure is what codex said last, not an error its commands printed" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for quoted in \
    'E   AssertionError: Error: 401 Unauthorized from the fixture API' \
    '  console.error: Quota exceeded for tenant acme' \
    '575:ERROR: You’ve hit your usage limit.' \
    'ERROR: Quota exceeded. Check your plan and billing details.' \
    'Error: Not logged in. Run `codex login` or set CODEX_API_KEY.'; do
    stub codex error <<<"$quoted
ERROR: stream disconnected before completion"
    run seat "$repo"
    [ "$status" -eq 1 ]
  done
}

@test "codex: a seat that worked is not a failure for what its transcript quotes" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex answer <<<'ERROR: You’ve hit your usage limit is the string this diff adds.'
  run seat "$repo"
  [ "$status" -eq 0 ]
}

@test "codex: its output still reaches stderr when the seat fails for a known reason" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex error <<<'ERROR: Quota exceeded. Check your plan and billing details.'
  run --separate-stderr seat "$repo"
  [ "$status" -eq 4 ]
  [ -z "$output" ]
  [[ $stderr == *"ERROR: Quota exceeded. Check your plan and billing details."* ]] || false
}

@test "codex: the log the seat keeps for itself is not left in TMPDIR, worked or not" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat "$repo"
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$SANDBOX/tmp")" ]
  stub codex error <<<'ERROR: Quota exceeded. Check your plan and billing details.'
  run seat "$repo"
  [ "$status" -eq 4 ]
  [ -z "$(ls -A "$SANDBOX/tmp")" ]
}

@test "agy: a usage limit exits 4 and says what agy said" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy error <<<'5-hour usage limit reached'
  run gemini_seat "$repo"
  [ "$status" -eq 4 ]
  [[ $output == *"agy usage limit hit: 5-hour usage limit reached"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "agy: every other way the account is out of quota exits 4" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for message in \
    'Usage limit reached' \
    '5-hour third-party usage limit reached' \
    'You have exhausted your quota on this model.' \
    "Your organization's prepaid balance is insufficient. Contact your administrator to add funds." \
    'rpc error: code = RESOURCE_EXHAUSTED desc = quota exceeded'; do
    stub agy error <<<"$message"
    run gemini_seat "$repo"
    [ "$status" -eq 4 ]
  done
}

@test "agy: not signed in exits 5 and names agy" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy error <<<'authentication failed or timed out'
  run gemini_seat "$repo"
  [ "$status" -eq 5 ]
  [[ $output == *"agy is not signed in; run: agy"* ]] || false
  [ ! -e "$HOME/report.md" ]
}

@test "agy: the other ways it says it is signed out exit 5" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for message in \
    'Authentication required. Please visit the URL to log in' \
    'authentication expired; please sign in again' \
    'Please sign in to view available models. Launch the CLI without arguments to sign in.'; do
    stub agy error <<<"$message"
    run gemini_seat "$repo"
    [ "$status" -eq 5 ]
  done
}

@test "agy: any other failure still exits 1, with no report" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy error <<<'invalid model selection (--model "nope" --effort ""): model nope is not recognized'
  run gemini_seat "$repo"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/report.md" ]
}

@test "agy: a seat that worked is not a failure for what its answer quotes" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy answer <<<'The diff adds "5-hour usage limit reached" and "Please sign in".'
  run gemini_seat "$repo"
  [ "$status" -eq 0 ]
}

# With an API key in its environment and no login, codex bills the key.
@test "a seat runs on my subscription and its own shell: no API key or BASH_ENV reaches it" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for model in gpt-6.2-sol gemini-4-neon-medium; do
    run in_sandbox OPENAI_API_KEY=sk-1 CODEX_API_KEY=sk-2 BASH_ENV=/dev/null \
      "$SUITE_HOME/.local/bin/pstack-seat" "$model" "$repo" "$HOME/brief.md" "$HOME/report.md"
    [ "$status" -eq 0 ]
  done
  for cli in codex agy; do
    [ -n "$(stub "$cli" env)" ]
    [ -z "$(stub "$cli" env | grep -E '^(OPENAI_API_KEY|CODEX_API_KEY|BASH_ENV)=')" ]
  done
}

# stopping: a caller that gives up on a seat sends pstack-seat a signal

# stopped_seat MODEL SIGNAL: starts a seat whose CLI hangs, sends pstack-seat SIGNAL once
# the CLI is running, and prints the exit status.
stopped_seat() {
  in_sandbox bash -c '
    "$1" "$2" "$3" "$HOME/brief.md" "$HOME/report.md" 2>/dev/null &
    until [ -s "$5" ]; do /bin/sleep 0.05; done
    kill -s "$4" $!
    wait $!
    echo $?' _ "$SUITE_HOME/.local/bin/pstack-seat" "$1" "$repo" "$2" "$3"
}

@test "stopping a seat stops its CLI and what the CLI was running, and leaves no report" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for cli in codex agy; do
    case $cli in codex) model=gpt-6.2-sol ;; agy) model=gemini-4-neon-medium ;; esac
    stub "$cli" hang
    for signal in TERM HUP; do
      case $signal in TERM) expected=143 ;; HUP) expected=129 ;; esac
      rm -f "$STUB_STATE/$cli/pids"
      run stopped_seat "$model" "$signal" "$STUB_STATE/$cli/pids"
      [ "$output" = "$expected" ]
      for pid in $(stub "$cli" pids); do
        run ! kill -0 "$pid"
      done
      [ ! -e "$HOME/report.md" ]
      [ -z "$(ls -A "$SANDBOX/tmp")" ]
    done
  done
}
