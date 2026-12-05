#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# The picker (bare `jjw-cmd`, or `cd`), on a terminal that expect types keys into: moving, quitting, and handing over a path.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

@test "bare jjw-cmd and cd show the ls rows, starting on the workspace they run in, and Enter hands over that one's path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  cd "$HOME/jj-workspaces/shop-a"
  for arguments in "" cd; do
    run --separate-stderr pick 'expect Workspaces; send \r' $arguments
    [ "$status" -eq 0 ]
    [ "$output" = "$HOME/jj-workspaces/shop-a" ]
    screen_shows_ls_rows
    grep -qF "enter cd · n new · o open in new tab · l log · d remove · q quit" "$HOME/screen"
  done
}

@test "j and the down arrow move the picker down a row, k and the up arrow up one, and Enter hands over that path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  cd "$HOME/jj-workspaces/shop-a"
  for keys in j '$down'; do
    run --separate-stderr pick "expect Workspaces; send $keys\\r"
    [ "$status" -eq 0 ]
    [ "$output" = "$HOME/jj-workspaces/shop-b" ]
  done
  for keys in k '$up'; do
    run --separate-stderr pick "expect Workspaces; send $keys\\r"
    [ "$status" -eq 0 ]
    [ "$output" = "$HOME/dev/shop" ]
  done
}

@test "in a list shorter than the screen, Page Down goes to the last row and Page Up to the first" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  run --separate-stderr pick 'expect Workspaces; send "\033\[6~\r"'
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-b" ]
  run --separate-stderr pick 'expect Workspaces; send "jj\033\[5~\r"'
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/dev/shop" ]
}

@test "bare jjw-cmd and cd fail at once, with usage, when stdin is no terminal, and cd takes no argument" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  for arguments in "" cd; do
    run --separate-stderr jjw-cmd $arguments
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [[ $stderr == *"the picker needs a terminal to read keys from"* ]] || false
    [[ $stderr == *"Usage: jjw-cmd create"*"jjw-cmd [cd]"* ]] || false
    run --separate-stderr jjw-cmd $arguments <<<"q"
    [ "$status" -eq 2 ]
    [[ $stderr == *"the picker needs a terminal to read keys from"* ]] || false
  done
  run --separate-stderr jjw-cmd cd foo
  [ "$status" -eq 2 ]
  [[ $stderr == *"unexpected argument: foo"* ]] || false
}

@test "q, Esc and Ctrl+C quit the picker and hand over no path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  for key in q '$esc' '\003'; do
    run --separate-stderr pick "expect Workspaces; send j$key"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "Enter on a workspace that jj has no folder recorded for says so and hands over no path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  # jj keeps each workspace's folder in this file. Without it, no workspace has one.
  rm "$HOME/dev/shop/.jj/repo/workspace_store/index"
  run --separate-stderr pick 'expect Workspaces; send j\r'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q "jjw-cmd: jj has no folder recorded for shop-a" "$HOME/screen"
}
