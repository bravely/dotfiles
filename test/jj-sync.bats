#!/usr/bin/env bats
#
# Tests for jj-sync, the script behind `jj sync`, as chezmoi installs it. It runs against
# real jj and git, with a bare repository standing in for GitHub. The helpers are in
# jj-sync.bash.

bats_require_minimum_version 1.5.0
load harness
load jj-sync

@test "work on a PR's bookmark ends up on that bookmark after GitHub rebases it" {
  stack_repo
  work_on pr-b w
  github_merges_bottom

  run jj-sync
  [ "$status" -eq 0 ]
  [ "$(parent_of w)" = "b pr-b" ]
  [ "$(parent_of b)" = "a (#1) main" ]
  [ "$(files_in w)" = "a b base w " ]
}

@test "work on the merged PR's bookmark, whose branch GitHub deleted, ends up on trunk" {
  stack_repo
  work_on pr-a x
  github_merges_bottom

  run jj-sync
  [ "$status" -eq 0 ]
  [[ $output == *"pr-a is gone"* ]] || false
  [ "$(parent_of x)" = "a (#1) main" ]
  [ "$(files_in x)" = "a base x " ]
}

@test "work with two bookmarks below it stays where it is, with a message, and other work still moves" {
  stack_repo
  in_sandbox jj bookmark create --quiet extra -r pr-b
  work_on pr-b y
  work_on pr-a x
  github_merges_bottom

  run jj-sync
  [ "$status" -eq 0 ]
  [[ $output == *"skipping"*"extra"*"pr-b"* ]] || false
  [ "$(parent_of y)" = "b extra" ]
  [ "$(parent_of x)" = "a (#1) main" ]
}

@test "work on trunk ends up on the new trunk after someone else pushes to it" {
  stack_repo
  work_on main t
  echo theirs >"$HOME/seed/theirs"
  in_sandbox git -C "$HOME/seed" add theirs
  in_sandbox git -C "$HOME/seed" commit -q -m theirs
  in_sandbox git -C "$HOME/seed" push -q origin main

  run jj-sync
  [ "$status" -eq 0 ]
  [ "$(parent_of t)" = "theirs main" ]
}

@test "a failed fetch fails jj sync and moves nothing" {
  stack_repo
  work_on pr-b w
  mv "$HOME/github.git" "$HOME/github-gone.git"

  run jj-sync
  [ "$status" -ne 0 ]
  [ "$(parent_of w)" = "b pr-b" ]
}

@test "work in another workspace moves too" {
  stack_repo
  in_sandbox jj workspace add --quiet -r pr-b "$HOME/other"
  (cd "$HOME/other" && echo v >v && in_sandbox jj describe --quiet -m v)
  github_merges_bottom

  run jj-sync
  [ "$status" -eq 0 ]
  [ "$(parent_of v)" = "b pr-b" ]
}
