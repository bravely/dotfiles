#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# jjw-cmd's command line: usage, the short name, options, and handing the path over on JJW_CD_FD.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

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
