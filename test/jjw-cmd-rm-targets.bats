#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# `jjw-cmd rm`: how it finds the workspaces it is given, by name or by folder, and several at once.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

@test "rm passes over a plain file named .jj on its way up to the workspace, as jj does" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
  mkdir -p docs/sub
  : >docs/.jj
  cd docs/sub
  jjw-cmd rm shop-foo
  [ ! -e "$HOME/jj-workspaces/shop-foo" ]
}

@test "rm takes the path of a workspace's folder, even when the workspace's name is not the folder's" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  mkdir -p "$HOME/jj-workspaces"
  in_sandbox jj workspace add --name wip "$HOME/jj-workspaces/shop-other"
  jjw-cmd create foo
  put_file "$HOME/jj-workspaces/shop-other/unsaved.txt" "unsaved work"
  run --separate-stderr jjw-cmd rm "$HOME/jj-workspaces/shop-other"
  [ "$status" -eq 0 ]
  [ "$(workspace_names)" = "default
shop-foo" ]
  [ ! -e "$HOME/jj-workspaces/shop-other" ]
  [ -d "$HOME/jj-workspaces/shop-foo" ]
  [ "$(recorded_content unsaved.txt)" = "unsaved work" ]
}

@test "rm finds a workspace by its folder however the path is written: relative, with a trailing slash, or through a symlink" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  mkdir -p "$HOME/jj-workspaces"
  ln -s "$HOME/jj-workspaces" "$HOME/ws"
  for name in a b c d; do jjw-cmd create $name; done
  cd "$HOME/jj-workspaces/shop-a"
  run --separate-stderr jjw-cmd rm ../shop-b
  [ "$status" -eq 0 ]
  run --separate-stderr jjw-cmd rm "$HOME/jj-workspaces/shop-c/"
  [ "$status" -eq 0 ]
  run --separate-stderr jjw-cmd rm "$HOME/ws/shop-d"
  [ "$status" -eq 0 ]
  [ "$(workspace_names)" = "default
shop-a" ]
  for name in b c d; do [ ! -e "$HOME/jj-workspaces/shop-$name" ]; done
}

@test "rm outside any jj workspace acts on the repo of the folder it is given, whatever that repo's workspaces are named" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  in_sandbox jj workspace rename main
  jjw-cmd create a
  jjw-cmd create b
  put_file "$HOME/jj-workspaces/shop-a/unsaved.txt" "unsaved work"
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"
  run --separate-stderr jjw-cmd rm "$HOME/jj-workspaces/shop-a"
  [ "$status" -eq 0 ]
  run --separate-stderr jjw-cmd rm --discard "$HOME/jj-workspaces/shop-b"
  [ "$status" -eq 0 ]
  cd "$HOME/dev/shop"
  [ "$(workspace_names)" = main ]
  [ "$(recorded_content unsaved.txt)" = "unsaved work" ]
  [ "$(git_worktrees)" = "$HOME/dev/shop" ]
  for name in a b; do [ ! -e "$HOME/jj-workspaces/shop-$name" ]; done
}

@test "rm --missing-ok skips, with a line, a target that no workspace is at and no folder is at, and removes the rest" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  rm -rf "$HOME/jj-workspaces/shop-b"
  for option in "" --discard; do
    run --separate-stderr jjw-cmd rm $option --missing-ok shop-a "$HOME/dev/shop"
    [ "$status" -eq 1 ]
    run --separate-stderr jjw-cmd rm $option --missing-ok shop-a "$HOME/dev"
    [ "$status" -eq 1 ]
    [ "$(workspace_names)" = "default
shop-a
shop-b" ]
  done
  run --separate-stderr jjw-cmd rm --discard --missing-ok "$HOME/jj-workspaces/shop-nope" nope shop-a shop-b
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(grep -c 'nothing to remove' <<<"$stderr")" -eq 2 ]
  [ "$(workspace_names)" = default ]
  [ "$(git_worktrees)" = "$HOME/dev/shop" ]
  run --separate-stderr jjw-cmd rm --discard --missing-ok shop-a
  [ "$status" -eq 0 ]
}

@test "rm takes several workspaces in one call, by name and by path mixed, and leaves the others" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  for name in a b c d e; do jjw-cmd create $name; done
  put_file "$HOME/jj-workspaces/shop-a/a.txt" "work in a"
  put_file "$HOME/jj-workspaces/shop-b/b.txt" "work in b"
  run --separate-stderr jjw-cmd rm shop-a "$HOME/jj-workspaces/shop-b"
  [ "$status" -eq 0 ]
  [ "$(recorded_content a.txt)" = "work in a" ]
  [ "$(recorded_content b.txt)" = "work in b" ]
  run --separate-stderr jjw-cmd rm --discard "$HOME/jj-workspaces/shop-c" shop-d
  [ "$status" -eq 0 ]
  [ "$(workspace_names)" = "default
shop-e" ]
  for name in a b c d; do [ ! -e "$HOME/jj-workspaces/shop-$name" ]; done
  [ -d "$HOME/jj-workspaces/shop-e" ]
  [ "$(git_worktrees)" = "$HOME/dev/shop
$HOME/jj-workspaces/shop-e" ]
}

@test "rm removes a workspace once when it is given twice, by name and by path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  run --separate-stderr jjw-cmd rm shop-a "$HOME/jj-workspaces/shop-a" shop-a
  [ "$status" -eq 0 ]
  run --separate-stderr jjw-cmd rm --discard "$HOME/jj-workspaces/shop-b" shop-b
  [ "$status" -eq 0 ]
  [ "$(workspace_names)" = default ]
  [ "$(git_worktrees)" = "$HOME/dev/shop" ]
}
