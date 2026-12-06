#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# `jjw-cmd rm`: what it records or discards, and what it leaves behind in jj, git and on disk.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

@test "rm NAME records the working copy's unsaved file in a commit, forgets the workspace and deletes its folder" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
  put_file "$HOME/jj-workspaces/shop-foo/unsaved.txt" "unsaved work"
  run --separate-stderr jjw-cmd rm shop-foo
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(workspace_names)" = default ]
  [ ! -e "$HOME/jj-workspaces/shop-foo" ]
  [ "$(recorded_content unsaved.txt)" = "unsaved work" ]
}

@test "rm --discard NAME forgets the workspace and deletes its folder, and the unsaved file is in no commit" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
  put_file "$HOME/jj-workspaces/shop-foo/unsaved.txt" "unsaved work"
  run --separate-stderr jjw-cmd rm --discard shop-foo
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(workspace_names)" = default ]
  [ ! -e "$HOME/jj-workspaces/shop-foo" ]
  run commits_changing unsaved.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "rm --discard keeps a file that an earlier jj command recorded, and drops one written after it" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
  put_file "$HOME/jj-workspaces/shop-foo/recorded.txt" "recorded work"
  (cd "$HOME/jj-workspaces/shop-foo" && in_sandbox jj status >/dev/null)
  put_file "$HOME/jj-workspaces/shop-foo/unsaved.txt" "unsaved work"
  jjw-cmd rm --discard shop-foo
  [ "$(recorded_content recorded.txt)" = "recorded work" ]
  run commits_changing unsaved.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "rm takes a workspace named default when it is not the main checkout" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  in_sandbox jj workspace rename main
  mkdir -p "$HOME/jj-workspaces"
  in_sandbox jj workspace add --name default "$HOME/jj-workspaces/shop-other"
  put_file "$HOME/jj-workspaces/shop-other/unsaved.txt" "unsaved work"
  run --separate-stderr jjw-cmd rm default
  [ "$status" -eq 0 ]
  [ "$(workspace_names)" = main ]
  [ ! -e "$HOME/jj-workspaces/shop-other" ]
  [ "$(recorded_content unsaved.txt)" = "unsaved work" ]
}

@test "rm and rm --discard leave no git worktree entry behind when the main checkout's workspace was renamed" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  in_sandbox jj workspace rename main
  for name in a b c; do jjw-cmd create $name; done
  rm -rf "$HOME/jj-workspaces/shop-c"
  jjw-cmd rm shop-a
  jjw-cmd rm --discard shop-b shop-c
  [ "$(workspace_names)" = main ]
  [ "$(git_worktrees)" = "$HOME/dev/shop" ]
}

@test "rm --discard takes a workspace whose folder is already gone, by name or by path, and leaves no git worktree entry" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  for target in shop-foo "$HOME/jj-workspaces/shop-foo"; do
    jjw-cmd create foo
    rm -rf "$HOME/jj-workspaces/shop-foo"
    [[ $(in_sandbox git worktree list) == *prunable* ]] || false
    run --separate-stderr jjw-cmd rm --discard "$target"
    [ "$status" -eq 0 ]
    [ "$(workspace_names)" = default ]
    [ "$(git_worktrees)" = "$HOME/dev/shop" ]
  done
}

@test "rm --discard whose delete fails leaves the workspace listed, and a retry removes it" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  # Nothing in a read-only folder can be deleted. This one's name comes after .jj in the order
  # the folder lists its entries, as vendor does.
  put_file "$HOME/jj-workspaces/shop-a/vendor/pkg/file.go" "package pkg"
  chmod 555 "$HOME/jj-workspaces/shop-a/vendor/pkg"
  run --separate-stderr jjw-cmd rm --discard shop-a
  chmod -R u+w "$HOME/jj-workspaces/shop-a"
  [ "$status" -eq 1 ]
  [ "$(workspace_names)" = "default
shop-a" ]
  run --separate-stderr jjw-cmd rm --discard shop-a
  [ "$status" -eq 0 ]
  [ "$(workspace_names)" = default ]
  [ ! -e "$HOME/jj-workspaces/shop-a" ]
  [ "$(git_worktrees)" = "$HOME/dev/shop" ]
}

@test "rm and rm --discard delete the links a workspace holds to the default workspace's files, not the files" {
  local_files_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  [ -L "$HOME/jj-workspaces/shop-a/.claude/notes" ]
  [ -L "$HOME/jj-workspaces/shop-b/CLAUDE.local.md" ]
  jjw-cmd rm shop-a
  jjw-cmd rm --discard shop-b
  [ ! -e "$HOME/jj-workspaces/shop-a" ]
  [ ! -e "$HOME/jj-workspaces/shop-b" ]
  for file in .claude/settings.local.json .claude/notes/todo.md CLAUDE.local.md; do
    [ "$(cat "$HOME/dev/shop/$file")" = "local $file" ]
  done
}
