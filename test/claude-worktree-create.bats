#!/usr/bin/env bats
#
# Tests for claude-worktree-create, the WorktreeCreate hook that makes a Claude Code
# worktree session's worktree a jj workspace. Each test feeds the hook the JSON Claude
# Code sends and reads what it printed, plus what jj, git and the disk show afterwards.
# The hook runs as chezmoi installs it, over the real jjw-cmd, jj and git, in
# repositories built under the test's fake HOME.
#
# Where the workspace goes, what it is based on, and what the hook refuses. The helpers are in claude-worktree-create.bash.

bats_require_minimum_version 1.5.0
load harness
load claude-worktree-create

@test "makes a jj workspace on trunk() and prints nothing but its path on stdout, and jj's report on stderr" {
  git_repo_with_trunk shop
  colocate shop
  run --separate-stderr claude-worktree-create <<<"$(create_input readme-notes-d018f2 "$HOME/dev/shop")"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$output" = "$HOME/jj-workspaces/shop-readme-notes-d018f2" ]
  [[ $stderr == *"readme-notes-d018f2"* ]] || false
  [ -d "$HOME/jj-workspaces/shop-readme-notes-d018f2/.jj" ]
  [ "$(parent_commits "$HOME/jj-workspaces/shop-readme-notes-d018f2")" = "$TRUNK_COMMIT" ]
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

@test "a name with / between segments, as Claude Code allows, gets a workspace with + in place of each /, and a name that starts with a dash is a name, not an option" {
  git_repo_with_trunk shop
  long=$(printf 'seg%02d/' $(seq 1 10))tail
  [ "${#long}" -eq 64 ]
  for name in feat/login fix/v2.1_retry-x/part "$long" -wip --draft -r; do
    run --separate-stderr claude-worktree-create <<<"$(create_input "$name" "$HOME/dev/shop")"
    [ "$status" -eq 0 ]
    [ "$output" = "$HOME/jj-workspaces/shop-${name//\//+}" ]
    [ -d "$HOME/jj-workspaces/shop-${name//\//+}/.jj" ]
  done
  [ "$(workspace_names "$HOME/dev/shop")" = "$(printf '%s\n' default shop-feat+login shop-fix+v2.1_retry-x+part "shop-${long//\//+}" shop--wip shop---draft shop--r | sort)" ]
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
