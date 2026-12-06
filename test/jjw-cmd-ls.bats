#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# `jjw-cmd ls`: the rows it prints for a repo's workspaces.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

@test "ls prints a row for each workspace: its name, its change id and the first line of its description" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  describe_in "$HOME/dev/shop" "Default work"
  describe_in "$HOME/jj-workspaces/shop-a" "Work in a"
  describe_in "$HOME/jj-workspaces/shop-b" "Work in b"
  default_id=$(change_id @)
  a_id=$(cd "$HOME/jj-workspaces/shop-a" && change_id @)
  b_id=$(cd "$HOME/jj-workspaces/shop-b" && change_id @)
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 0 ]
  [ "$output" = "⭐ default  $default_id  Default work
   shop-a   $a_id  Work in a
   shop-b   $b_id  Work in b" ]
}

@test "ls puts the star on the workspace it runs in, and lists the same repo from any of them" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  describe_in "$HOME/dev/shop" "Default work"
  describe_in "$HOME/jj-workspaces/shop-a" "Work in a"
  describe_in "$HOME/jj-workspaces/shop-b" "Work in b"
  default_id=$(change_id @)
  a_id=$(cd "$HOME/jj-workspaces/shop-a" && change_id @)
  b_id=$(cd "$HOME/jj-workspaces/shop-b" && change_id @)
  cd "$HOME/jj-workspaces/shop-a"
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 0 ]
  [ "$output" = "   default  $default_id  Default work
⭐ shop-a   $a_id  Work in a
   shop-b   $b_id  Work in b" ]
  cd "$HOME/jj-workspaces/shop-b"
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 0 ]
  [ "$output" = "   default  $default_id  Default work
   shop-a   $a_id  Work in a
⭐ shop-b   $b_id  Work in b" ]
}

@test "ls shows the parent's change id and description for a working copy that is empty and has none of its own" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  describe_in "$HOME/dev/shop" "Default work"
  default_id=$(change_id @)
  parent_id=$(cd "$HOME/jj-workspaces/shop-a" && change_id @-)
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 0 ]
  [ "$output" = "⭐ default  $default_id  Default work
   shop-a   $parent_id  init" ]
}

@test "ls shows a described working copy's own change id and only the first line of its description, empty or not" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  describe_in "$HOME/dev/shop" "Add the thing

The body says why, and is not shown."
  describe_in "$HOME/jj-workspaces/shop-a" "Fix the other thing

Another body."
  put_file "$HOME/jj-workspaces/shop-a/fix.txt" fixed
  default_id=$(change_id @)
  a_id=$(cd "$HOME/jj-workspaces/shop-a" && change_id @)
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 0 ]
  [ "$output" = "⭐ default  $default_id  Add the thing
   shop-a   $a_id  Fix the other thing" ]
}

@test "ls says there is no description for a working copy that has changes and none" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  describe_in "$HOME/dev/shop" "Default work"
  put_file "$HOME/jj-workspaces/shop-a/wip.txt" "work in progress"
  a_id=$(cd "$HOME/jj-workspaces/shop-a" && change_id @)
  default_id=$(change_id @)
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 0 ]
  [ "$output" = "⭐ default  $default_id  Default work
   shop-a   $a_id  (no description set)" ]
}

@test "ls in a git repo that jj has not taken over fails with jj's message, and leaves the repo alone" {
  git_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [[ $stderr == *"There is no jj repo"* ]] || false
  [ ! -e "$HOME/dev/shop/.jj" ]
}

@test "ls rejects an argument, and the usage text lists it" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  for arguments in "foo" "--long"; do
    run --separate-stderr jjw-cmd ls $arguments
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [[ $stderr == *"$arguments"* ]] || false
    [[ $stderr == *"Usage: jjw-cmd create"*"jjw-cmd ls"* ]] || false
  done
}
