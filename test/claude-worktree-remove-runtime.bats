#!/usr/bin/env bats
#
# Tests for claude-worktree-remove, the WorktreeRemove hook that takes down the jj
# workspace a Claude Code worktree session ran in. Each test feeds the hook the JSON
# Claude Code sends and reads what it printed, plus what jj, git and the disk show
# afterwards. The hook runs as chezmoi installs it, over the real jjw-cmd, jj and git,
# in repositories built under the test's fake HOME.
#
# How the hook finds jjw-cmd and deno, and how Claude Code runs it from settings.json. The helpers are in claude-worktree-remove.bash.

bats_require_minimum_version 1.5.0
load harness
load claude-worktree-remove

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

@test "archives a session in a repo whose mise.toml mise doesn't trust, with the deno mise gives HOME" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  rm -rf "$workspace"
  printf '[env]\nMIX_ENV = "dev"\n' >"$HOME/dev/shop/mise.toml"
  deno_shim "$HOME/dev"
  hide deno
  run --separate-stderr in_sandbox PATH="$SANDBOX/path" "$SUITE_HOME/.local/bin/claude-worktree-remove" \
    <<<"$(remove_input "$HOME/dev/shop" "$workspace")"
  [ "$status" -eq 0 ]
  [ "$(workspace_names "$HOME/dev/shop")" = "default" ]
}

@test "with a mise that has no deno, archives the session with the deno on PATH" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  deno_shim ""
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$HOME/dev/shop" "$workspace")"
  [ "$status" -eq 0 ]
  [ ! -e "$workspace" ]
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
