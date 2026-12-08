#!/usr/bin/env bats
#
# Tests for run_after_playwright-cli-skill.sh, which gives Claude Code the
# Playwright CLI's own skill on every chezmoi apply. It runs straight from the
# repo, as chezmoi runs it, against the stubbed playwright-cli.

bats_require_minimum_version 1.5.0
load harness

run_script() { run in_sandbox sh "$REPO_ROOT/run_after_playwright-cli-skill.sh"; }

skill=.claude/skills/playwright-cli/SKILL.md

@test "installs the skill for the whole user" {
  run_script
  [ "$status" -eq 0 ]
  [ "$(stub playwright-cli calls)" = "install --skills --global" ]
  [ -f "$HOME/$skill" ]
}

@test "reinstalls an installed skill, so it keeps up with the CLI's upgrades" {
  mkdir -p "$HOME/${skill%/*}"
  echo 'an earlier version' >"$HOME/$skill"
  run_script
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/$skill")" = 'the playwright-cli skill' ]
}

@test "does nothing before playwright-cli is installed, so a new machine's first apply passes" {
  hide playwright-cli
  run_script
  [ "$status" -eq 0 ]
  [ -z "$(stub playwright-cli calls)" ]
  [ ! -e "$HOME/$skill" ]
}

@test "fails when playwright-cli cannot install the skill, so the apply fails" {
  stub playwright-cli fail 'install' 1 'EACCES: permission denied'
  run_script
  [ "$status" -eq 1 ]
}
