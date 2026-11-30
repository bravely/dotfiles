#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. `jjw-cmd create` and `jjw-cmd ls` run against real jj and git in
# repositories built under the test's fake HOME; the assertions read what `create` left
# on disk and what `jj workspace list` says, and what `ls` prints. The last tests check
# what chezmoi installs for it.

bats_require_minimum_version 1.5.0
load harness

setup() {
  sandbox_init
  # jj will not make commits without an identity.
  in_sandbox jj config set --user user.name "Test User"
  in_sandbox jj config set --user user.email test@dotfiles.test
}

# git_repo NAME: ~/dev/NAME, a git repository with one commit, and no jj.
git_repo() {
  mkdir -p "$HOME/dev/$1"
  in_sandbox git -C "$HOME/dev/$1" init -q || return 1
  in_sandbox git -C "$HOME/dev/$1" commit -q --allow-empty -m init || return 1
}

# colocated_repo NAME: ~/dev/NAME, a git repository that jj has taken over.
colocated_repo() {
  git_repo "$1" || return 1
  (cd "$HOME/dev/$1" && in_sandbox jj git init --colocate) || return 1
}

# put_file PATH CONTENT: PATH, made with its parent directories, holding CONTENT.
put_file() {
  mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" >"$1"
}

# included_files_repo NAME: a colocated repo with a .gitignore and a .worktreeinclude,
# and these files, each holding "secret in <its path>" unless noted:
#   ignored and listed:   .env  config/secrets.json  sub/.env.local  vendor/lib/x/config.json
#   ignored, not listed:  cache.tmp  vendor/lib/x/other.txt
#   listed, not ignored:  notes.env
#   listed and ignored, but tracked (committed with add -f), then edited so that it holds
#   "edited" while the commit holds "committed":  tracked.env  build/out.js
included_files_repo() {
  local repo=$HOME/dev/$1 file
  git_repo "$1" || return 1
  printf '%s\n' .env '.env.*' config/secrets.json vendor/ build/ tracked.env '*.tmp' >"$repo/.gitignore"
  printf '%s\n' .env '.env.*' '*.env' config/secrets.json 'vendor/**/config.json' build/ >"$repo/.worktreeinclude"
  for file in tracked.env build/out.js; do put_file "$repo/$file" committed; done
  in_sandbox git -C "$repo" add -f .gitignore .worktreeinclude tracked.env build/out.js || return 1
  in_sandbox git -C "$repo" commit -q -m "ignore and include" || return 1
  for file in .env config/secrets.json sub/.env.local vendor/lib/x/config.json cache.tmp vendor/lib/x/other.txt notes.env; do
    put_file "$repo/$file" "secret in $file"
  done
  (cd "$repo" && in_sandbox jj git init --colocate) || return 1
  for file in tracked.env build/out.js; do put_file "$repo/$file" edited; done
}

# local_files_repo NAME: a colocated repo whose .gitignore covers the files an agent keeps
# to itself, all of which exist: .claude/settings.local.json, .claude/notes/todo.md,
# CLAUDE.local.md and .helix/config.toml.
local_files_repo() {
  local repo=$HOME/dev/$1 file
  git_repo "$1" || return 1
  printf '%s\n' .claude/settings.local.json .claude/notes CLAUDE.local.md .helix >"$repo/.gitignore"
  in_sandbox git -C "$repo" add .gitignore || return 1
  in_sandbox git -C "$repo" commit -q -m ignore || return 1
  for file in .claude/settings.local.json .claude/notes/todo.md CLAUDE.local.md .helix/config.toml; do
    put_file "$repo/$file" "local $file"
  done
  (cd "$repo" && in_sandbox jj git init --colocate) || return 1
}

# forked_repo NAME: like colocated_repo, with two commits on top of the first, one each on
# branches left and right, and right checked out. Sets LEFT_COMMIT and RIGHT_COMMIT.
forked_repo() {
  git_repo "$1" || return 1
  local branch
  for branch in left right; do
    in_sandbox git -C "$HOME/dev/$1" switch -q -c "$branch" main || return 1
    in_sandbox git -C "$HOME/dev/$1" commit -q --allow-empty -m "$branch" || return 1
  done
  LEFT_COMMIT=$(in_sandbox git -C "$HOME/dev/$1" rev-parse left) || return 1
  RIGHT_COMMIT=$(in_sandbox git -C "$HOME/dev/$1" rev-parse right) || return 1
  (cd "$HOME/dev/$1" && in_sandbox jj git init --colocate) || return 1
}

# The commit ids of the parents of the working copy of the workspace in the current
# directory, sorted.
parent_commits() {
  in_sandbox jj log --no-graph -r '@-' -T 'commit_id ++ "\n"' | sort
}

# The names of the workspaces of the jj repository the current directory is in, sorted.
workspace_names() {
  in_sandbox jj workspace list -T 'name ++ "\n"' | sort
}

# The short change id of revision REV, as seen from the workspace in the current directory.
change_id() {
  in_sandbox jj log --no-graph -r "$1" -T 'change_id.short(8)'
}

# describe_in DIR MESSAGE: sets the description of the working copy of the workspace at DIR.
describe_in() {
  (cd "$1" && in_sandbox jj describe -m "$2")
}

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

@test "create -r makes the given revision the parent of the new working copy" {
  forked_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo -r "$LEFT_COMMIT"
  cd "$HOME/jj-workspaces/shop-foo"
  [ "$(parent_commits)" = "$LEFT_COMMIT" ]
}

@test "create passes every -r through, wherever it sits among the arguments" {
  forked_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create -r "$LEFT_COMMIT" bar -r "$RIGHT_COMMIT"
  cd "$HOME/jj-workspaces/shop-bar"
  [ "$(parent_commits)" = "$(printf '%s\n' "$LEFT_COMMIT" "$RIGHT_COMMIT" | sort)" ]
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

@test "create copies the ignored files that .worktreeinclude lists, nested ones included" {
  included_files_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
  for file in .env config/secrets.json sub/.env.local vendor/lib/x/config.json; do
    [ -f "$HOME/jj-workspaces/shop-foo/$file" ]
    [ ! -L "$HOME/jj-workspaces/shop-foo/$file" ]
    [ "$(cat "$HOME/jj-workspaces/shop-foo/$file")" = "secret in $file" ]
  done
}

@test "create copies nothing that is unlisted, not ignored, or tracked" {
  included_files_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create foo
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

@test "create with JJW_CD_FD set writes the path to that descriptor and leaves stdout empty" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  # The way the shell wrapper runs it: the descriptor is the pipe a command substitution reads.
  from_descriptor=$(in_sandbox JJW_CD_FD=7 jjw-cmd create foo 7>&1 1>"$HOME/stdout" 2>"$HOME/stderr")
  [ "$from_descriptor" = "$HOME/jj-workspaces/shop-foo" ]
  [ ! -s "$HOME/stdout" ]
  [ -d "$HOME/jj-workspaces/shop-foo/.jj" ]
}

@test "an unknown subcommand prints usage to stderr and fails" {
  run --separate-stderr jjw-cmd frobnicate
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [[ $stderr == *"Usage: jjw-cmd create"* ]] || false
}

@test "c is short for create" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr jjw-cmd c foo
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-foo" ]
}

@test "create rejects an unknown option, a second name and a -r with no revset, and makes nothing" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  for arguments in "--bogus" "foo bar" "foo -r"; do
    run --separate-stderr jjw-cmd create $arguments
    [ "$status" -ne 0 ]
    [ -z "$output" ]
    [[ $stderr == *"Usage: jjw-cmd create"* ]] || false
  done
  [ "$(workspace_names)" = default ]
}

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

@test "chezmoi installs jjw-cmd as an executable in ~/.local/bin" {
  [ -x "$HOME/.local/bin/jjw-cmd" ]
}

@test "mise config: parses as TOML and lists deno, which jjw-cmd runs on, besides the tools it already had" {
  chezmoi_config
  chezmoi_apply "$HOME/.config/mise/config.toml"
  run in_sandbox chezmoi execute-template \
    '{{ $c := include (joinPath .chezmoi.homeDir ".config/mise/config.toml") | fromToml }}{{ range $tool, $version := $c.tools }}{{ $tool }} = {{ $version }}{{ "\n" }}{{ end }}'
  [ "$status" -eq 0 ]
  [ "$output" = "deno = latest
elixir = latest
erlang = latest
go = latest
node = 26.5.1
postgres = latest
rust = latest" ]
}
