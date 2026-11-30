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

claude-worktree-create() { in_sandbox "$SUITE_HOME/.local/bin/claude-worktree-create" "$@"; }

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

@test "is the WorktreeCreate command hook in the settings.json chezmoi installs, run the way Claude Code runs it" {
  git_repo_with_trunk shop
  chezmoi_config
  chezmoi_apply "$HOME/.claude/settings.json"
  command=$(jq -er '.hooks.WorktreeCreate[0].hooks[0] | select(.type == "command") | .command' "$HOME/.claude/settings.json")
  run --separate-stderr in_sandbox sh -c "$command" <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-readme-notes-d018f2" ]
}
