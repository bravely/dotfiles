#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# The picker's keys that act on the highlighted workspace: remove, new, open in Rex, and log.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

@test "d asks before removing the highlighted workspace, and no removes nothing and goes back to the list" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  run --separate-stderr pick "expect Workspaces; send jd; expect {Delete $HOME/jj-workspaces/shop-a?}; send n\\r; expect Workspaces; send q"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(workspace_names)" = "default
shop-a" ]
  [ -d "$HOME/jj-workspaces/shop-a" ]
}

@test "d, then yes, removes the highlighted workspace as rm does, and the list comes back on the same row without it" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  put_file "$HOME/jj-workspaces/shop-a/unsaved.txt" "unsaved work"
  run --separate-stderr pick "expect Workspaces; send jd; expect {Delete $HOME/jj-workspaces/shop-a?}; send y\\r; expect Workspaces; send \\r"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-b" ]
  [ "$(workspace_names)" = "default
shop-b" ]
  [ ! -e "$HOME/jj-workspaces/shop-a" ]
  [ "$(recorded_content unsaved.txt)" = "unsaved work" ]
  [ "$(git_worktrees)" = "$HOME/dev/shop
$HOME/jj-workspaces/shop-b" ]
}

@test "d refuses the default workspace and the one it runs in as rm does, without asking, and the list stays" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  run --separate-stderr pick "expect Workspaces; send d; expect {can't remove default: it is the main checkout, which holds the repo}; expect Workspaces; send q"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(grep -c Delete "$HOME/screen")" -eq 0 ]
  cd "$HOME/jj-workspaces/shop-a"
  run --separate-stderr pick "expect Workspaces; send d; expect {can't remove shop-a: it is the workspace you are in}; expect Workspaces; send q"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(grep -c Delete "$HOME/screen")" -eq 0 ]
  [ "$(workspace_names)" = "default
shop-a" ]
}

@test "n asks for a name, makes the workspace as create does, and hands over its path, and no name takes the next number" {
  local_files_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr pick 'expect Workspaces; send n; expect {Name (empty for next number)}; send foo\r'
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-foo" ]
  [ "$(readlink "$HOME/jj-workspaces/shop-foo/CLAUDE.local.md")" = "$HOME/dev/shop/CLAUDE.local.md" ]
  run --separate-stderr pick 'expect Workspaces; send n; expect {Name (empty for next number)}; send \r'
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-1" ]
  [ "$(workspace_names)" = "default
shop-1
shop-foo" ]
}

@test "o opens the highlighted workspace in a new Rex tab right after this one, shows it, and hands over no path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  run --separate-stderr pick 'expect Workspaces; send jo' REX_SESSION=session-1 REX_BLOCK=block-1
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  stub rex calls >"$HOME/calls"
  # Finding this tab and making the new one don't wait for each other, so either comes first.
  [ "$(head -2 "$HOME/calls" | sort)" = "block inspect -s session-1 block-1 --json
window new -s session-1 -c $HOME/jj-workspaces/shop-a --json" ]
  [ "$(tail -n +3 "$HOME/calls")" = "window move -s session-1 window-new --after window-here
do session.select session_id=session-1 window_id=window-new" ]
}

@test "o outside a Rex terminal says so, opens nothing, and hands over no path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  run --separate-stderr pick 'expect Workspaces; send jo'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q "jjw-cmd: not in a Rex terminal" "$HOME/screen"
  [ -z "$(stub rex calls)" ]
}

@test "with no rex on PATH, as outside Rex, jjw-cmd says nothing about it until o, which says rex is not on PATH" {
  hide rex
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  run --separate-stderr pick 'expect Workspaces; send jo' REX_SESSION=session-1 REX_BLOCK=block-1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q "jjw-cmd: rex is not on PATH" "$HOME/screen"
}

@test "l shows jj log as the highlighted workspace sees it, and hands over no path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  describe_in "$HOME/jj-workspaces/shop-a" "Work in a"
  a_id=$(cd "$HOME/jj-workspaces/shop-a" && change_id @)
  run --separate-stderr pick 'expect Workspaces; send jl'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # jj log marks the working copy of the workspace it runs in with a bare @.
  grep -q "@  $a_id " "$HOME/screen"
}
