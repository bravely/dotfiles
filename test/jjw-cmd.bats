#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. `jjw-cmd create`, `ls` and `rm` run against real jj and git in
# repositories built under the test's fake HOME; the assertions read what they left
# on disk, in jj's commits and workspace list and in git's worktree list, and what `ls`
# prints. The picker (bare `jjw-cmd`, or `cd`) runs on a terminal that expect types
# keys into, and its tests read the path it hands over, what it drew, and the same
# state. The last tests check what chezmoi installs for it.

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

# The content of FILE in the one commit of the jj repository the current directory is in that
# changes it, found whether or not any workspace still has that commit as its working copy.
recorded_content() {
  in_sandbox jj file show -r "files(\"$1\")" "$1"
}

# The folders that git lists as worktrees of the repository the current directory is in, sorted.
git_worktrees() {
  in_sandbox git worktree list --porcelain | sed -n 's/^worktree //p' | sort
}

# The change ids of the commits of the jj repository the current directory is in that change FILE.
commits_changing() {
  in_sandbox jj log --no-graph -r "files(\"$1\")" -T 'change_id ++ "\n"'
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

@test "help, --help and -h print the usage to stdout and succeed" {
  for arguments in help --help -h; do
    run --separate-stderr jjw-cmd $arguments
    [ "$status" -eq 0 ]
    [[ $output == "Usage: jjw-cmd create"*"jjw-cmd rm [--discard] [--missing-ok] <name-or-path>..."* ]] || false
    [ -z "$stderr" ]
  done
}

@test "c is short for create" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr jjw-cmd c foo
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-foo" ]
}

@test "create takes the argument after -- as the name, even one that starts with a dash" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr jjw-cmd create -- -wip
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop--wip" ]
  run --separate-stderr jjw-cmd create -r @- -- -r
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop--r" ]
  run --separate-stderr jjw-cmd create -- a b
  [ "$status" -eq 2 ]
  [ "$(workspace_names)" = "default
shop--r
shop--wip" ]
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

@test "rm and rm --discard both leave no git worktree entry behind" {
  colocated_repo shop
  cd "$HOME/dev/shop"
  jjw-cmd create a
  jjw-cmd create b
  [ "$(git_worktrees)" = "$HOME/dev/shop
$HOME/jj-workspaces/shop-a
$HOME/jj-workspaces/shop-b" ]
  jjw-cmd rm shop-a
  [ "$(git_worktrees)" = "$HOME/dev/shop
$HOME/jj-workspaces/shop-b" ]
  jjw-cmd rm --discard shop-b
  [ "$(git_worktrees)" = "$HOME/dev/shop" ]
  [[ $(in_sandbox git worktree list) != *prunable* ]] || false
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

# pick STEPS [NAME=value...] [ARGS...]: jjw-cmd ARGS (none, for the bare command) on a terminal
# that STEPS drive (see on_terminal), run the way the jjw function runs it, with JJW_CD_FD
# naming a pipe. Prints the path that jjw-cmd hands over on that pipe. What it drew on the
# terminal is in $HOME/screen. Environment words go to jjw-cmd, as for in_sandbox.
pick() {
  local steps=$1; shift
  local -a env_words=()
  while [[ ${1-} == [A-Za-z_]*=* ]]; do env_words+=("$1"); shift; done
  on_terminal "$steps" JJW_CD_FD=3 "${env_words[@]}" "$SUITE_HOME/.local/bin/jjw-cmd" "$@" 3>&1 >"$HOME/screen"
}

# Fails unless each row that `jjw-cmd ls` prints is on the screen the picker drew.
screen_shows_ls_rows() {
  local row
  jjw-cmd ls >"$HOME/rows" || return 1
  while IFS= read -r row; do
    grep -qF -- "$row" "$HOME/screen" || { echo "not on the screen: $row" >&2; return 1; }
  done <"$HOME/rows"
}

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

@test "a package.json in HOME, above the installed script, neither breaks jjw-cmd nor gets a deno.lock beside it" {
  # Deno looks for a project around the script it runs, and a package.json would make it look
  # for the script's npm imports in the node_modules beside it.
  printf '{}\n' >"$HOME/package.json"
  mkdir "$HOME/node_modules"
  colocated_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr in_sandbox "$HOME/.local/bin/jjw-cmd" ls
  [ "$status" -eq 0 ]
  [[ $output == *default* ]] || false
  # ls imports no npm package, so only the picker, which loads Inquirer, can show the break.
  run --separate-stderr on_terminal 'expect Workspaces; send q' "$HOME/.local/bin/jjw-cmd"
  [ "$status" -eq 0 ]
  [[ $output == *Workspaces* ]] || false
  [ ! -e "$HOME/deno.lock" ]
}

@test "create, ls and rm run with an empty Deno cache and no network, since only the picker needs Inquirer" {
  # What a machine that has never run the picker has: no npm packages cached.
  rm "$HOME/Library/Caches/deno/npm"
  colocated_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr jjw-cmd create a
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-a" ]
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 0 ]
  [[ $output == *shop-a* ]] || false
  run --separate-stderr jjw-cmd rm shop-a
  [ "$status" -eq 0 ]
  [ "$(workspace_names)" = default ]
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
  [ "$output" = "deno = 2.9.8
elixir = 1.20.5-otp-29
erlang = 29.1.3
go = 1.27.4
node = 26.5.1
postgres = 19.0
rust = 1.100.1" ]
}
