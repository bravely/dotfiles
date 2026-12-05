#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# `jjw-cmd rm`: the workspaces and arguments it refuses, removing nothing.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

@test "rm refuses the default workspace, from it or from another, and removes nothing, even a valid name beside it" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  for dir in "$HOME/dev/shop" "$HOME/jj-workspaces/shop-a"; do
    cd "$dir"
    for option in "" --discard; do
      run --separate-stderr jjw-cmd rm $option shop-b default
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      [[ $stderr == *"can't remove default: it is the main checkout, which holds the repo"* ]] || false
      [ "$(workspace_names)" = "default
shop-a
shop-b" ]
      [ -d "$HOME/jj-workspaces/shop-b" ]
    done
  done
}

@test "rm refuses the main checkout under any name, by name or by path, and removes nothing, even a valid name beside it" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  put_file "$HOME/dev/shop/unsaved.txt" "unsaved work"
  in_sandbox jj workspace rename main
  mkdir -p "$HOME/jj-workspaces"
  for name in a b; do in_sandbox jj workspace add "$HOME/jj-workspaces/shop-$name"; done
  cd "$HOME/jj-workspaces/shop-a"
  for target in main "$HOME/dev/shop"; do
    for option in "" --discard; do
      run --separate-stderr jjw-cmd rm $option shop-b "$target"
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      [[ $stderr == *"can't remove main: it is the main checkout, which holds the repo"* ]] || false
      [ "$(workspace_names)" = "main
shop-a
shop-b" ]
      [ -d "$HOME/dev/shop/.jj/repo" ]
      [ -d "$HOME/dev/shop/.git" ]
      [ "$(cat "$HOME/dev/shop/unsaved.txt")" = "unsaved work" ]
      [ -d "$HOME/jj-workspaces/shop-b" ]
    done
  done
}

@test "rm refuses a workspace whose deleted folder's path now holds another repo's workspace, and removes nothing" {
  # Two repos whose folders share a name get workspaces at the same paths.
  colocated_repo work/api
  colocated_repo oss/api
  cd "$HOME/dev/work/api"
  jjw-cmd create keep
  jjw-cmd create review
  rm -rf "$HOME/jj-workspaces/api-review"
  (cd "$HOME/dev/oss/api" && jjw-cmd create review)
  put_file "$HOME/jj-workspaces/api-review/unsaved.txt" "unsaved oss work"
  for target in api-review "$HOME/jj-workspaces/api-review"; do
    for option in "" --discard; do
      run --separate-stderr jjw-cmd rm $option api-keep "$target"
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      [[ $stderr == *"can't remove api-review: $HOME/jj-workspaces/api-review is not a workspace of this repo"* ]] || false
      [ "$(cat "$HOME/jj-workspaces/api-review/unsaved.txt")" = "unsaved oss work" ]
      [ "$(workspace_names)" = "api-keep
api-review
default" ]
      [ -d "$HOME/jj-workspaces/api-keep" ]
      [ "$(cd "$HOME/dev/oss/api" && workspace_names)" = "api-review
default" ]
    done
  done
}

@test "rm refuses a workspace whose deleted folder's path now holds a folder that is no jj workspace, and removes nothing" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  rm -rf "$HOME/jj-workspaces/shop-a"
  put_file "$HOME/jj-workspaces/shop-a/notes.txt" "someone's notes"
  for option in "" --discard; do
    run --separate-stderr jjw-cmd rm $option shop-a
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    [[ $stderr == *"can't remove shop-a: $HOME/jj-workspaces/shop-a is not a workspace of this repo"* ]] || false
    [ "$(cat "$HOME/jj-workspaces/shop-a/notes.txt")" = "someone's notes" ]
    [ "$(workspace_names)" = "default
shop-a" ]
  done
}

@test "rm refuses the workspace it runs in, from a subdirectory too, and removes nothing, even a valid name beside it" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  mkdir "$HOME/jj-workspaces/shop-a/src"
  cd "$HOME/jj-workspaces/shop-a/src"
  for option in "" --discard; do
    run --separate-stderr jjw-cmd rm $option shop-b shop-a
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    [[ $stderr == *"can't remove shop-a: it is the workspace you are in"* ]] || false
    [ "$(workspace_names)" = "default
shop-a
shop-b" ]
    [ -d "$HOME/jj-workspaces/shop-a" ]
    [ -d "$HOME/jj-workspaces/shop-b" ]
  done
}

@test "rm refuses a name or path that is no workspace, and removes nothing, even a valid name beside it" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  for target in nope "$HOME/jj-workspaces/nope" "$HOME/dev"; do
    for option in "" --discard; do
      run --separate-stderr jjw-cmd rm $option shop-a "$target"
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      [[ $stderr == *"no workspace named or at $target"* ]] || false
      [ "$(workspace_names)" = "default
shop-a" ]
      [ -d "$HOME/jj-workspaces/shop-a" ]
    done
  done
}

@test "rm rejects no target and an unknown option, removes nothing, and the usage text lists it" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  for arguments in "" "--discard" "--bogus shop-a" "-d shop-a"; do
    run --separate-stderr jjw-cmd rm $arguments
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [[ $stderr == *"Usage: jjw-cmd create"*"jjw-cmd ls"*"jjw-cmd rm [--discard] [--missing-ok] <name-or-path>..."* ]] || false
    [ "$(workspace_names)" = "default
shop-a" ]
    [ -d "$HOME/jj-workspaces/shop-a" ]
  done
}

@test "rm of a workspace jj has no folder for: rm leaves it to jj to refuse, and --discard forgets it and deletes no folder" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  # jj keeps each workspace's folder in this file. Without it, no workspace has one.
  rm "$HOME/dev/shop/.jj/repo/workspace_store/index"
  run --separate-stderr jjw-cmd rm shop-a
  [ "$status" -eq 1 ]
  [[ $stderr == *"Cannot remove unreachable workspace 'shop-a'"* ]] || false
  [ "$(workspace_names)" = "default
shop-a" ]
  run --separate-stderr jjw-cmd rm --discard shop-a
  [ "$status" -eq 0 ]
  [[ $stderr == *"jj has no folder recorded for shop-a, so none was deleted"* ]] || false
  [ "$(workspace_names)" = default ]
  [ -d "$HOME/jj-workspaces/shop-a" ]
}
