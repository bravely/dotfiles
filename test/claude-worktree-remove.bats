#!/usr/bin/env bats
#
# Tests for claude-worktree-remove, the WorktreeRemove hook that takes down the jj
# workspace a Claude Code worktree session ran in. Each test feeds the hook the JSON
# Claude Code sends and reads what it printed, plus what jj, git and the disk show
# afterwards. The hook runs as chezmoi installs it, over the real jjw-cmd, jj and git,
# in repositories built under the test's fake HOME.

bats_require_minimum_version 1.5.0
load harness

setup() {
  sandbox_init
  # jj will not make commits without an identity.
  in_sandbox jj config set --user user.name "Test User"
  in_sandbox jj config set --user user.email test@dotfiles.test
}

claude-worktree-remove() { in_sandbox "$SUITE_HOME/.local/bin/claude-worktree-remove" "$@"; }

# remove_input CWD WORKTREE_PATH: what Claude Code writes to the hook's stdin.
remove_input() {
  jq -nc --arg cwd "$1" --arg path "$2" \
    '{session_id: "9f0b", transcript_path: "", cwd: $cwd, hook_event_name: "WorktreeRemove", worktree_path: $path}'
}

# colocated_repo NAME: ~/dev/NAME, a git repository with one commit that jj has taken over.
colocated_repo() {
  local repo=$HOME/dev/$1
  mkdir -p "$repo"
  in_sandbox git -C "$repo" init -q || return 1
  in_sandbox git -C "$repo" commit -q --allow-empty -m init || return 1
  (cd "$repo" && in_sandbox jj git init --colocate) || return 1
}

# The names of the workspaces of the jj repository in the directory $1, sorted.
workspace_names() {
  (cd "$1" && in_sandbox jj workspace list -T 'name ++ "\n"' | sort)
}

# The folders that git lists as worktrees of the repository in the directory $1, sorted.
git_worktrees() {
  in_sandbox git -C "$1" worktree list --porcelain | sed -n 's/^worktree //p' | sort
}

@test "takes the workspace down: no jj workspace, folder or git worktree is left, edits and all" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  echo unsaved >"$workspace/draft.txt"
  [ "$(git_worktrees "$HOME/dev/shop")" = "$HOME/dev/shop
$workspace" ]
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$HOME/dev/shop" "$workspace")"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$workspace" ]
  [ "$(workspace_names "$HOME/dev/shop")" = "default" ]
  [ "$(git_worktrees "$HOME/dev/shop")" = "$HOME/dev/shop" ]
}

@test "a workspace whose folder is already gone exits 0, with the workspace and its git worktree forgotten" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  rm -rf "$workspace"
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$HOME/dev/shop" "$workspace")"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(workspace_names "$HOME/dev/shop")" = "default" ]
  [ "$(git_worktrees "$HOME/dev/shop")" = "$HOME/dev/shop" ]
}

@test "works when cwd is inside the worktree itself, as it is once Claude has entered it" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$workspace" "$workspace")"
  [ "$status" -eq 0 ]
  [ ! -e "$workspace" ]
  [ "$(workspace_names "$HOME/dev/shop")" = "default" ]
}

@test "a plain git worktree, made before the hooks were installed, is removed the way Claude would, edits and all" {
  colocated_repo shop
  in_sandbox git -C "$HOME/dev/shop" worktree add -q -b old-session "$HOME/dev/shop/.claude/worktrees/old-session"
  worktree="$HOME/dev/shop/.claude/worktrees/old-session"
  echo unsaved >"$worktree/draft.txt"
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$HOME/dev/shop" "$worktree")"
  [ "$status" -eq 0 ]
  [ ! -e "$worktree" ]
  [ "$(git_worktrees "$HOME/dev/shop")" = "$HOME/dev/shop" ]
}

@test "fails with a message, and removes nothing, when the input lacks a worktree_path or a cwd or is not JSON" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  for input in \
    "$(remove_input "$HOME/dev/shop" "")" \
    "$(remove_input "" "$workspace")" \
    '{"hook_event_name": "WorktreeRemove"}' \
    'not json'; do
    run --separate-stderr claude-worktree-remove <<<"$input"
    [ "$status" -ne 0 ]
    [ -z "$output" ]
    [[ $stderr == *"claude-worktree-remove: the hook input has no worktree_path or cwd"* ]] || false
    [ -d "$workspace" ]
  done
  [ "$(workspace_names "$HOME/dev/shop")" = "default
shop-readme-notes-d018f2" ]
}

@test "finds jjw-cmd in ~/.local/bin and runs the deno behind mise's shims when PATH names neither" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  hide deno
  # A shim that leaves a mark, as a mise shim would run the mise-managed deno.
  mkdir -p "$HOME/.local/share/mise/shims"
  printf '#!/bin/sh\n: >"$HOME/shim-used"\nexec %s "$@"\n' "$SUITE_TOOLS/deno" >"$HOME/.local/share/mise/shims/deno"
  chmod +x "$HOME/.local/share/mise/shims/deno"
  run in_sandbox PATH="$SANDBOX/path" jjw-cmd ls
  [ "$status" -ne 0 ]
  run --separate-stderr in_sandbox PATH="$SANDBOX/path" "$SUITE_HOME/.local/bin/claude-worktree-remove" \
    <<<"$(remove_input "$HOME/dev/shop" "$workspace")"
  [ "$status" -eq 0 ]
  [ ! -e "$workspace" ]
  [ -e "$HOME/shim-used" ]
}

@test "is the WorktreeRemove command hook in the settings.json chezmoi installs, run the way Claude Code runs it" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  chezmoi_config
  chezmoi_apply "$HOME/.claude/settings.json"
  command=$(jq -er '.hooks.WorktreeRemove[0].hooks[0] | select(.type == "command") | .command' "$HOME/.claude/settings.json")
  run --separate-stderr in_sandbox sh -c "$command" <<<"$(remove_input "$HOME/dev/shop" "$workspace")"
  [ "$status" -eq 0 ]
  [ ! -e "$workspace" ]
}
