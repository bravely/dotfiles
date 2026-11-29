#!/usr/bin/env bats
#
# Tests for the `jjw` zsh function (dot_oh-my-zsh/custom/jjw.zsh), which runs jjw-cmd and
# turns the path it hands back into a cd. jjw-cmd is a stub that records its arguments
# (space-joined) and writes a chosen path to the descriptor named by JJW_CD_FD.

bats_require_minimum_version 1.5.0
load harness

setup() {
  sandbox_init
  chezmoi_config
  chezmoi_apply "$HOME/.oh-my-zsh/custom/jjw.zsh"
  cat >"$HOME/.local/bin/jjw-cmd" <<'STUB'
#!/bin/sh
printf '%s' "$*" >"$HOME/jjw-cmd.args"
printf '%s' "${JJW_CD_FD-unset}" >"$HOME/jjw-cmd.fd"
[ -z "${JJW_CD_FD-}" ] || [ -z "${STUB_CD_PATH-}" ] || eval "printf %s \"\$STUB_CD_PATH\" >&$JJW_CD_FD"
echo "stub stdout"
exit "${STUB_EXIT-0}"
STUB
  chmod +x "$HOME/.local/bin/jjw-cmd"
  mkdir -p "$HOME/jj-workspaces/shop-foo"
}

# jjw ARGS...: a zsh that has sourced jjw.zsh, runs jjw with ARGS, and reports where it
# ended up. Environment words in front of the arguments, as for in_sandbox, reach jjw-cmd.
jjw() {
  local -a env_words=()
  while [[ ${1-} == [A-Za-z_]*=* ]]; do env_words+=("$1"); shift; done
  in_sandbox "${env_words[@]}" zsh -c '. "$HOME/.oh-my-zsh/custom/jjw.zsh"; jjw "$@"; rc=$?; echo "ended in $PWD"; exit $rc' jjw "$@"
}

@test "jjw create NAME ends with the shell in the path jjw-cmd hands back" {
  run --separate-stderr jjw STUB_CD_PATH="$HOME/jj-workspaces/shop-foo" create foo
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/jjw-cmd.args")" = "create foo" ]
  [[ $output == *"ended in $HOME/jj-workspaces/shop-foo" ]] || false
}

@test "jjw c NAME, bare jjw and jjw cd each end in the path jjw-cmd hands back, and pass their arguments on" {
  for arguments in "c foo" "" "cd"; do
    run --separate-stderr jjw STUB_CD_PATH="$HOME/jj-workspaces/shop-foo" $arguments
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/jjw-cmd.args")" = "$arguments" ]
    [[ $output == *"ended in $HOME/jj-workspaces/shop-foo" ]] || false
  done
}

@test "any other subcommand runs jjw-cmd as it is: no descriptor, output on stdout, no cd" {
  run --separate-stderr jjw STUB_CD_PATH="$HOME/jj-workspaces/shop-foo" ls --long
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/jjw-cmd.args")" = "ls --long" ]
  [ "$(cat "$HOME/jjw-cmd.fd")" = unset ]
  [ "$output" = "stub stdout
ended in $HOME" ]
}

@test "jjw stays where it is, and fails, when jjw-cmd fails" {
  run --separate-stderr jjw STUB_EXIT=3 c foo
  [ "$status" -eq 3 ]
  [[ $output == *"ended in $HOME" ]] || false
}
