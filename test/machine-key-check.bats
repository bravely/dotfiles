#!/usr/bin/env bats
#
# Tests for run_after_machine-key-check.sh, which has machine-key warn on every
# chezmoi apply when this Mac's key is close to the date sc_auth gives it. It runs
# straight from the repo, as chezmoi runs it, against a stand-in machine-key.

bats_require_minimum_version 1.5.0
load harness

run_script() { run in_sandbox sh "$REPO_ROOT/run_after_machine-key-check.sh"; }

# A machine-key in ~/.local/bin that records its arguments, says WARNING on stderr,
# and exits STATUS.
fake_machine_key() {
  cat >"$HOME/.local/bin/machine-key" <<SH
#!/bin/sh
echo "\$*" >>"$HOME/machine-key.calls"
echo WARNING >&2
exit ${1:-0}
SH
  chmod +x "$HOME/.local/bin/machine-key"
}

@test "runs machine-key check, and passes its warning through" {
  fake_machine_key
  run_script
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/machine-key.calls")" = check ]
  [ "$output" = WARNING ]
}

@test "never fails the apply, even when the check itself breaks" {
  fake_machine_key 1
  run_script
  [ "$status" -eq 0 ]
}

@test "does nothing before machine-key is installed" {
  rm -f "$HOME/.local/bin/machine-key"
  run_script
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
