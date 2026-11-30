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

# git_repo NAME: ~/dev/NAME, a git repository with one commit, and no jj.
git_repo() {
  local repo=$HOME/dev/$1
  mkdir -p "$repo"
  in_sandbox git -C "$repo" init -q || return 1
  in_sandbox git -C "$repo" commit -q --allow-empty -m init || return 1
}

# colocated_repo NAME: ~/dev/NAME, a git repository with one commit that jj has taken over.
colocated_repo() {
  git_repo "$1" || return 1
  (cd "$HOME/dev/$1" && in_sandbox jj git init --colocate) || return 1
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

@test "finds the repo from the worktree's own folder, with cwd in another git repo, another jj repo, or gone" {
  colocated_repo shop
  git_repo notes
  colocated_repo other
  mkdir -p "$HOME/dev/gone"
  rmdir "$HOME/dev/gone"
  for name in a b c; do (cd "$HOME/dev/shop" && jjw-cmd create $name); done
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$HOME/dev/notes" "$HOME/jj-workspaces/shop-a")"
  [ "$status" -eq 0 ]
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$HOME/dev/other" "$HOME/jj-workspaces/shop-b")"
  [ "$status" -eq 0 ]
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$HOME/dev/gone" "$HOME/jj-workspaces/shop-c")"
  [ "$status" -eq 0 ]
  for name in a b c; do [ ! -e "$HOME/jj-workspaces/shop-$name" ]; done
  [ "$(workspace_names "$HOME/dev/shop")" = "default" ]
  [ "$(git_worktrees "$HOME/dev/shop")" = "$HOME/dev/shop" ]
  [ "$(workspace_names "$HOME/dev/other")" = "default" ]
}

@test "finds the main checkout from the worktree's own folder when its workspace isn't named default" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && in_sandbox jj workspace rename main && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$workspace" "$workspace")"
  [ "$status" -eq 0 ]
  [ ! -e "$workspace" ]
  [ "$(workspace_names "$HOME/dev/shop")" = "main" ]
  [ "$(git_worktrees "$HOME/dev/shop")" = "$HOME/dev/shop" ]
}

@test "a workspace whose folder is gone is forgotten in the repo that cwd, or the nearest folder above it still there, is in" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  rm -rf "$workspace"
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$HOME/dev/shop/src/deleted" "$workspace")"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(workspace_names "$HOME/dev/shop")" = "default" ]
  [ "$(git_worktrees "$HOME/dev/shop")" = "$HOME/dev/shop" ]
}

@test "a workspace whose folder is gone, with cwd gone with it and no repo above, exits 0 and says so in one line" {
  colocated_repo shop
  (cd "$HOME/dev/shop" && jjw-cmd create readme-notes-d018f2)
  workspace="$HOME/jj-workspaces/shop-readme-notes-d018f2"
  rm -rf "$workspace"
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$workspace" "$workspace")"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "${#stderr_lines[@]}" -eq 1 ]
  [[ $stderr == "claude-worktree-remove: "*"$workspace"* ]] || false
}

@test "a plain git worktree from before the hooks, whose folder is gone, is pruned in a colocated or git-only repo" {
  colocated_repo shop
  git_repo plain
  for repo in shop plain; do
    worktree="$HOME/dev/$repo/.claude/worktrees/old-session"
    in_sandbox git -C "$HOME/dev/$repo" worktree add -q -b old-session "$worktree"
    rm -rf "$worktree"
    run --separate-stderr claude-worktree-remove <<<"$(remove_input "$HOME/dev/$repo" "$worktree")"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ "$(git_worktrees "$HOME/dev/$repo")" = "$HOME/dev/$repo" ]
  done
  [ "$(workspace_names "$HOME/dev/shop")" = "default" ]
  [ ! -e "$HOME/dev/plain/.jj" ]
}

@test "a pre-hook git worktree session in a git-only repo can still be archived after a subagent it started colocated the repo" {
  git_repo shop
  old="$HOME/dev/shop/.claude/worktrees/old"
  in_sandbox git -C "$HOME/dev/shop" worktree add -q -b old "$old"
  run --separate-stderr in_sandbox "$SUITE_HOME/.local/bin/claude-worktree-create" \
    <<<"$(jq -nc --arg cwd "$old" '{session_id: "9f0c", cwd: $cwd, hook_event_name: "WorktreeCreate", name: "agent-a1"}')"
  [ "$status" -eq 0 ]
  agent=$output
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$old" "$agent")"
  [ "$status" -eq 0 ]
  [ ! -e "$agent" ]
  run --separate-stderr claude-worktree-remove <<<"$(remove_input "$old" "$old")"
  [ "$status" -eq 0 ]
  [ ! -e "$old" ]
  [ "$(workspace_names "$HOME/dev/shop")" = "default" ]
  [ "$(git_worktrees "$HOME/dev/shop")" = "$HOME/dev/shop" ]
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
