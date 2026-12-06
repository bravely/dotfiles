#!/usr/bin/env bats
#
# Tests for the chezmoi templates: .chezmoi.toml.tmpl, Brewfile.tmpl, dot_gitconfig.tmpl,
# dot_config/git/allowed_signers.tmpl, dot_config/jj/config.toml.tmpl, dot_config/starship.toml.tmpl, dot_zshrc.tmpl and
# run_after_link-jake-mode.sh.tmpl. The real chezmoi renders them from this repo,
# for a work and a personal answer, inside the sandbox: its config, state and
# destination are all under the test's fake HOME, and externals and scripts never run
# (chezmoi_apply).

bats_require_minimum_version 1.5.0
load harness

# init_machine EMAIL work|personal: what answering the prompts on a new machine does.
# Prompts are answered by their text, which is how chezmoi takes them non-interactively.
init_machine() {
  chezmoi_source
  in_sandbox chezmoi init \
    --promptString "Email address=$1" \
    --promptChoice "Is this a work or personal machine=$2"
}

# A key of the data chezmoi has for this machine.
machine_data() { in_sandbox chezmoi data --format=json | jq -r ".$1"; }

# Brewfile entries (brew, cask, tap, ...) one per line, sorted, from files or stdin.
entries() { grep -hE '^[a-z]+ "' "$@" | sort -u; }

@test "init records the email and a work machine type" {
  init_machine jake@work.test work
  [ "$(machine_data email)" = jake@work.test ]
  [ "$(machine_data machineType)" = work ]
}

@test "init records a personal machine type" {
  init_machine jake@home.test personal
  [ "$(machine_data machineType)" = personal ]
}

@test "init on a configured machine keeps the answers it has instead of asking again" {
  init_machine jake@work.test work
  init_machine other@home.test personal
  [ "$(machine_data email)" = jake@work.test ]
  [ "$(machine_data machineType)" = work ]
}

@test "Brewfile: a work machine gets the common and work lists and nothing only the personal list has" {
  chezmoi_config machineType=work
  run render Brewfile.tmpl
  [ "$status" -eq 0 ]
  rendered=$(entries <<<"$output")
  [ -z "$(comm -23 <(entries "$REPO_ROOT"/.chezmoitemplates/Brewfile.common "$REPO_ROOT"/.chezmoitemplates/Brewfile.work) <(echo "$rendered"))" ]
  personal_only=$(comm -23 <(entries "$REPO_ROOT"/.chezmoitemplates/Brewfile.personal) <(entries "$REPO_ROOT"/.chezmoitemplates/Brewfile.common "$REPO_ROOT"/.chezmoitemplates/Brewfile.work))
  [ -z "$(comm -12 <(echo "$personal_only") <(echo "$rendered"))" ]
}

@test "Brewfile: a personal machine gets the common and personal lists and nothing only the work list has" {
  chezmoi_config machineType=personal
  run render Brewfile.tmpl
  [ "$status" -eq 0 ]
  rendered=$(entries <<<"$output")
  [ -z "$(comm -23 <(entries "$REPO_ROOT"/.chezmoitemplates/Brewfile.common "$REPO_ROOT"/.chezmoitemplates/Brewfile.personal) <(echo "$rendered"))" ]
  work_only=$(comm -23 <(entries "$REPO_ROOT"/.chezmoitemplates/Brewfile.work) <(entries "$REPO_ROOT"/.chezmoitemplates/Brewfile.common "$REPO_ROOT"/.chezmoitemplates/Brewfile.personal))
  [ -z "$(comm -12 <(echo "$work_only") <(echo "$rendered"))" ]
}

@test "Brewfile: a checkout with Claude worktrees in it renders its own lists, not a worktree's" {
  checkout=$SANDBOX/checkout
  mkdir -p "$checkout/.claude/worktrees/stale/.chezmoitemplates"
  cp -R "$REPO_ROOT"/Brewfile.tmpl "$REPO_ROOT"/.chezmoitemplates "$checkout/"
  echo 'brew "only-in-the-worktree"' >"$checkout/.claude/worktrees/stale/.chezmoitemplates/Brewfile.common"
  chezmoi_config source="$checkout" machineType=personal
  run render Brewfile.tmpl
  [ "$status" -eq 0 ]
  [ "$(entries <<<"$output")" = "$(entries "$REPO_ROOT"/.chezmoitemplates/Brewfile.common "$REPO_ROOT"/.chezmoitemplates/Brewfile.personal)" ]
}

@test "Brewfile: chezmoi apply from a checkout with Claude worktrees in it writes its own lists" {
  checkout=$SANDBOX/checkout
  mkdir -p "$checkout/.claude/worktrees/stale/.chezmoitemplates"
  cp -R "$REPO_ROOT"/Brewfile.tmpl "$REPO_ROOT"/.chezmoitemplates "$checkout/"
  echo 'brew "only-in-the-worktree"' >"$checkout/.claude/worktrees/stale/.chezmoitemplates/Brewfile.common"
  chezmoi_config source="$checkout" machineType=personal
  chezmoi_apply "$HOME/Brewfile"
  [ "$(entries "$HOME/Brewfile")" = "$(entries "$REPO_ROOT"/.chezmoitemplates/Brewfile.common "$REPO_ROOT"/.chezmoitemplates/Brewfile.personal)" ]
}

@test "gitconfig: git accepts it and it carries the machine's email, for both answers" {
  for machine in work personal; do
    chezmoi_config machineType=$machine email="jake@$machine.test"
    render dot_gitconfig.tmpl >"$HOME/rendered.gitconfig"
    run in_sandbox git config --file "$HOME/rendered.gitconfig" user.email
    [ "$status" -eq 0 ]
    [ "$output" = "jake@$machine.test" ]
  done
}

@test "gitconfig: signs with ssh keys checked against the allowed_signers file in this home" {
  chezmoi_config
  render dot_gitconfig.tmpl >"$HOME/rendered.gitconfig"
  run in_sandbox git config --file "$HOME/rendered.gitconfig" gpg.format
  [ "$output" = ssh ]
  run in_sandbox git config --file "$HOME/rendered.gitconfig" gpg.ssh.allowedSignersFile
  [ "$output" = "$HOME/.config/git/allowed_signers" ]
}

# Override data for chezmoi execute-template: this machine is HOST, and the machine-key
# data has ENTRIES (a JSON object of entry names to entries). Machine names here are
# made up, so the repo's own entries for real machines never decide a test.
as_machine() { printf '{"chezmoi": {"hostname": "%s"}, "machineKeys": %s}' "$1" "${2:-$NO_KEYS}"; }
# The same, on WSL2 under Windows.
as_wsl_machine() {
  printf '{"chezmoi": {"hostname": "%s", "os": "linux", "kernel": {"osrelease": "6.6.87.2-microsoft-standard-WSL2"}}, "machineKeys": %s}' "$1" "${2:-$NO_KEYS}"
}
# KEY_JSON with a revoked date added to its one entry.
revoked() { jq -c 'map_values(. + {"revoked": "2026-12-06"})' <<<"$1"; }

NO_KEYS='{}'
MAC_KEY='{"tokyo-3-2026-12-05": {"machine": "tokyo-3", "publicKey": "sk-ecdsa-sha2-nistp256@openssh.com AAAAmac", "keyFile": ".ssh/id_ecdsa_sk_rk_github-tokyo-3", "secureEnclave": true, "created": "2026-12-05"}}'
MAC_KEY_REPLACED='{"tokyo-3-2027-11-20": {"machine": "tokyo-3", "publicKey": "sk-ecdsa-sha2-nistp256@openssh.com AAAAnew", "keyFile": ".ssh/id_ecdsa_sk_rk_github-tokyo-3-2027-11-20", "secureEnclave": true, "created": "2027-11-20"}}'
WSL_KEY='{"nerv-2026-12-05": {"machine": "nerv", "publicKey": "ssh-ed25519 AAAAwsl", "keyFile": ".ssh/id_ed25519_github-nerv", "secureEnclave": false, "created": "2026-12-05"}}'
SHARED_KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFO9fZ9+ST3WSFxlfTaIr1MIDLxT3OQFmsnd/Lw0zWBh'

# gitconfig KEY: KEY from the gitconfig rendered at $HOME/rendered.gitconfig.
gitconfig() { in_sandbox git config --file "$HOME/rendered.gitconfig" "$1"; }

@test "gitconfig: a Mac with its own key signs with it through ssh-keygen-sk" {
  chezmoi_config
  render dot_gitconfig.tmpl --override-data "$(as_machine tokyo-3 "$MAC_KEY")" >"$HOME/rendered.gitconfig"
  [ "$(gitconfig user.signingkey)" = "$HOME/.ssh/id_ecdsa_sk_rk_github-tokyo-3" ]
  [ "$(gitconfig gpg.ssh.program)" = "$HOME/.local/bin/ssh-keygen-sk" ]
}

@test "gitconfig: a WSL machine with its own key signs with plain ssh-keygen and pushes with Linux's ssh" {
  chezmoi_config
  render dot_gitconfig.tmpl --override-data "$(as_wsl_machine nerv "$WSL_KEY")" >"$HOME/rendered.gitconfig"
  [ "$(gitconfig user.signingkey)" = "$HOME/.ssh/id_ed25519_github-nerv" ]
  [ "$(gitconfig gpg.ssh.program)" = ssh-keygen ]
  run gitconfig core.sshCommand
  [ "$status" -eq 1 ]
}

@test "gitconfig: a machine with no key of its own, or a revoked one, signs with the shared key through 1Password" {
  chezmoi_config
  for data in "$(as_machine tokyo-3)" "$(as_machine tokyo-3 "$(revoked "$MAC_KEY")")"; do
    render dot_gitconfig.tmpl --override-data "$data" >"$HOME/rendered.gitconfig"
    [ "$(gitconfig user.signingkey)" = "$SHARED_KEY" ]
    [ "$(gitconfig gpg.ssh.program)" = /Applications/1Password.app/Contents/MacOS/op-ssh-sign ]
  done
  render dot_gitconfig.tmpl --override-data "$(as_wsl_machine nerv)" >"$HOME/rendered.gitconfig"
  [ "$(gitconfig gpg.ssh.program)" = /mnt/c/Users/Jake/AppData/Local/1Password/app/8/op-ssh-sign-wsl ]
  [ "$(gitconfig core.sshCommand)" = ssh.exe ]
}

@test "gitconfig: a Mac whose old key was revoked and replaced signs with the new one" {
  chezmoi_config
  keys=$(jq -cs '.[0] + .[1]' <<<"$(revoked "$MAC_KEY") $MAC_KEY_REPLACED")
  render dot_gitconfig.tmpl --override-data "$(as_machine tokyo-3 "$keys")" >"$HOME/rendered.gitconfig"
  [ "$(gitconfig user.signingkey)" = "$HOME/.ssh/id_ecdsa_sk_rk_github-tokyo-3-2027-11-20" ]
}

@test "allowed_signers: the shared key is trusted for the machine's email" {
  chezmoi_config email=jake@work.test
  run render dot_config/git/allowed_signers.tmpl --override-data "$(as_machine tokyo-3)"
  [ "$status" -eq 0 ]
  grep -qxF "jake@work.test namespaces=\"git\" $SHARED_KEY" <<<"$output"
}

@test "allowed_signers: every machine's own key is trusted for the email, on every machine" {
  chezmoi_config email=jake@work.test
  keys=$(jq -cs 'add' <<<"$MAC_KEY $WSL_KEY")
  run render dot_config/git/allowed_signers.tmpl --override-data "$(as_machine some-other-mac "$keys")"
  [ "$status" -eq 0 ]
  grep -qxF 'jake@work.test namespaces="git" sk-ecdsa-sha2-nistp256@openssh.com AAAAmac' <<<"$output"
  grep -qxF 'jake@work.test namespaces="git" ssh-ed25519 AAAAwsl' <<<"$output"
  grep -qxF "jake@work.test namespaces=\"git\" $SHARED_KEY" <<<"$output"
}

@test "allowed_signers: a revoked machine's key verifies only signatures from before the day it was revoked" {
  chezmoi_config email=jake@work.test
  run render dot_config/git/allowed_signers.tmpl --override-data "$(as_machine some-other-mac "$(revoked "$MAC_KEY")")"
  [ "$status" -eq 0 ]
  grep -qxF 'jake@work.test namespaces="git",valid-before="20261206" sk-ecdsa-sha2-nistp256@openssh.com AAAAmac' <<<"$output"
}

@test "jj config: parses as TOML, carries the machine's email and Jake's name, and updates a stale workspace by itself, for both answers" {
  for machine in work personal; do
    chezmoi_config machineType=$machine email="jake@$machine.test"
    render dot_config/jj/config.toml.tmpl >"$HOME/rendered.jj.toml"
    run in_sandbox chezmoi execute-template \
      '{{ $c := include (joinPath .chezmoi.homeDir "rendered.jj.toml") | fromToml }}{{ $c.user.name }} <{{ $c.user.email }}> auto-update-stale={{ index $c.snapshot "auto-update-stale" }}'
    [ "$status" -eq 0 ]
    [ "$output" = "Jake Demarest-Mays <jake@$machine.test> auto-update-stale=true" ]
  done
}

# jjconfig KEY: what jj itself reads for KEY from $HOME/rendered.jj.toml, or nothing.
jjconfig() { in_sandbox JJ_CONFIG="$HOME/rendered.jj.toml" jj config get "$1" 2>/dev/null; }

@test "jj config: a Mac with its own key signs every commit of mine as it's written, through ssh-keygen-sk" {
  chezmoi_config
  render dot_config/jj/config.toml.tmpl --override-data "$(as_machine tokyo-3 "$MAC_KEY")" >"$HOME/rendered.jj.toml"
  [ "$(jjconfig signing.behavior)" = own ]
  [ "$(jjconfig signing.key)" = "$HOME/.ssh/id_ecdsa_sk_rk_github-tokyo-3" ]
  [ "$(jjconfig signing.backends.ssh.program)" = "$HOME/.local/bin/ssh-keygen-sk" ]
}

@test "jj config: a machine with its own key still signs at push what it wrote before it had one" {
  chezmoi_config
  for data in "$(as_machine tokyo-3 "$MAC_KEY")" "$(as_wsl_machine nerv "$WSL_KEY")"; do
    render dot_config/jj/config.toml.tmpl --override-data "$data" >"$HOME/rendered.jj.toml"
    [ "$(jjconfig revsets.git-sign-on-push)" = '~signed() & mine()' ]
  done
}

@test "jj config: a WSL machine with its own key signs with plain ssh-keygen" {
  chezmoi_config
  render dot_config/jj/config.toml.tmpl --override-data "$(as_wsl_machine nerv "$WSL_KEY")" >"$HOME/rendered.jj.toml"
  [ "$(jjconfig signing.behavior)" = own ]
  [ "$(jjconfig signing.key)" = "$HOME/.ssh/id_ed25519_github-nerv" ]
  [ "$(jjconfig signing.backends.ssh.program)" = ssh-keygen ]
}

@test "jj config: a machine with no key of its own, or a revoked one, signs at push with the shared key through 1Password" {
  chezmoi_config
  for data in "$(as_machine tokyo-3)" "$(as_machine tokyo-3 "$(revoked "$MAC_KEY")")"; do
    render dot_config/jj/config.toml.tmpl --override-data "$data" >"$HOME/rendered.jj.toml"
    [ "$(jjconfig signing.behavior)" = drop ]
    [ "$(jjconfig signing.key)" = "$SHARED_KEY" ]
    [ "$(jjconfig signing.backends.ssh.program)" = /Applications/1Password.app/Contents/MacOS/op-ssh-sign ]
    [ "$(jjconfig revsets.git-sign-on-push)" = '~signed() & mine()' ]
  done
}

@test "jj config: jj restack moves a stack onto trunk and drops the change trunk already has from a squash merge" {
  chezmoi_config
  mkdir -p "$HOME/.config/jj"
  render dot_config/jj/config.toml.tmpl >"$HOME/.config/jj/config.toml"
  mkdir "$HOME/repo" && cd "$HOME/repo"
  in_sandbox jj git init --quiet
  in_sandbox jj config set --repo 'revset-aliases."trunk()"' main
  echo base >base
  in_sandbox jj commit --quiet -m base
  in_sandbox jj bookmark create --quiet main -r @-
  for change in a b c; do
    echo "$change" >"$change"
    in_sandbox jj commit --quiet -m "$change"
  done
  # GitHub's squash merge of a: a new commit on main with a's changes and none of its ancestry.
  in_sandbox jj new --quiet main
  echo a >a
  in_sandbox jj commit --quiet -m "a, squashed"
  in_sandbox jj bookmark set --quiet main -r @-
  in_sandbox jj edit --quiet 'description(exact:"c\n")'

  run in_sandbox jj restack
  [ "$status" -eq 0 ]
  run in_sandbox jj log --no-graph -r 'main::' -T 'description.first_line() ++ "\n"'
  [ "$output" = "c
b
a, squashed" ]
  run in_sandbox jj log --no-graph -r 'description(exact:"a\n")' -T 'description'
  [ -z "$output" ]
}

@test "jj config: after a squash merge of a PR of several commits, abandoning them first lets jj restack move the rest cleanly" {
  chezmoi_config
  mkdir -p "$HOME/.config/jj"
  render dot_config/jj/config.toml.tmpl >"$HOME/.config/jj/config.toml"
  mkdir "$HOME/repo" && cd "$HOME/repo"
  in_sandbox jj git init --quiet
  in_sandbox jj config set --repo 'revset-aliases."trunk()"' main
  echo base >base
  in_sandbox jj commit --quiet -m base
  in_sandbox jj bookmark create --quiet main -r @-
  # The PR: a1 writes f, a2 revises it. c is the next PR, stacked on top.
  echo one >f
  in_sandbox jj commit --quiet -m a1
  echo two >f
  in_sandbox jj commit --quiet -m a2
  echo c >c
  in_sandbox jj commit --quiet -m c
  # GitHub's squash merge of the PR: one new commit on main with both revs' changes.
  in_sandbox jj new --quiet main
  echo two >f
  in_sandbox jj commit --quiet -m "a, squashed"
  in_sandbox jj bookmark set --quiet main -r @-
  in_sandbox jj edit --quiet 'description(exact:"c\n")'

  in_sandbox jj abandon --quiet 'description(exact:"a1\n") | description(exact:"a2\n")'
  run in_sandbox jj restack
  [ "$status" -eq 0 ]
  run in_sandbox jj log --no-graph -r 'main::' -T 'description.first_line() ++ " conflict=" ++ conflict ++ "\n"'
  [ "$output" = "c conflict=false
a, squashed conflict=false" ]
}

@test "jj config: jj restack moves only the stack under @, and leaves another workspace's branch where it is" {
  chezmoi_config
  mkdir -p "$HOME/.config/jj"
  render dot_config/jj/config.toml.tmpl >"$HOME/.config/jj/config.toml"
  mkdir "$HOME/repo" && cd "$HOME/repo"
  in_sandbox jj git init --quiet
  in_sandbox jj config set --repo 'revset-aliases."trunk()"' main
  echo base >base
  in_sandbox jj commit --quiet -m base
  in_sandbox jj bookmark create --quiet main -r @-
  echo mine >mine
  in_sandbox jj commit --quiet -m mine
  # Another session's branch, also off the old main.
  in_sandbox jj new --quiet main
  echo other >other
  in_sandbox jj commit --quiet -m other
  in_sandbox jj new --quiet main
  echo next >next
  in_sandbox jj commit --quiet -m "on main"
  in_sandbox jj bookmark set --quiet main -r @-
  in_sandbox jj edit --quiet 'description(exact:"mine\n")'

  run in_sandbox jj restack
  [ "$status" -eq 0 ]
  run in_sandbox jj log --no-graph -r 'main::' -T 'description.first_line() ++ "\n"'
  [ "$output" = "mine
on main" ]
  run in_sandbox jj log --no-graph -r 'description(exact:"other\n")-' -T 'description.first_line()'
  [ "$output" = base ]
}

@test "jj config: jj restack takes the stack to move, and mine() catches up every branch" {
  chezmoi_config
  mkdir -p "$HOME/.config/jj"
  render dot_config/jj/config.toml.tmpl >"$HOME/.config/jj/config.toml"
  mkdir "$HOME/repo" && cd "$HOME/repo"
  in_sandbox jj git init --quiet
  in_sandbox jj config set --repo 'revset-aliases."trunk()"' main
  echo base >base
  in_sandbox jj commit --quiet -m base
  in_sandbox jj bookmark create --quiet main -r @-
  for change in one two; do
    in_sandbox jj new --quiet main
    echo "$change" >"$change"
    in_sandbox jj commit --quiet -m "$change"
  done
  in_sandbox jj new --quiet main
  echo next >next
  in_sandbox jj commit --quiet -m "on main"
  in_sandbox jj bookmark set --quiet main -r @-

  run in_sandbox jj restack 'description(exact:"one\n")'
  [ "$status" -eq 0 ]
  run in_sandbox jj log --no-graph -r 'description(exact:"one\n")- | description(exact:"two\n")-' -T 'description.first_line() ++ "\n"'
  [ "$output" = "on main
base" ]

  run in_sandbox jj restack 'mine()'
  [ "$status" -eq 0 ]
  run in_sandbox jj log --no-graph -r 'description(exact:"two\n")-' -T 'description.first_line()'
  [ "$output" = "on main" ]
}

@test "zshrc: renders to valid zsh, for both answers" {
  for machine in work personal; do
    chezmoi_config machineType=$machine
    render dot_zshrc.tmpl >"$HOME/rendered.zshrc"
    run in_sandbox zsh -n "$HOME/rendered.zshrc"
    [ "$status" -eq 0 ]
  done
}

@test "zshrc: pnpm lives under the account's home" {
  chezmoi_config
  run render dot_zshrc.tmpl --override-data '{"chezmoi": {"username": "alice"}}'
  [[ $output == *'export PNPM_HOME="/Users/alice/Library/pnpm"'* ]] || false
}

@test "zshrc: a mac gets nothing meant for Linux" {
  chezmoi_config
  run render dot_zshrc.tmpl
  [[ $output != *linuxbrew* ]] || false
}

@test "zshrc: jj's dynamic completions load after oh-my-zsh has run compinit" {
  chezmoi_config
  render dot_zshrc.tmpl >"$HOME/rendered.zshrc"
  compinit_line=$(grep -n 'source $ZSH/oh-my-zsh.sh' "$HOME/rendered.zshrc" | cut -d: -f1)
  jj_line=$(grep -n 'source <(COMPLETE=zsh jj)' "$HOME/rendered.zshrc" | cut -d: -f1)
  [ -n "$jj_line" ]
  [ "$jj_line" -gt "$compinit_line" ]
}

@test "starship config: a mac gets the Rosetta indicator and Linux does not" {
  chezmoi_config
  run render dot_config/starship.toml.tmpl
  [[ $output == *"[custom.architecture]"* ]] || false
  run render dot_config/starship.toml.tmpl --override-data '{"chezmoi": {"os": "linux"}}'
  [[ $output != *"[custom.architecture]"* ]] || false
}

@test "starship config: a colocated jj repo shows jj's modules, not git's detached HEAD" {
  chezmoi_config
  run render dot_config/starship.toml.tmpl
  [ "$status" -eq 0 ]
  # The format value, which runs from `format = """` to the closing `"""`.
  format=$(awk '/^format = /{on=1} on{print} on && /"""$/ && !/^format = """\\$/{exit}' <<<"$output")
  [ -n "$format" ]
  [[ $format == *'$vcs'* ]] || false
  [[ $format != *'$git_branch'* ]] || false
  [[ $format != *'$all'* ]] || false
  [[ $output == *'order = ["jj", "git", "hg", "pijul", "fossil"]'* ]] || false
}

# A jake-mode checkout whose bin/link records its arguments and exits with $1.
fake_jake_mode() {
  mkdir -p "$HOME/dev/jake-mode/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"$HOME/link.args"\nexit %s\n' "${1:-0}" >"$HOME/dev/jake-mode/bin/link"
  chmod +x "$HOME/dev/jake-mode/bin/link"
}

@test "link script: links jake-mode's skills and rules into ~/.claude, pruning stale links" {
  chezmoi_config
  fake_jake_mode
  render run_after_link-jake-mode.sh.tmpl >"$HOME/run.sh"
  run in_sandbox sh "$HOME/run.sh"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/link.args")" = "--prune
--skills-target
$HOME/.claude/skills
--rules-target
$HOME/.claude/rules" ]
}

@test "link script: fails when link fails, so the apply fails" {
  chezmoi_config
  fake_jake_mode 3
  render run_after_link-jake-mode.sh.tmpl >"$HOME/run.sh"
  run in_sandbox sh "$HOME/run.sh"
  [ "$status" -eq 3 ]
}

@test "link script: fails when jake-mode has not been cloned" {
  chezmoi_config
  render run_after_link-jake-mode.sh.tmpl >"$HOME/run.sh"
  run in_sandbox sh "$HOME/run.sh"
  [ "$status" -ne 0 ]
}

@test "a new work machine: init, then apply, writes the dotfiles and a second apply changes nothing" {
  init_machine jake@work.test work
  run chezmoi_apply
  [ "$status" -eq 0 ]
  for target in .zshrc .gitconfig Brewfile .config/git/allowed_signers .config/jj/config.toml .config/starship.toml; do
    [ -s "$HOME/$target" ]
  done
  [ -x "$HOME/.local/bin/claude-rc" ]
  run in_sandbox chezmoi verify --exclude externals,scripts
  [ "$status" -eq 0 ]
}

@test "a new personal machine: init, then apply, writes the dotfiles" {
  init_machine jake@home.test personal
  run chezmoi_apply
  [ "$status" -eq 0 ]
  [ -s "$HOME/Brewfile" ]
  run in_sandbox git config --file "$HOME/.gitconfig" user.email
  [ "$output" = jake@home.test ]
}

# sshconfig HOST: what ssh resolves for HOST from $HOME/rendered.ssh_config, lowercased
# keys and all, as `ssh -G` prints it. Parsing only: no connection is made. It runs
# outside the sandbox, which keeps ssh out of reach of every script (isolation.bats).
sshconfig() { /usr/bin/ssh -G -F "$HOME/rendered.ssh_config" "$1" </dev/null; }

@test "ssh config: on a Mac with its own key, GitHub gets that key through Apple's provider and never asks 1Password" {
  chezmoi_config
  render private_dot_ssh/private_config.tmpl --override-data "$(as_machine tokyo-3 "$MAC_KEY")" >"$HOME/rendered.ssh_config"
  run sshconfig github.com
  [ "$status" -eq 0 ]
  grep -qxF "identityfile $HOME/.ssh/id_ecdsa_sk_rk_github-tokyo-3" <<<"$output"
  [ "$(grep -c '^identityfile ' <<<"$output")" -eq 1 ]
  grep -qxF 'securitykeyprovider /usr/lib/ssh-keychain.dylib' <<<"$output"
  grep -qxF 'identitiesonly yes' <<<"$output"
  grep -qxF 'identityagent none' <<<"$output"
}

@test "ssh config: every other host, on any Mac, goes through 1Password's agent" {
  chezmoi_config
  for data in "$(as_machine tokyo-3 "$MAC_KEY")" "$(as_machine tokyo-3)"; do
    render private_dot_ssh/private_config.tmpl --override-data "$data" >"$HOME/rendered.ssh_config"
    run sshconfig example.com
    grep -qE "^identityagent /.*/Library/Group Containers/2BUA8C4S2C\\.com\\.1password/t/agent\\.sock$" <<<"$output"
  done
}

@test "ssh config: a Mac with no key of its own sends GitHub through 1Password's agent too" {
  chezmoi_config
  render private_dot_ssh/private_config.tmpl --override-data "$(as_machine tokyo-3)" >"$HOME/rendered.ssh_config"
  run sshconfig github.com
  grep -qE "^identityagent /.*/Library/Group Containers/2BUA8C4S2C\\.com\\.1password/t/agent\\.sock$" <<<"$output"
}

@test "ssh config: chezmoi leaves ~/.ssh/config alone on WSL, and manages it on a Mac" {
  chezmoi_config
  run render .chezmoiignore --override-data "$(as_wsl_machine nerv "$WSL_KEY")"
  grep -qxF '.ssh/config' <<<"$output"
  run render .chezmoiignore --override-data "$(as_machine tokyo-3 "$MAC_KEY")"
  ! grep -qxF '.ssh/config' <<<"$output" || false
}

@test "zshrc: leaves SSH_AUTH_SOCK to the system, since ssh's config names each host's agent" {
  chezmoi_config
  run render dot_zshrc.tmpl
  [ "$status" -eq 0 ]
  ! grep -q 'SSH_AUTH_SOCK' <<<"$output" || false
}
