#!/usr/bin/env bats
#
# Tests for run_after_brewfile-check.sh, which on every chezmoi apply lists the
# packages in ~/Brewfile that aren't installed. It runs straight from the repo, as chezmoi
# runs it, against the stubbed brew.

bats_require_minimum_version 1.5.0
load harness

run_script() { run in_sandbox sh "$REPO_ROOT/run_after_brewfile-check.sh"; }

@test "lists all brew says the Brewfile still needs, and the command that installs it" {
  stub brew missing <<'MISSING'
Cask google-chrome needs to be installed.
Tap oven-sh/bun needs to be tapped.
Formula vale needs to be installed.
MISSING
  run_script
  [ "$status" -eq 0 ]
  [ "$output" = "This Mac is behind ~/Brewfile:
  Cask google-chrome needs to be installed.
  Tap oven-sh/bun needs to be tapped.
  Formula vale needs to be installed.
To catch up: brew bundle --file=~/Brewfile --no-upgrade" ]
}

@test "says nothing when everything in the Brewfile is installed" {
  run_script
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "does nothing before Homebrew is installed" {
  hide brew
  run_script
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "keeps brew from updating itself first, which would put a download in every apply" {
  run_script
  [ "$(stub brew updates)" = 0 ]
}

@test "shows brew's own error when the check itself breaks, without failing the apply" {
  stub brew fail 'bundle check' 1 'Error: No Brewfile found'
  run_script
  [ "$status" -eq 0 ]
  [ "$output" = "brew bundle check failed:
Error: No Brewfile found" ]
}
