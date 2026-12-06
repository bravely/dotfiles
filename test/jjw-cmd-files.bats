#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# `jjw-cmd create`: the ignored files it copies from .worktreeinclude and the agent's local files it links.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

@test "create copies the ignored files that .worktreeinclude lists, nested ones included, and nothing that is unlisted, not ignored, or tracked" {
  included_files_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
  for file in .env config/secrets.json sub/.env.local vendor/lib/x/config.json; do
    [ -f "$HOME/jj-workspaces/shop-foo/$file" ]
    [ ! -L "$HOME/jj-workspaces/shop-foo/$file" ]
    [ "$(cat "$HOME/jj-workspaces/shop-foo/$file")" = "secret in $file" ]
  done
  for file in cache.tmp vendor/lib/x/other.txt notes.env; do
    [ ! -e "$HOME/jj-workspaces/shop-foo/$file" ]
  done
  for file in tracked.env build/out.js; do
    [ "$(cat "$HOME/jj-workspaces/shop-foo/$file")" = committed ]
  done
}

@test "create copies nothing for a listed file that is not ignored, even a fresh one jj has not tracked yet" {
  included_files_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  put_file "$HOME/dev/shop/fresh.env" "fresh"
  cd "$HOME/jj-workspaces/shop-a"
  jjw-cmd create b
  [ "$(cat "$HOME/jj-workspaces/shop-b/.env")" = "secret in .env" ]
  [ ! -e "$HOME/jj-workspaces/shop-b/fresh.env" ]
}

@test "create copies nothing, and does not fail, when the repo has no .worktreeinclude" {
  included_files_repo shop
  cd "$HOME/dev/shop"
  rm .worktreeinclude
  run --separate-stderr jjw-cmd create foo
  [ "$status" -eq 0 ]
  [ -d "$HOME/jj-workspaces/shop-foo" ]
  [ ! -e "$HOME/jj-workspaces/shop-foo/.env" ]
  [ ! -e "$HOME/jj-workspaces/shop-foo/config/secrets.json" ]
}

@test "create makes an ignored symlink that .worktreeinclude lists a symlink again, to a folder or to nothing" {
  git_repo shop
  repo=$HOME/dev/shop
  printf '%s\n' node_modules/ .env >"$repo/.gitignore"
  printf '%s\n' node_modules/ .env >"$repo/.worktreeinclude"
  in_sandbox git -C "$repo" add .gitignore .worktreeinclude
  in_sandbox git -C "$repo" commit -q -m ignore
  # As pnpm lays out node_modules: a package is a link into .pnpm.
  put_file "$repo/node_modules/.pnpm/left-pad@1.3.0/node_modules/left-pad/index.js" "module.exports = 1"
  ln -s .pnpm/left-pad@1.3.0/node_modules/left-pad "$repo/node_modules/left-pad"
  ln -s ../secrets/shop.env "$repo/.env"
  (cd "$repo" && in_sandbox jj git init --colocate)
  cd "$repo"
  run --separate-stderr jjw-cmd create foo
  [ "$status" -eq 0 ]
  workspace=$HOME/jj-workspaces/shop-foo
  [ "$(readlink "$workspace/node_modules/left-pad")" = .pnpm/left-pad@1.3.0/node_modules/left-pad ]
  [ "$(cat "$workspace/node_modules/left-pad/index.js")" = "module.exports = 1" ]
  [ ! -L "$workspace/node_modules/.pnpm/left-pad@1.3.0/node_modules/left-pad/index.js" ]
  [ "$(readlink "$workspace/.env")" = ../secrets/shop.env ]
}

@test "create in a jj repo with no git beside it makes the workspace, and says in one line that it copied nothing" {
  mkdir -p "$HOME/dev/shop"
  cd "$HOME/dev/shop"
  in_sandbox jj git init --no-colocate
  printf '%s\n' .env >.gitignore
  printf '%s\n' .env >.worktreeinclude
  echo SECRET=1 >.env
  in_sandbox jj commit -m 'ignore and include'
  run --separate-stderr jjw-cmd create foo
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-foo" ]
  [ -d "$HOME/jj-workspaces/shop-foo/.jj" ]
  [ ! -e "$HOME/jj-workspaces/shop-foo/.env" ]
  [ "$(grep -c 'worktreeinclude' <<<"$stderr")" -eq 1 ]
}

@test "create links the agent's local files from the default workspace, and not .helix" {
  local_files_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
  for file in .claude/settings.local.json .claude/notes CLAUDE.local.md; do
    [ "$(readlink "$HOME/jj-workspaces/shop-foo/$file")" = "$HOME/dev/shop/$file" ]
  done
  [ "$(cat "$HOME/jj-workspaces/shop-foo/.claude/notes/todo.md")" = "local .claude/notes/todo.md" ]
  [ ! -e "$HOME/jj-workspaces/shop-foo/.helix" ]
}

@test "create links nothing that is missing or not ignored" {
  local_files_repo shop
  cd "$HOME/dev/shop"
  rm -r .claude/notes
  printf '%s\n' .claude/settings.local.json .helix >.gitignore
  jjw-cmd create foo
  [ -L "$HOME/jj-workspaces/shop-foo/.claude/settings.local.json" ]
  [ ! -e "$HOME/jj-workspaces/shop-foo/.claude/notes" ]
  [ ! -e "$HOME/jj-workspaces/shop-foo/CLAUDE.local.md" ]
}

@test "create still links the other files when .claude is a symlink, which git won't look past" {
  local_files_repo shop
  cd "$HOME/dev/shop"
  mv .claude "$HOME/claude-folder"
  ln -s "$HOME/claude-folder" .claude
  printf '%s\n' .claude CLAUDE.local.md >.gitignore
  jjw-cmd create foo
  [ "$(readlink "$HOME/jj-workspaces/shop-foo/CLAUDE.local.md")" = "$HOME/dev/shop/CLAUDE.local.md" ]
}

@test "create from inside another workspace links the default workspace's files, not that workspace's links" {
  local_files_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  cd "$HOME/jj-workspaces/shop-a"
  jjw-cmd create b
  [ "$(readlink "$HOME/jj-workspaces/shop-b/CLAUDE.local.md")" = "$HOME/dev/shop/CLAUDE.local.md" ]
  [ "$(readlink "$HOME/jj-workspaces/shop-b/.claude/notes")" = "$HOME/dev/shop/.claude/notes" ]
}

@test "create keeps the copy, and does not fail, when .worktreeinclude lists a file the link rule covers" {
  local_files_repo shop
  cd "$HOME/dev/shop"
  echo CLAUDE.local.md >.worktreeinclude
  run --separate-stderr jjw-cmd create foo
  [ "$status" -eq 0 ]
  [ -f "$HOME/jj-workspaces/shop-foo/CLAUDE.local.md" ]
  [ ! -L "$HOME/jj-workspaces/shop-foo/CLAUDE.local.md" ]
  [ "$(cat "$HOME/jj-workspaces/shop-foo/CLAUDE.local.md")" = "local CLAUDE.local.md" ]
}
