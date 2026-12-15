#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# `jjw-cmd create`: where a workspace goes, what it is named and based on, and what it refuses.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

@test "create NAME makes ~/jj-workspaces/REPO-NAME, registers it with jj, and prints only its path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr jjw-cmd create foo
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-foo" ]
  [ -d "$HOME/jj-workspaces/shop-foo/.jj" ]
  [ "$(workspace_names)" = "default
shop-foo" ]
}

@test "create with no name takes the lowest number from 1 that is free" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create 1
  jjw-cmd create 3
  run --separate-stderr jjw-cmd create
  [ "$output" = "$HOME/jj-workspaces/shop-2" ]
  run --separate-stderr jjw-cmd create
  [ "$output" = "$HOME/jj-workspaces/shop-4" ]
}

@test "create with no name skips a number that jj still has a workspace for, its folder gone or not" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create
  jjw-cmd create
  rm -rf "$HOME/jj-workspaces/shop-1"
  mkdir -p "$HOME/jj-workspaces"
  in_sandbox jj workspace add --name elsewhere "$HOME/jj-workspaces/shop-3"
  rm -rf "$HOME/jj-workspaces/shop-3"
  run --separate-stderr jjw-cmd create
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-4" ]
  [ "$(workspace_names)" = "default
elsewhere
shop-1
shop-2
shop-4" ]
}

@test "create --reuse NAME prints the path of this repo's workspace for NAME instead of making another" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
  put_file "$HOME/jj-workspaces/shop-foo/unsaved.txt" "unsaved work"
  run --separate-stderr jjw-cmd create --reuse foo
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-foo" ]
  [ "$(cat "$HOME/jj-workspaces/shop-foo/unsaved.txt")" = "unsaved work" ]
  [ "$(workspace_names)" = "default
shop-foo" ]
}

@test "create --reuse NAME takes the first free -2, -3 when another repo's workspace, a stray folder or a gone one holds the path" {
  # Two repos whose folders share a name get workspaces at the same paths.
  colocated_repo work/api
  colocated_repo oss/api
  (cd "$HOME/dev/work/api" && jjw-cmd create review && jjw-cmd create gone)
  rm -rf "$HOME/jj-workspaces/api-gone"
  mkdir -p "$HOME/jj-workspaces/api-notes" "$HOME/jj-workspaces/api-notes-2"
  cd "$HOME/dev/oss/api"
  run --separate-stderr jjw-cmd create --reuse review
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/api-review-2" ]
  run --separate-stderr jjw-cmd create --reuse notes
  [ "$output" = "$HOME/jj-workspaces/api-notes-3" ]
  run --separate-stderr jjw-cmd create --reuse review
  [ "$output" = "$HOME/jj-workspaces/api-review-2" ]
  cd "$HOME/dev/work/api"
  run --separate-stderr jjw-cmd create --reuse gone
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/api-gone-2" ]
  [ "$(workspace_names)" = "api-gone
api-gone-2
api-review
default" ]
  [ "$(cd "$HOME/dev/oss/api" && workspace_names)" = "api-notes-3
api-review-2
default" ]
  [ -z "$(ls -A "$HOME/jj-workspaces/api-notes")" ]
}

@test "create refuses a name with a slash, even when it would land inside another workspace" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  run --separate-stderr jjw-cmd create a/b
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [[ $stderr == *"a/b"* ]] || false
  [ ! -e "$HOME/jj-workspaces/shop-a/b" ]
  [ "$(workspace_names)" = "default
shop-a" ]
}

@test "create refuses a name that is already taken and leaves the existing workspace alone" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
  touch "$HOME/jj-workspaces/shop-foo/marker"
  run --separate-stderr jjw-cmd create foo
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [[ $stderr == *"shop-foo already exists"* ]] || false
  [ -e "$HOME/jj-workspaces/shop-foo/marker" ]
  [ "$(workspace_names)" = "default
shop-foo" ]
}

@test "create from inside another workspace names the new one after the default workspace's folder" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  cd "$HOME/jj-workspaces/shop-a"
  run --separate-stderr jjw-cmd create b
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-b" ]
  [ "$(workspace_names)" = "default
shop-a
shop-b" ]
}

@test "create passes every -r through, wherever it sits among the arguments" {
  forked_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create -r "$LEFT_COMMIT" bar -r "$RIGHT_COMMIT"
  cd "$HOME/jj-workspaces/shop-bar"
  [ "$(parent_commits)" = "$(printf '%s\n' "$LEFT_COMMIT" "$RIGHT_COMMIT" | sort)" ]
}

@test "create with no -r puts the new working copy on the current one's parents, as jj before 0.48 did" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  local parents
  parents=$(parent_commits)
  jjw-cmd create foo
  cd "$HOME/jj-workspaces/shop-foo"
  [ "$(parent_commits)" = "$parents" ]
}

@test "create names the jj command that failed, in quotes, and prints no path" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr jjw-cmd create foo -r no-such-revision
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [[ $stderr == *"jjw-cmd: \"jj workspace add -r no-such-revision $HOME/jj-workspaces/shop-foo\" failed"* ]] || false
}

@test "create in a git-only repo colocates it at the git top level first, from any subdirectory" {
  git_repo shop
  mkdir -p "$HOME/dev/shop/src/deep"
  cd "$HOME/dev/shop/src/deep"
  run --separate-stderr jjw-cmd create foo
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-foo" ]
  [ -d "$HOME/dev/shop/.jj" ]
  [ -d "$HOME/dev/shop/.git" ]
  [ ! -e "$HOME/dev/shop/src/deep/.jj" ]
  [ "$(workspace_names)" = "default
shop-foo" ]
}

@test "create in a jj repo whose main checkout's workspace was renamed names and links after the main checkout, from any workspace" {
  local_files_repo shop
  cd "$HOME/dev/shop"
  in_sandbox jj workspace rename main
  run --separate-stderr jjw-cmd create a
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-a" ]
  cd "$HOME/jj-workspaces/shop-a"
  run --separate-stderr jjw-cmd create b
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-b" ]
  [ "$(readlink "$HOME/jj-workspaces/shop-b/CLAUDE.local.md")" = "$HOME/dev/shop/CLAUDE.local.md" ]
  [ "$(workspace_names)" = "main
shop-a
shop-b" ]
}

@test "create outside any repository fails and creates nothing" {
  mkdir -p "$HOME/dev/plain"
  cd "$HOME/dev/plain"
  run --separate-stderr jjw-cmd create foo
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [[ $stderr == *"not inside a jj or git repository"* ]] || false
  [ -z "$(ls -A "$HOME/dev/plain")" ]
  [ ! -e "$HOME/jj-workspaces" ]
}

@test "create that fails after jj made the workspace leaves no workspace, folder or git worktree, so a retry works" {
  included_files_repo shop
  cd "$HOME/dev/shop"
  chmod 000 "$HOME/dev/shop/config/secrets.json"
  run --separate-stderr jjw-cmd create foo
  chmod 644 "$HOME/dev/shop/config/secrets.json"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [[ $stderr == *"jjw-cmd: "*"secrets.json"* ]] || false
  [ ! -e "$HOME/jj-workspaces/shop-foo" ]
  [ "$(workspace_names)" = default ]
  [ "$(git_worktrees)" = "$HOME/dev/shop" ]
  run --separate-stderr jjw-cmd create foo
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-foo" ]
  [ "$(cat "$HOME/jj-workspaces/shop-foo/config/secrets.json")" = "secret in config/secrets.json" ]
}
