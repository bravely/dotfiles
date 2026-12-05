#!/usr/bin/env bats
#
# Tests for run_after_claude-rc-jake-mode.sh, which keeps a Remote Control server
# running for ~/dev/jake-mode on every apply. It runs straight from the repo, as
# chezmoi runs it, and calls the real claude-rc as chezmoi installs it, against the
# stubbed launchctl and claude.

bats_require_minimum_version 1.5.0
load harness

JAKE_MODE_LABEL=com.bravely.claude-remote-control.dev-jake-mode

setup() {
  sandbox_init
  JAKE_MODE=$HOME/dev/jake-mode
  mkdir -p "$JAKE_MODE"
  in_sandbox git -C "$JAKE_MODE" init -q
  in_sandbox git -C "$JAKE_MODE" commit -q --allow-empty -m init
}

# ready: the two one-time prompts are done: jake-mode is trusted and Remote Control
# is enabled on this Mac.
ready() {
  jq -n --arg d "$JAKE_MODE" \
    '{remoteDialogSeen: true, projects: {($d): {hasTrustDialogAccepted: true}}}' \
    >"$HOME/.claude.json"
}

run_script() { run in_sandbox sh "$REPO_ROOT/run_after_claude-rc-jake-mode.sh"; }

jake_mode_plist() { echo "$HOME/Library/LaunchAgents/$JAKE_MODE_LABEL.plist"; }

@test "serves jake-mode once both one-time prompts are done" {
  ready
  run_script
  [ "$status" -eq 0 ]
  [ "$(plutil -extract WorkingDirectory raw -o - "$(jake_mode_plist)")" = "$JAKE_MODE" ]
  stub launchctl calls | grep -qx "bootstrap gui/$(id -u) $(jake_mode_plist)"
}

@test "before the one-time prompts are done, says what is missing and lets the apply pass" {
  echo '{}' >"$HOME/.claude.json"
  run_script
  [ "$status" -eq 0 ]
  [[ $output == *"hasn't been trusted yet; run 'claude' there once"* ]] || false
  [[ $output == *'skipped'* ]] || false
  [ ! -e "$(jake_mode_plist)" ]
}

@test "on a new machine's first apply, before brew bundle installs jq, the apply passes" {
  ready
  hide jq
  run_script
  [ "$status" -eq 0 ]
  [[ $output == *'jq is not installed'* ]] || false
  [ ! -e "$(jake_mode_plist)" ]
}
