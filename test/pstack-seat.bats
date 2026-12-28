#!/usr/bin/env bats
#
# Tests for dot_local/bin/executable_pstack-seat, which runs one outside review seat (a
# non-Claude model, through its vendor's own CLI) in a worktree, and only in a repo that is
# public on GitHub or whose origin owner is on the allowlist chezmoi renders into
# ~/.config/pstack-seat. The script runs as chezmoi installs it, with the real git and
# stand-ins for gh and the two CLIs, against fixture repos in the sandbox (harness.bash).

bats_require_minimum_version 1.5.0
load harness

# A seat that never starts its CLI would leave the stopping test waiting for good.
setup_file() { export BATS_TEST_TIMEOUT=60; }

setup() {
  sandbox_init
  echo 'Break this change.' >"$HOME/brief.md"
  mkdir -p "$HOME/.config/pstack-seat" "$HOME/.gemini/config"
  echo bravely >"$HOME/.config/pstack-seat/eligible-owners"
  cp "$REPO_ROOT/dot_gemini/config/hooks.json" "$HOME/.gemini/config/hooks.json"
}

# checkout PATH [ORIGIN-URL]: a git checkout at ~/PATH, with that origin when given.
# Prints its path.
checkout() {
  mkdir -p "$HOME/$1"
  in_sandbox git -C "$HOME/$1" init -q || return 1
  [ -z "${2-}" ] || in_sandbox git -C "$HOME/$1" remote add origin "$2" || return 1
  echo "$HOME/$1"
}

# seat MODEL WORKTREE [ARGS...]: one seat, briefed by ~/brief.md and reporting to ~/report.md.
seat() { pstack-seat "$1" "$2" "$HOME/brief.md" "$HOME/report.md" "${@:3}"; }
gpt() { seat gpt-6.2-sol "$@"; }
gemini() { seat gemini-4-neon-medium "$@"; }

# A seat that ended with STATUS and left no report text.
failed_with() {
  [ "$status" -eq "$1" ] || { echo "exit $status, not $1: $output" >&2; return 1; }
  [ ! -s "$HOME/report.md" ]
}

# A call that was refused before either CLI ran.
ran_nothing() {
  [ -z "$(stub codex calls)" ]
  [ -z "$(stub agy calls)" ]
}

# Usage

@test "usage: --help prints usage and exits 0; a wrong number of arguments or an unknown option exits 2" {
  run --separate-stderr pstack-seat --help
  [ "$status" -eq 0 ]
  [[ $output == "Usage: pstack-seat MODEL WORKTREE BRIEF-FILE REPORT-FILE"* ]] || false
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for args in '' "gpt-6.2-sol $repo" "gpt-6.2-sol $repo $HOME/brief.md $HOME/report.md extra" \
    "gpt-6.2-sol $repo $HOME/brief.md $HOME/report.md --readonly"; do
    run --separate-stderr pstack-seat $args
    [ "$status" -eq 2 ]
    [[ $stderr == *"Usage: pstack-seat"* ]] || false
  done
  ran_nothing
}

@test "usage: a model that is neither gpt-* nor gemini-* exits 2" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run seat claude-opus-5-5 "$repo"
  failed_with 2
  [[ $output == *"claude-opus-5-5"* ]] || false
  ran_nothing
}

@test "usage: a brief, worktree or report path that cannot be used exits 2 and names it" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for args in "$repo $HOME/nowhere.md $HOME/report.md" "$HOME/nowhere $HOME/brief.md $HOME/report.md" \
    "$repo $HOME/brief.md $HOME/nowhere/report.md"; do
    run pstack-seat gpt-6.2-sol $args
    [ "$status" -eq 2 ]
    [[ $output == *"$HOME/nowhere"* ]] || false
  done
  ran_nothing
}

@test "usage: the brief and report given the wrong way round keep the brief" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run pstack-seat gpt-6.2-sol "$repo" "$HOME/report.md" "$HOME/brief.md"
  [ "$status" -eq 2 ]
  [ "$(cat "$HOME/brief.md")" = 'Break this change.' ]
}

# Which repos may send code out

@test "eligible: a GitHub origin whose owner is on the list, by any of git's usual URLs" {
  n=0
  for url in git@github.com:bravely/x.git https://github.com/bravely/x.git https://github.com/bravely/x \
    https://github.com/bravely/x/ git@github.com:bravely/x/ \
    https://user:ghp_token@github.com/bravely/x ssh://git@github.com:22/bravely/x.git git@github.com:Bravely/x.git; do
    n=$((n + 1))
    repo=$(checkout "dev/$n" "$url")
    run gpt "$repo"
    [ "$status" -eq 0 ]
  done
}

@test "eligible: a public GitHub repo, whoever owns it" {
  stub gh route repo <<<'{"visibility": "public"}'
  n=0
  for url in git@github.com:someone-else/some.repo.git https://github.com/someone-else/some.repo; do
    n=$((n + 1))
    repo=$(checkout "dev/$n" "$url")
    for model in gpt gemini; do
      run "$model" "$repo"
      [ "$status" -eq 0 ]
    done
  done
  [ "$(stub gh calls | sort -u)" = 'api --hostname github.com repos/someone-else/some.repo --jq .visibility' ]
}

@test "eligible: a listed owner's repo, without asking GitHub" {
  hide gh
  run gpt "$(checkout dev/x git@github.com:bravely/x.git)"
  [ "$status" -eq 0 ]
}

@test "not eligible: a repo GitHub does not call public" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  for visibility in private internal; do
    stub gh route repo <<<"{\"visibility\": \"$visibility\"}"
    run gpt "$repo"
    failed_with 3
  done
  ran_nothing
}

@test "not eligible: a repo gh cannot look up, and gh's reason is shown" {
  repo=$(checkout dev/x git@github.com:someone-else/x.git)
  stub gh route-fails repo
  run gpt "$repo"
  failed_with 3
  [[ $output == *"HTTP 404"*"not eligible"* ]] || false
  hide gh
  run gpt "$repo"
  failed_with 3
  [[ $output == *"not eligible"* ]] || false
  ran_nothing
}

@test "not eligible: a public repo's name on a host that is not GitHub" {
  stub gh route repo <<<'{"visibility": "public"}'
  n=0
  for url in '' git@gitlab.com:someone-else/x.git https://github.com.evil.test/someone-else/x.git; do
    n=$((n + 1))
    run gpt "$(checkout "dev/$n" "$url")"
    failed_with 3
  done
  ran_nothing
  [ -z "$(stub gh calls)" ]
}

@test "not eligible: any other origin exits 3 and runs nothing" {
  n=0
  for url in '' git@github.com:someone-else/x.git git@github.com:bravely-corp/x.git git@github.com:brave/x.git \
    git@gitlab.com:bravely/x.git https://github.com.evil.test/bravely/x.git https://notgithub.com/bravely/x.git \
    http://github.com/bravely/x.git file:///github.com/bravely/x.git evil.test:x@github.com:bravely/x.git \
    'https://evil.test#@github.com/bravely/x.git' 'https://evil.test?@github.com/bravely/x.git'; do
    n=$((n + 1))
    repo=$(checkout "dev/$n" "$url")
    for model in gpt gemini; do
      run "$model" "$repo"
      failed_with 3
      [[ $output == *"not eligible"* ]] || false
    done
  done
  ran_nothing
}

@test "not eligible: a token in the origin's URL is not printed" {
  repo=$(checkout dev/x https://user:sekrit@gitlab.com/bravely/x.git)
  run gpt "$repo"
  failed_with 3
  [[ $output != *sekrit* ]] || false
}

@test "not eligible: with no allowlist or an empty one, no owner is" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  echo '# nobody' >"$HOME/.config/pstack-seat/eligible-owners"
  run gpt "$repo"
  failed_with 3
  rm "$HOME/.config/pstack-seat/eligible-owners"
  run gpt "$repo"
  failed_with 3
  ran_nothing
}

# macOS opens dev/a:b by the name DEV/a:b too.
@test "not eligible: a folder inside an eligible checkout, whatever the path's case" {
  repo=$(checkout dev/a:b git@github.com:bravely/x.git)
  mkdir "$repo/sub"
  for dir in "$repo/sub" "$HOME/DEV/a:b/sub"; do
    run gpt "$dir"
    failed_with 3
  done
  ran_nothing
}

@test "not eligible: a GIT_DIR in the environment does not lend its repo's origin" {
  good=$(checkout dev/good git@github.com:bravely/good.git)
  bad=$(checkout dev/bad git@github.com:someone-else/bad.git)
  run in_sandbox GIT_DIR="$good/.git" "$SUITE_HOME/.local/bin/pstack-seat" \
    gpt-6.2-sol "$bad" "$HOME/brief.md" "$HOME/report.md"
  failed_with 3
  ran_nothing
}

@test "not eligible: a worktree under /tmp or TMPDIR, however it is reached" {
  mkdir -p "$SANDBOX/tmp/x" "$SANDBOX/tmp-sibling/x"
  for dir in "$SANDBOX/tmp/x" "$SANDBOX/tmp-sibling/x"; do
    in_sandbox git -C "$dir" init -q
    in_sandbox git -C "$dir" remote add origin git@github.com:bravely/x.git
  done
  ln -s "$SANDBOX/tmp/x" "$HOME/link"
  for dir in "$SANDBOX/tmp/x" "$SANDBOX/TMP/x" "$HOME/link" /tmp; do
    run gpt "$dir"
    failed_with 3
    [[ $output == *"another seat could write"* ]] || false
  done
  ran_nothing
  run gpt "$SANDBOX/tmp-sibling/x"
  [ "$status" -eq 0 ]
}

@test "chezmoi deploys the allowlist where the script looks, and it passes a bravely repo" {
  rm "$HOME/.config/pstack-seat/eligible-owners"
  chezmoi_config
  chezmoi_apply "$HOME/.config/pstack-seat/eligible-owners"
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run gpt "$repo"
  [ "$status" -eq 0 ]
}

# What a seat may touch

# codex_paths: what the last codex seat may touch, one `"path"="access"` per line.
codex_paths() {
  stub codex args | sed -n 's/^permissions\.pstack-seat\.filesystem={\(.*\)}$/\1/p' | tr , '\n'
}

@test "gpt: a seat runs codex exec in the worktree on the brief" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run gpt "$repo"
  [ "$status" -eq 0 ]
  [ "$(stub codex args | grep -v '^permissions.pstack-seat.filesystem=')" = "exec
--json
-C
$repo
-m
gpt-6.2-sol
-c
default_permissions=\"pstack-seat\"
-c
-c
permissions.pstack-seat.network.enabled=false
--skip-git-repo-check
-" ]
  [ "$(stub codex cwd)" = "$repo" ]
  [ "$(stub codex sent)" = 'Break this change.' ]
}

# Codex's own sandbox modes let a command read every file I can.
@test "gpt: a seat may read its worktree and the tools it runs, and nothing else of mine" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run gpt "$repo"
  [ "$status" -eq 0 ]
  [ "$(codex_paths)" = '":minimal"="read"
":slash_tmp"="deny"
":tmpdir"="write"
":workspace_roots"={"."="write"
".git"="read"}
"/System"="read"
"/Library/Developer"="read"
"/opt/homebrew"="read"
"/usr/local"="read"
"~/.local/bin"="read"
"~/.local/share/mise"="read"
"~/.config/mise"="read"
"~/.config/git"="read"
"~/.gitconfig"="read"
"~/.gitignore"="read"' ]
  open=$(codex_paths)
  run gpt "$repo" --read-only
  [ "$status" -eq 0 ]
  [ "$(codex_paths)" = "$(sed 's/"."="write"/"."="read"/' <<<"$open")" ]
}

@test "gpt: a seat's temp folder is its own, and is gone afterwards" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run gpt "$repo"
  { read -r first; read -r writable; } <<<"$(stub codex temp)"
  [[ $first == "$SANDBOX/tmp/"* ]] || false
  [ "$writable" = writable ]
  stub codex env | grep -qx "TMPPREFIX=$first/zsh"
  run gpt "$repo"
  [ "$(stub codex temp | head -n 1)" != "$first" ]
  [ -z "$(ls -A "$SANDBOX/tmp")" ]
}

# The sandboxes match real paths, so a rule on a link would not hold.
@test "a seat gets its worktree by its real path" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  ln -s "$repo" "$HOME/link"
  run gpt "$HOME/link"
  [ "$status" -eq 0 ]
  stub codex args | grep -qxF "$repo"
  run gemini "$HOME/link" --read-only
  [ "$status" -eq 0 ]
  [ "$(stub agy settings | jq -r '.permissions.deny[]')" = "write_file($repo)" ]
}

@test "gemini: a seat runs agy -p in the worktree on the brief, sandboxed" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  printf -- '- "quoted"\n$HOME\n' >"$HOME/brief.md"
  run gemini "$repo"
  [ "$status" -eq 0 ]
  [ "$(stub agy args | tail -n +5 | grep -v '^{')" = "--model
gemini-4-neon-medium
--sandbox
--settings
--output-format
stream-json" ] || { stub agy args >&2; false; }
  [ "$(stub agy prompt)" = "$(cat "$HOME/brief.md")" ]
  [ "$(stub agy cwd)" = "$repo" ]
  [ "$(stub agy settings | jq -c .)" = "{\"enableTerminalSandbox\":true,\"toolPermission\":\"proceed-in-sandbox\",\"permissions\":{\"allow\":[\"read_file($repo)\",\"read_file($HOME/.local/share/mise)\"],\"deny\":[]}}" ]
  run gemini "$repo" --read-only
  [ "$status" -eq 0 ]
  [ "$(stub agy settings | jq -r '.permissions.deny[]')" = "write_file($repo)" ]
}

# A linked worktree's history and index are in the main checkout's .git.
@test "a linked worktree's seat may read the .git behind it" {
  main=$(checkout 'dev/a b"c' git@github.com:bravely/x.git)
  in_sandbox git -C "$main" commit -q --allow-empty -m first
  in_sandbox git -C "$main" worktree add -q "$HOME/dev/linked"
  run gpt "$HOME/dev/linked"
  [ "$status" -eq 0 ]
  [ "$(codex_paths | tail -n 1)" = "\"$HOME/dev/a b\\\"c/.git\"=\"read\"" ]
  run gemini "$HOME/dev/linked"
  [ "$status" -eq 0 ]
  [ "$(stub agy settings | jq -r '.permissions.allow[]')" = "read_file($HOME/dev/linked)
read_file($HOME/.local/share/mise)
read_file($main/.git)" ]
}

@test "gemini: a seat does not start without the hook that keeps it sandboxed" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for change in 'del(.[$hook])' '.[$hook] = null' '.[$hook].PreToolUse = []' '.[$hook].enabled = false'; do
    jq --arg hook pstack-seat-stays-sandboxed "$change" "$REPO_ROOT/dot_gemini/config/hooks.json" \
      >"$HOME/.gemini/config/hooks.json"
    run gemini "$repo"
    failed_with 1
    [[ $output == *"run: chezmoi apply"* ]] || false
  done
  rm "$HOME/.gemini/config/hooks.json"
  run gemini "$repo"
  failed_with 1
  ran_nothing
}

@test "the hook refuses a seat's command outside the sandbox, and leaves my own agy alone" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run gemini "$repo"
  in_a_seat=$(stub agy env | grep '^PSTACK_SEAT=')
  command=$(jq -r '.[].PreToolUse[] | select(.matcher == "run_command") | .hooks[].command' \
    "$REPO_ROOT/dot_gemini/config/hooks.json")
  decide() { in_sandbox "$@" sh -c "$command" <<<"{\"toolCall\":{\"args\":{\"BypassSandbox\":$bypass}}}" | jq -r .decision; }
  bypass=true
  [ "$(decide "$in_a_seat")" = deny ]
  [ "$(decide)" = allow ]
  bypass=false
  [ "$(decide "$in_a_seat")" = allow ]
}

# With an API key in its environment, codex or agy may bill the key.
@test "a seat gets only the environment it needs, so no API key" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for model in gpt-6.2-sol gemini-4-neon-medium; do
    run in_sandbox OPENAI_API_KEY=1 GEMINI_API_KEY=1 AGY_ADC_AUTH=1 BASH_ENV=/dev/null \
      "$SUITE_HOME/.local/bin/pstack-seat" "$model" "$repo" "$HOME/brief.md" "$HOME/report.md"
    [ "$status" -eq 0 ]
  done
  # The stub sets STUB_*, and bash the last three.
  passed_on() { stub "$1" env | sed 's/=.*//' | grep -vxE 'STUB_.*|PWD|SHLVL|_' | sort | tr '\n' ' '; }
  [ "$(passed_on codex)" = 'HOME LANG PATH TMPDIR TMPPREFIX ' ]
  [ "$(passed_on agy)" = 'HOME LANG PATH PSTACK_SEAT TMPDIR ' ]
}

# How a seat ended

@test "a seat's last answer is its report" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  echo 'an earlier seat' >"$HOME/report.md"
  stub codex answer <<<'The off-by-one is in slug.py.'
  run --separate-stderr gpt "$repo"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$HOME/report.md")" = 'The off-by-one is in slug.py.' ]
  stub agy noisy
  stub agy answer <<<'So is the one in date.py.'
  run --separate-stderr gemini "$repo"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$HOME/report.md")" = 'So is the one in date.py.' ]
}

# The report is written outside the sandbox, and can be where the seat can write too.
@test "a seat that swaps its report for a link can't have the script write through it" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  echo '# mine' >"$HOME/.zshrc"
  stub agy runs <<<'/bin/ln -sf "$HOME/.zshrc" "$HOME/report.md"'
  run gemini "$repo"
  [ -L "$HOME/report.md" ]
  [ "$(cat "$HOME/.zshrc")" = '# mine' ]
}

@test "a seat that fails leaves an empty report, whatever it wrote there itself" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub agy runs <<<'echo "Looks good" >"$HOME/report.md"'
  stub agy error <<<'model failed'
  run gemini "$repo"
  failed_with 1
}

@test "a blank answer is no report" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex answer <<<'  '
  run gpt "$repo"
  failed_with 1
  stub agy empty
  run gemini "$repo"
  failed_with 1
}

@test "a usage limit exits 4 and says what the CLI said" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for message in \
    'You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro) or try again at 9:15 AM.' \
    'Your workspace is out of credits. Add credits to continue.' \
    'You hit your spend cap set in your workspace. Increase your spend cap to continue.' \
    'Quota exceeded. Check your plan and billing details.' \
    'Your API key has reached its spend limit.' \
    'To use Codex with your ChatGPT plan, upgrade to Plus: https://chatgpt.com/explore/plus.'; do
    stub codex error <<<"$message"
    run gpt "$repo"
    failed_with 4
    [[ $output == *"$message"* ]] || false
  done
  for message in '5-hour usage limit reached' 'You have exhausted your quota on this model.' \
    "Your organization's prepaid balance is insufficient." 'rpc error: code = RESOURCE_EXHAUSTED desc = quota exceeded'; do
    stub agy error <<<"$message"
    run gemini "$repo"
    failed_with 4
    [[ $output == *"$message"* ]] || false
  done
}

@test "a CLI that is not signed in exits 5 and names the command that signs it in" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  for message in 'unexpected status 401 Unauthorized: Missing bearer or basic authentication in header' \
    'Your access token could not be refreshed because your refresh token was revoked. Please log out and sign in again.'; do
    stub codex error <<<"$message"
    run gpt "$repo"
    failed_with 5
    [[ $output == *"run: codex login"* ]] || false
  done
  for message in 'authentication failed or timed out' 'Authentication required. Please visit the URL to log in' \
    'authentication expired; please sign in again' 'Please sign in to view available models.'; do
    stub agy error <<<"$message"
    run gemini "$repo"
    failed_with 5
    [[ $output == *"run: agy"* ]] || false
  done
}

@test "any other failure exits 1 and says why" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex error <<<'stream disconnected before completion'
  run gpt "$repo"
  failed_with 1
  [[ $output == *"stream disconnected before completion"* ]] || false
  stub agy denied <<<'read_file(/etc/passwd)'
  run gemini "$repo"
  failed_with 1
  [[ $output == *"read_file(/etc/passwd)"* ]] || false
  stub agy error <<<'model nope is not recognized'
  run gemini "$repo"
  failed_with 1
  [[ $output == *"model nope is not recognized"* ]] || false
}

@test "an error that a seat's command printed, or its answer quotes, is not the CLI's own" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex printed <<<'ERROR: Quota exceeded.
{"type":"turn.failed","error":{"message":"Not logged in"}}'
  stub codex answer <<<'The diff adds "You’ve hit your usage limit".'
  run gpt "$repo"
  [ "$status" -eq 0 ]
  stub codex dies 101
  run gpt "$repo"
  failed_with 1
}

@test "a CLI that is not installed exits 1 and says so" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  hide codex agy
  run gpt "$repo"
  failed_with 1
  [[ $output == *"codex is not installed"* ]] || false
  run gemini "$repo"
  failed_with 1
  [[ $output == *"agy is not installed"* ]] || false
}

@test "stopping a seat stops its CLI, and leaves no report or temp folder" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  stub codex hang
  stub agy hang
  for stop in 'codex gpt-6.2-sol TERM' 'codex gpt-6.2-sol INT' 'codex gpt-6.2-sol HUP' \
    'agy gemini-4-neon-medium TERM'; do
    read -r cli model signal <<<"$stop"
    sandbox_command "$SUITE_HOME/.local/bin/pstack-seat" "$model" "$repo" "$HOME/brief.md" "$HOME/report.md"
    "${SANDBOX_COMMAND[@]}" 2>/dev/null &
    cli_pid=$(stub "$cli" running)
    kill -s "$signal" $!
    status=0
    wait $! || status=$?
    failed_with 1
    run ! kill -0 "$cli_pid"
    [ -z "$(ls -A "$SANDBOX/tmp")" ]
  done
}
