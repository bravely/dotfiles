#!/usr/bin/env bats
#
# Tests for claude-worktree-create, the WorktreeCreate hook that makes a Claude Code
# worktree session's worktree a jj workspace. Each test feeds the hook the JSON Claude
# Code sends and reads what it printed, plus what jj, git and the disk show afterwards.
# The hook runs as chezmoi installs it, over the real jjw-cmd, jj and git, in
# repositories built under the test's fake HOME.

bats_require_minimum_version 1.5.0
load harness

setup() {
  sandbox_init
  # jj will not make commits without an identity.
  in_sandbox jj config set --user user.name "Test User"
  in_sandbox jj config set --user user.email test@dotfiles.test
}

# The hook takes no arguments, only the JSON on stdin.
claude-worktree-create() { in_sandbox "$SUITE_HOME/.local/bin/claude-worktree-create"; }

# create_input NAME CWD: what Claude Code writes to the hook's stdin.
create_input() {
  jq -nc --arg name "$1" --arg cwd "$2" \
    '{session_id: "9f0b", transcript_path: "", cwd: $cwd, hook_event_name: "WorktreeCreate", name: $name}'
}

# git_repo_with_trunk NAME: ~/dev/NAME, a git repository, no jj, whose remote "origin" has
# main at the first of two commits. Sets TRUNK_COMMIT to that commit and HEAD_COMMIT to the
# second, which is checked out.
git_repo_with_trunk() {
  local repo=$HOME/dev/$1
  mkdir -p "$repo" "$HOME/origin"
  in_sandbox git init -q --bare "$HOME/origin/$1.git" || return 1
  in_sandbox git -C "$repo" init -q || return 1
  in_sandbox git -C "$repo" commit -q --allow-empty -m trunk || return 1
  in_sandbox git -C "$repo" remote add origin "$HOME/origin/$1.git" || return 1
  in_sandbox git -C "$repo" push -q origin main || return 1
  TRUNK_COMMIT=$(in_sandbox git -C "$repo" rev-parse HEAD) || return 1
  in_sandbox git -C "$repo" commit -q --allow-empty -m local || return 1
  HEAD_COMMIT=$(in_sandbox git -C "$repo" rev-parse HEAD) || return 1
}

# colocate NAME: has jj take over the git repository ~/dev/NAME.
colocate() {
  (cd "$HOME/dev/$1" && in_sandbox jj git init --colocate) || return 1
}

# The last line of the output of the last `run`.
last_line() {
  printf '%s\n' "${lines[$((${#lines[@]} - 1))]}"
}

# The commit ids of the parents of the working copy of the workspace in the directory $1, sorted.
parent_commits() {
  (cd "$1" && in_sandbox jj log --no-graph -r '@-' -T 'commit_id ++ "\n"' | sort)
}

# The names of the workspaces of the jj repository in the directory $1, sorted.
workspace_names() {
  (cd "$1" && in_sandbox jj workspace list -T 'name ++ "\n"' | sort)
}

# The folders that git lists as worktrees of the repository in the directory $1, sorted.
git_worktrees() {
  in_sandbox git -C "$1" worktree list --porcelain | sed -n 's/^worktree //p' | sort
}

# deno_shim REFUSED_UNDER: a deno in mise's shims folder that fails, as mise does in a folder
# whose mise.toml it doesn't trust, when it runs anywhere under REFUSED_UNDER (everywhere for
# "", as when mise has no deno), and elsewhere runs the real deno.
deno_shim() {
  mkdir -p "$HOME/.local/share/mise/shims"
  cat >"$HOME/.local/share/mise/shims/deno" <<SHIM
#!/bin/sh
case "\$(pwd -P)/" in
  "$1"/*) echo "mise ERROR Config files in \$(pwd -P) are not trusted." >&2; exit 1 ;;
esac
exec "$SUITE_TOOLS/deno" "\$@"
SHIM
  chmod +x "$HOME/.local/share/mise/shims/deno"
}

# start_sessions_at_once REPO N: N hooks at the same moment, for sessions agent-1 to agent-N in
# ~/dev/REPO, as Claude Code starts them for subagents run in parallel. Fails, showing what each
# failed one said, unless every hook exited 0 and printed its own session's path, and the repo
# then has exactly those workspaces, each a git worktree whose git works.
start_sessions_at_once() {
  local repo=$1 count=$2 i expected_names=default expected_worktrees=$HOME/dev/$1
  for i in $(seq 1 "$count"); do
    {
      if claude-worktree-create <<<"$(create_input "agent-$i" "$HOME/dev/$repo")" \
        >"$SANDBOX/agent-$i.out" 2>"$SANDBOX/agent-$i.err"; then
        echo 0 >"$SANDBOX/agent-$i.status"
      else
        echo $? >"$SANDBOX/agent-$i.status"
      fi
    } &
  done
  wait
  for i in $(seq 1 "$count"); do
    if [ "$(cat "$SANDBOX/agent-$i.status")" != 0 ] ||
      [ "$(cat "$SANDBOX/agent-$i.out")" != "$HOME/jj-workspaces/$repo-agent-$i" ]; then
      echo "agent-$i exited $(cat "$SANDBOX/agent-$i.status"), printed '$(cat "$SANDBOX/agent-$i.out")':" >&2
      cat "$SANDBOX/agent-$i.err" >&2
      return 1
    fi
    in_sandbox git -C "$HOME/jj-workspaces/$repo-agent-$i" rev-parse --git-dir >/dev/null || return 1
    expected_names+=$'\n'"$repo-agent-$i"
    expected_worktrees+=$'\n'"$HOME/jj-workspaces/$repo-agent-$i"
  done
  [ "$(workspace_names "$HOME/dev/$repo")" = "$(sort <<<"$expected_names")" ] || return 1
  [ "$(git_worktrees "$HOME/dev/$repo")" = "$(sort <<<"$expected_worktrees")" ] || return 1
}

@test "makes a jj workspace on trunk() and prints its path as the last line" {
  git_repo_with_trunk shop
  colocate shop
  run --separate-stderr claude-worktree-create <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "$HOME/jj-workspaces/shop-readme-notes-d018f2" ]
  [ -d "$HOME/jj-workspaces/shop-readme-notes-d018f2/.jj" ]
  [ "$(parent_commits "$HOME/jj-workspaces/shop-readme-notes-d018f2")" = "$TRUNK_COMMIT" ]
}

@test "prints nothing but the path on stdout, and jj's report on stderr" {
  git_repo_with_trunk shop
  colocate shop
  run --separate-stderr claude-worktree-create <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$output" = "$HOME/jj-workspaces/shop-readme-notes-d018f2" ]
  [[ $stderr == *"readme-notes-d018f2"* ]] || false
}

@test "colocates a repository that is git only, and puts the workspace on its trunk()" {
  git_repo_with_trunk shop
  run --separate-stderr claude-worktree-create <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ -d "$HOME/dev/shop/.jj" ]
  [ -d "$HOME/dev/shop/.git" ]
  [ "$(parent_commits "$HOME/jj-workspaces/shop-readme-notes-d018f2")" = "$TRUNK_COMMIT" ]
}

@test "with no remote default bookmark, the workspace starts from the commit the checkout is on" {
  git_repo_with_trunk shop
  in_sandbox git -C "$HOME/dev/shop" remote remove origin
  colocate shop
  run --separate-stderr claude-worktree-create <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "$(parent_commits "$HOME/jj-workspaces/shop-readme-notes-d018f2")" = "$HEAD_COMMIT" ]
}

@test "the same fallback holds for a git-only repository that has no remote at all" {
  git_repo_with_trunk shop
  in_sandbox git -C "$HOME/dev/shop" remote remove origin
  run --separate-stderr claude-worktree-create <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ -d "$HOME/dev/shop/.jj" ]
  [ "$(parent_commits "$HOME/jj-workspaces/shop-readme-notes-d018f2")" = "$HEAD_COMMIT" ]
}

@test "the same name again prints the workspace the first start made, edits and all, so Claude Code resumes it there" {
  git_repo_with_trunk shop
  run --separate-stderr claude-worktree-create <<<"$(create_input fix-bug "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  echo unsaved >"$HOME/jj-workspaces/shop-fix-bug/draft.txt"
  run --separate-stderr claude-worktree-create <<<"$(create_input fix-bug "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-fix-bug" ]
  [ "$(cat "$HOME/jj-workspaces/shop-fix-bug/draft.txt")" = unsaved ]
  [ "$(workspace_names "$HOME/dev/shop")" = "default
shop-fix-bug" ]
}

@test "a name whose path another repo's workspace or a stray folder holds starts in the first free -2, -3" {
  # Two repos whose folders share a name get workspaces at the same paths.
  mkdir -p "$HOME/dev/work" "$HOME/dev/oss"
  git_repo_with_trunk work/api
  git_repo_with_trunk oss/api
  mkdir -p "$HOME/jj-workspaces/api-review-2"
  run --separate-stderr claude-worktree-create <<<"$(create_input review "$HOME/dev/work/api")"
  [ "$output" = "$HOME/jj-workspaces/api-review" ]
  run --separate-stderr claude-worktree-create <<<"$(create_input review "$HOME/dev/oss/api")"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/api-review-3" ]
  [ "$(workspace_names "$HOME/dev/oss/api")" = "api-review-3
default" ]
  [ -z "$(ls -A "$HOME/jj-workspaces/api-review-2")" ]
}

@test "a name with / between segments, as Claude Code allows, gets a workspace with + in place of each /" {
  git_repo_with_trunk shop
  long=$(printf 'seg%02d/' $(seq 1 10))tail
  [ "${#long}" -eq 64 ]
  for name in feat/login fix/v2.1_retry-x/part "$long"; do
    run --separate-stderr claude-worktree-create <<<"$(create_input "$name" "$HOME/dev/shop")"
    [ "$status" -eq 0 ]
    [ "$output" = "$HOME/jj-workspaces/shop-${name//\//+}" ]
    [ -d "$HOME/jj-workspaces/shop-${name//\//+}/.jj" ]
  done
  [ "$(workspace_names "$HOME/dev/shop")" = "$(printf '%s\n' default shop-feat+login shop-fix+v2.1_retry-x+part "shop-${long//\//+}" | sort)" ]
}

@test "a name that starts with a dash is a name, not an option" {
  git_repo_with_trunk shop
  for name in -wip --draft -r; do
    run --separate-stderr claude-worktree-create <<<"$(create_input "$name" "$HOME/dev/shop")"
    [ "$status" -eq 0 ]
    [ "$output" = "$HOME/jj-workspaces/shop-$name" ]
  done
  [ "$(workspace_names "$HOME/dev/shop")" = "$(printf '%s\n' default shop--wip shop---draft shop--r | sort)" ]
}

@test "a session started in a linked git worktree of a git-only repo colocates and uses the main checkout's repo" {
  git_repo_with_trunk shop
  for linked in "$HOME/dev/shop/.claude/worktrees/old" "$HOME/dev/shop-feature"; do
    in_sandbox git -C "$HOME/dev/shop" worktree add -q -b "${linked##*/}" "$linked"
  done
  run --separate-stderr claude-worktree-create <<<"$(create_input agent-a1 "$HOME/dev/shop/.claude/worktrees/old")"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-agent-a1" ]
  run --separate-stderr claude-worktree-create <<<"$(create_input agent-b2 "$HOME/dev/shop-feature")"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-agent-b2" ]
  [ -d "$HOME/dev/shop/.jj/repo" ]
  [ ! -e "$HOME/dev/shop/.claude/worktrees/old/.jj" ]
  [ ! -e "$HOME/dev/shop-feature/.jj" ]
  [ "$(workspace_names "$HOME/dev/shop")" = "default
shop-agent-a1
shop-agent-b2" ]
}

@test "sessions started at once in a git-only repo all start, in their own workspaces, round after round" {
  for round in 1 2 3; do
    git_repo_with_trunk "shop$round"
    start_sessions_at_once "shop$round" 6
  done
}

@test "sessions started at once in a colocated repo all start, in their own workspaces, round after round" {
  for round in 1 2 3; do
    git_repo_with_trunk "shop$round"
    colocate "shop$round"
    start_sessions_at_once "shop$round" 8
  done
}

@test "fails with a message, and makes nothing, when the input lacks a name or a cwd or is not JSON" {
  git_repo_with_trunk shop
  for input in \
    "$(create_input "" "$HOME/dev/shop")" \
    "$(create_input readme-notes-d018f2 "")" \
    '{"hook_event_name": "WorktreeCreate"}' \
    'not json'; do
    run --separate-stderr claude-worktree-create <<<"$input"
    [ "$status" -ne 0 ]
    [ -z "$output" ]
    [[ $stderr == *"claude-worktree-create: the hook input has no name or cwd"* ]] || false
    [ ! -e "$HOME/jj-workspaces" ]
  done
}

@test "finds jjw-cmd in ~/.local/bin and runs the deno behind mise's shims when PATH names neither" {
  git_repo_with_trunk shop
  hide deno
  # A shim that leaves a mark, as a mise shim would run the mise-managed deno.
  mkdir -p "$HOME/.local/share/mise/shims"
  printf '#!/bin/sh\n: >"$HOME/shim-used"\nexec %s "$@"\n' "$SUITE_TOOLS/deno" >"$HOME/.local/share/mise/shims/deno"
  chmod +x "$HOME/.local/share/mise/shims/deno"
  run in_sandbox PATH="$SANDBOX/path" jjw-cmd ls
  [ "$status" -ne 0 ]
  run --separate-stderr in_sandbox PATH="$SANDBOX/path" "$SUITE_HOME/.local/bin/claude-worktree-create" \
    <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-readme-notes-d018f2" ]
  [ -e "$HOME/shim-used" ]
}

@test "starts a session in a repo whose mise.toml mise doesn't trust, with the deno mise gives HOME" {
  git_repo_with_trunk shop
  printf '[env]\nMIX_ENV = "dev"\n' >"$HOME/dev/shop/mise.toml"
  deno_shim "$HOME/dev"
  hide deno
  run --separate-stderr in_sandbox PATH="$SANDBOX/path" "$SUITE_HOME/.local/bin/claude-worktree-create" \
    <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-readme-notes-d018f2" ]
}

@test "with a mise that has no deno, starts the session with the deno on PATH" {
  git_repo_with_trunk shop
  deno_shim ""
  run --separate-stderr claude-worktree-create <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-readme-notes-d018f2" ]
}

@test "is the WorktreeCreate command hook in the settings.json chezmoi installs, run the way Claude Code runs it" {
  git_repo_with_trunk shop
  chezmoi_config
  chezmoi_apply "$HOME/.claude/settings.json"
  command=$(jq -er '.hooks.WorktreeCreate[0].hooks[0] | select(.type == "command") | .command' "$HOME/.claude/settings.json")
  run --separate-stderr in_sandbox sh -c "$command" <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-readme-notes-d018f2" ]
}
