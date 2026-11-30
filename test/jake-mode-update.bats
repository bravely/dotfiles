#!/usr/bin/env bats
#
# Tests for run_onchange_after_jake-mode-update.sh.tmpl, which keeps ~/dev/jake-mode
# current on a chezmoi apply, whether it is a plain git checkout or one jj has taken
# over. The real chezmoi renders the template, and the script runs with real git and jj
# against a bare repository standing in for GitHub, all under the test's fake HOME. The
# last tests run chezmoi apply itself, with the repo's real .chezmoiexternal.toml and
# its jake-mode scripts, which is where the clone, the update and the link meet.

bats_require_minimum_version 1.5.0
load harness

UPDATE=run_onchange_after_jake-mode-update.sh.tmpl

setup() {
  sandbox_init
  # jj will not make commits without an identity.
  in_sandbox jj config set --user user.name "Test User"
  in_sandbox jj config set --user user.email test@dotfiles.test
  UPSTREAM=$HOME/upstream.git
  WORK=$HOME/upstream-work
  JAKE_MODE=$HOME/dev/jake-mode
  in_sandbox git init -q --bare "$UPSTREAM"
  in_sandbox git clone -q "$UPSTREAM" "$WORK" 2>/dev/null
  # jake-mode's own bin/link, reduced to recording the `marker` it found when it ran.
  mkdir "$WORK/bin"
  printf '#!/bin/sh\ncat "${0%%/bin/link}/marker" >"$HOME/link.saw"\n' >"$WORK/bin/link"
  chmod +x "$WORK/bin/link"
  publish one
}

# publish MARKER: a new commit on upstream's main, from a clone of its own, that
# sets the file `marker` to MARKER. What a checkout holds in `marker` says how far it got.
publish() {
  printf '%s\n' "$1" >"$WORK/marker"
  in_sandbox git -C "$WORK" add -A &&
    in_sandbox git -C "$WORK" commit -q -m "$1" &&
    in_sandbox git -C "$WORK" push -q origin main
}

# marker: what ~/dev/jake-mode holds in `marker`.
marker() { cat "$JAKE_MODE/marker"; }

# plain_checkout: ~/dev/jake-mode as a clone of upstream, which is all git has done to it.
plain_checkout() { in_sandbox git clone -q "$UPSTREAM" "$JAKE_MODE"; }

# jake_mode_jj ARGS...: jj in ~/dev/jake-mode.
jake_mode_jj() { in_sandbox jj -R "$JAKE_MODE" "$@"; }

# colocated_checkout: ~/dev/jake-mode as it is once jj has taken it over and moved it
# once, which is how it comes to sit on a detached HEAD: at upstream's second commit,
# "two", with an empty working copy on top.
colocated_checkout() {
  plain_checkout || return 1
  (cd "$JAKE_MODE" && in_sandbox jj git init --colocate) || return 1
  publish two || return 1
  jake_mode_jj git fetch && jake_mode_jj new main@origin || return 1
  if in_sandbox git -C "$JAKE_MODE" symbolic-ref -q HEAD >/dev/null; then
    echo "colocated_checkout: git is still on a branch, so it would not show the problem" >&2
    return 1
  fi
}

# upstream_main: the commit id of upstream's main, from git itself.
upstream_main() { in_sandbox git -C "$UPSTREAM" rev-parse main; }

# run_update: the update script as chezmoi renders and runs it. Sets $status, $output, $stderr.
run_update() {
  chezmoi_config
  render "$UPDATE" >"$HOME/update.sh" || return 1
  run --separate-stderr in_sandbox sh "$HOME/update.sh"
  printf '%s\n' "$stderr" >&2
}

@test "a plain git checkout is fast-forwarded to upstream's main" {
  plain_checkout
  publish two
  run_update
  [ "$status" -eq 0 ]
  [ "$(marker)" = two ]
}

@test "a plain git checkout that has diverged fails, so the apply fails, and keeps its own commit" {
  plain_checkout
  printf 'mine\n' >"$JAKE_MODE/marker"
  in_sandbox git -C "$JAKE_MODE" commit -q -am mine
  publish two
  run_update
  [ "$status" -ne 0 ]
  [ "$(marker)" = mine ]
}

@test "a colocated jj checkout with an empty working copy moves onto upstream's main" {
  colocated_checkout
  publish three
  run_update
  [ "$status" -eq 0 ]
  [ "$(marker)" = three ]
  [ "$(jake_mode_jj log --no-graph -r @- -T commit_id)" = "$(upstream_main)" ]
}

@test "a colocated jj checkout with edits is fetched but left where it is, with one line saying why, and the apply passes" {
  colocated_checkout
  printf 'mine\n' >"$JAKE_MODE/marker"
  before=$(jake_mode_jj log --no-graph -r @- -T commit_id)
  publish three
  run_update
  [ "$status" -eq 0 ]
  [ "$(marker)" = mine ]
  [ "$(jake_mode_jj log --no-graph -r @- -T commit_id)" = "$before" ]
  [ "$(jake_mode_jj log --no-graph -r main@origin -T commit_id)" = "$(upstream_main)" ]
  [ "$(grep -c '^jake-mode: not moved to main@origin, because its working copy has changes or a description$' <<<"$stderr")" -eq 1 ]
}

@test "a colocated jj checkout whose empty working copy has a description is left where it is too" {
  colocated_checkout
  jake_mode_jj describe -m "notes for later"
  publish three
  run_update
  [ "$status" -eq 0 ]
  [ "$(marker)" = two ]
  [ "$(jake_mode_jj log --no-graph -r @ -T description)" = "notes for later" ]
  [[ $stderr == *"jake-mode: not moved to main@origin"* ]] || false
}

# apply: chezmoi apply, for real, of this repo's jake-mode external and the scripts that
# follow it, and nothing else of the repo. GitHub's URL for jake-mode is sent to the
# bare repository, so the clone has somewhere to come from.
apply() {
  mkdir -p "$SANDBOX/source"
  cp "$REPO_ROOT"/.chezmoiexternal.toml "$REPO_ROOT"/run_*jake-mode*.sh.tmpl "$SANDBOX/source/"
  chezmoi_config source="$SANDBOX/source"
  run --separate-stderr in_sandbox TZ=UTC \
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$UPSTREAM.insteadOf" \
    GIT_CONFIG_VALUE_0=https://github.com/bravely/jake-mode.git \
    chezmoi apply --no-tty --force --no-pager --color=false --include=externals,scripts
  printf '%s\n' "$stderr" >&2
}

# an_hour_later: what chezmoi has recorded about jake-mode, as it would be an hour after
# the last apply: its clone is due a refresh, and the scripts that run once an hour are due.
an_hour_later() {
  in_sandbox chezmoi state set --bucket=gitRepoExternalState --key="$JAKE_MODE" \
    --value="{\"name\":\"$JAKE_MODE\",\"runAt\":\"2020-01-01T00:00:00Z\"}" || return 1
  in_sandbox chezmoi state delete --bucket=entryState --key="$HOME/jake-mode-update.sh"
}

@test "a new machine's first apply clones jake-mode over HTTPS, pinned past the SSH rewrite, and links it" {
  apply
  [ "$status" -eq 0 ]
  [ "$(marker)" = one ]
  [ "$(in_sandbox git -C "$JAKE_MODE" config remote.origin.url)" = https://github.com/bravely/jake-mode.git ]
  [ "$(in_sandbox git -C "$JAKE_MODE" config 'url.https://github.com/bravely/jake-mode.insteadOf')" = https://github.com/bravely/jake-mode ]
  [ "$(cat "$HOME/link.saw")" = one ]
}

@test "an hour later, an apply fast-forwards a plain checkout before it links it" {
  plain_checkout
  apply
  publish two
  an_hour_later
  apply
  [ "$status" -eq 0 ]
  [ "$(marker)" = two ]
  [ "$(cat "$HOME/link.saw")" = two ]
}

@test "an hour later, an apply moves a colocated jj checkout, which a git pull cannot update, before it links it" {
  colocated_checkout
  apply
  publish three
  an_hour_later
  apply
  [ "$status" -eq 0 ]
  [ "$(marker)" = three ]
  [ "$(cat "$HOME/link.saw")" = three ]
}

@test "an hour later, an apply leaves a colocated jj checkout with edits where it is, and still links it" {
  colocated_checkout
  apply
  printf 'mine\n' >"$JAKE_MODE/marker"
  publish three
  an_hour_later
  apply
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/link.saw")" = mine ]
  [[ $stderr == *"jake-mode: not moved to main@origin"* ]] || false
}

@test "a second apply within the same hour does not fetch again" {
  hour=$(TZ=UTC date +%Y%m%d%H)
  apply
  publish two
  apply
  [ "$status" -eq 0 ]
  [ "$(TZ=UTC date +%Y%m%d%H)" = "$hour" ] || skip "the hour changed while the test ran"
  [ "$(marker)" = one ]
}

@test "the rendered script names the current hour, so chezmoi, which runs a script again when its text changes, runs it once an hour" {
  chezmoi_config
  before=$(TZ=UTC date +%Y-%m-%dT%H)
  in_sandbox TZ=UTC chezmoi execute-template <"$REPO_ROOT/$UPDATE" >"$HOME/update.sh"
  after=$(TZ=UTC date +%Y-%m-%dT%H)
  grep -qF -e "$before" -e "$after" "$HOME/update.sh"
}
