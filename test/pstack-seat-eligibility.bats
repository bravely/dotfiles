#!/usr/bin/env bats
#
# Tests for dot_local/lib/pstack-seat/eligibility.ts, which decides whether pstack-seat may
# send a repo to another vendor. Each test calls the module as chezmoi installs it, with the
# real git and a stand-in for gh, against fixture repos in the sandbox (harness.bash).

bats_require_minimum_version 1.5.0
load harness

setup() {
  sandbox_init
  mkdir -p "$HOME/.config/pstack-seat"
  echo bravely >"$HOME/.config/pstack-seat/eligible-owners"
}

# eligibility WORKTREE [NAME=value...]: "eligible", or the module's reason for refusing the repo.
eligibility() {
  local worktree=$1; shift
  in_sandbox "$@" deno run --quiet --no-config --no-prompt -A - "$worktree" <<TS
import { checkEligibility } from "file://$SUITE_HOME/.local/lib/pstack-seat/eligibility.ts"
const eligibility = await checkEligibility(await Deno.realPath(Deno.args[0]))
console.log(eligibility.eligible ? "eligible" : eligibility.reason)
TS
}

is_eligible() {
  run eligibility "$@"
  [ "$status" -eq 0 ] && [ "$output" = eligible ] || { echo "not eligible: $output" >&2; return 1; }
}

is_refused() {
  run eligibility "$@"
  [ "$status" -eq 0 ] && [ "${lines[${#lines[@]}-1]}" != eligible ] || { echo "not refused: $output" >&2; return 1; }
}

@test "eligible: a GitHub origin whose owner is on the list, by any of git's usual URLs" {
  n=0
  for url in git@github.com:bravely/x.git https://github.com/bravely/x.git https://github.com/bravely/x \
    https://github.com/bravely/x/ git@github.com:bravely/x/ \
    https://user:ghp_token@github.com/bravely/x ssh://git@github.com:22/bravely/x.git git@github.com:Bravely/x.git; do
    n=$((n + 1))
    repo=$(checkout "dev/$n" "$url")
    is_eligible "$repo"
  done
}

@test "eligible: a public GitHub repo, whoever owns it" {
  stub gh route repo <<<'{"visibility": "public"}'
  n=0
  for url in git@github.com:someone-else/some.repo.git https://github.com/someone-else/some.repo; do
    n=$((n + 1))
    repo=$(checkout "dev/$n" "$url")
    is_eligible "$repo"
  done
  [[ $(stub gh calls | sort -u) == 'api --hostname github.com repos/someone-else/some.repo '* ]] || false
}

@test "eligible: a private repo with an open source license" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  for license in MIT Apache-2.0 GPL-3.0; do
    stub gh route repo <<<"{\"visibility\": \"private\", \"license\": {\"spdx_id\": \"$license\"}}"
    is_eligible "$repo"
  done
}

# NOASSERTION is GitHub's answer for a license it doesn't recognise. CC-BY-4.0 isn't for software.
@test "not eligible: a private repo whose license is missing, unknown or not open source" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  for license in null '{"spdx_id": null}' '{"spdx_id": "NOASSERTION"}' '{"spdx_id": "CC-BY-4.0"}'; do
    stub gh route repo <<<"{\"visibility\": \"private\", \"license\": $license}"
    is_refused "$repo"
  done
}

@test "eligible: a listed owner's repo, without asking GitHub" {
  hide gh
  is_eligible "$(checkout dev/x git@github.com:bravely/x.git)"
}

@test "not eligible: an unlicensed repo GitHub does not call public" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  for visibility in private internal; do
    stub gh route repo <<<"{\"visibility\": \"$visibility\"}"
    is_refused "$repo"
  done
}

@test "not eligible: a repo gh cannot look up, and gh's reason is shown" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  stub gh route-fails repo
  is_refused "$repo"
  [[ $output == *"HTTP 404"* ]] || false
  hide gh
  is_refused "$repo"
}

@test "not eligible: a public repo's name on a host that is not GitHub" {
  stub gh route repo <<<'{"visibility": "public"}'
  n=0
  for url in '' git@gitlab.com:someone-else/x.git https://github.com.evil.test/someone-else/x.git; do
    n=$((n + 1))
    is_refused "$(checkout "dev/$n" "$url")"
  done
  [ -z "$(stub gh calls)" ]
}

@test "not eligible: any other origin has a reason" {
  n=0
  for url in '' git@github.com:someone-else/x.git git@github.com:bravely-corp/x.git git@github.com:brave/x.git \
    git@gitlab.com:bravely/x.git https://github.com.evil.test/bravely/x.git https://notgithub.com/bravely/x.git \
    http://github.com/bravely/x.git file:///github.com/bravely/x.git evil.test:x@github.com:bravely/x.git \
    'https://evil.test#@github.com/bravely/x.git' 'https://evil.test?@github.com/bravely/x.git'; do
    n=$((n + 1))
    repo=$(checkout "dev/$n" "$url")
    is_refused "$repo"
  done
}

@test "not eligible: a token in the origin's URL is not printed" {
  repo=$(checkout dev/x https://user:sekrit@gitlab.com/bravely/x.git)
  is_refused "$repo"
  [[ $output != *sekrit* ]] || false
}

@test "not eligible: with no allowlist or an empty one, no owner is" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  echo '# nobody' >"$HOME/.config/pstack-seat/eligible-owners"
  is_refused "$repo"
  rm "$HOME/.config/pstack-seat/eligible-owners"
  is_refused "$repo"
}

# macOS opens dev/a:b by the name DEV/a:b too.
@test "not eligible: a folder inside an eligible checkout, whatever the path's case" {
  repo=$(checkout dev/a:b git@github.com:bravely/x.git)
  mkdir "$repo/sub"
  for dir in "$repo/sub" "$HOME/DEV/a:b/sub"; do
    is_refused "$dir"
  done
}

@test "not eligible: a GIT_DIR in the environment does not lend its repo's origin" {
  good=$(checkout dev/good git@github.com:bravely/good.git)
  bad=$(checkout dev/bad git@github.com:someone-else/bad.git)
  is_refused "$bad" GIT_DIR="$good/.git"
}

@test "not eligible: a worktree under /tmp or TMPDIR, however it is reached" {
  mkdir -p "$SANDBOX/tmp/x" "$SANDBOX/tmp-sibling/x"
  for dir in "$SANDBOX/tmp/x" "$SANDBOX/tmp-sibling/x"; do
    in_sandbox git -C "$dir" init -q
    in_sandbox git -C "$dir" remote add origin git@github.com:bravely/x.git
  done
  ln -s "$SANDBOX/tmp/x" "$HOME/link"
  for dir in "$SANDBOX/tmp/x" "$SANDBOX/TMP/x" "$HOME/link" /tmp; do
    is_refused "$dir"
    [[ $output == *"another seat could write"* ]] || false
  done
  is_eligible "$SANDBOX/tmp-sibling/x"
}
