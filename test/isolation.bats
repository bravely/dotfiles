#!/usr/bin/env bats
#
# Tests for the harness itself: the promises that no test can touch the real
# machine. If one of these fails, trust no other result.

load harness

# What HOME and BASH_ENV were before this file's own sandbox replaced them: the
# values setup_suite.bash left for every test, loaded harness or not.
setup_file() {
  OUTER_HOME=$HOME OUTER_BASH_ENV=${BASH_ENV-}
  export OUTER_HOME OUTER_BASH_ENV
}

# The real file a path ends up at, through any number of symlinks.
resolve() {
  local path=$1
  while [ -L "$path" ]; do path=$(readlink "$path"); done
  printf '%s\n' "$path"
}

@test "suite: a test file starts with a throwaway HOME and no BASH_ENV, before it builds anything" {
  [ "$(cd "$OUTER_HOME" && pwd -P)" = "$(cd "$BATS_SUITE_TMPDIR" && pwd -P)/guard-home" ]
  [ -z "$OUTER_BASH_ENV" ]
}

@test "scripts inherit none of the caller's environment" {
  export BASH_ENV=/real/shell-env.sh ZDOTDIR=/real/zdotdir XDG_CONFIG_HOME=/real/config \
         GH_TOKEN=ghp_real STARSHIP_CONFIG=/real/starship.toml ANTHROPIC_API_KEY=sk-real \
         HOMEBREW_PREFIX=/opt/homebrew SSH_AUTH_SOCK=/real/agent
  run in_sandbox env
  [ "$status" -eq 0 ]
  for name in BASH_ENV ZDOTDIR XDG_CONFIG_HOME GH_TOKEN STARSHIP_CONFIG ANTHROPIC_API_KEY HOMEBREW_PREFIX SSH_AUTH_SOCK; do
    [[ $output != *"$name="* ]] || false
  done
}

@test "scripts get a HOME inside this test's own tmpdir" {
  run in_sandbox sh -c 'printf %s "$HOME"'
  [ "$output" = "$(cd "$BATS_TEST_TMPDIR" && pwd -P)/home" ]
}

@test "each test gets its own copy of the installed scripts" {
  echo "# scribble" >>"$HOME/.local/bin/claude-rc"
  run grep -c scribble "$HOME/.local/bin/claude-rc" "$SUITE_HOME/.local/bin/claude-rc"
  [ "$output" = "$HOME/.local/bin/claude-rc:1
$SUITE_HOME/.local/bin/claude-rc:0" ]
}

@test "launchctl, gh, brew, claude, starship, sleep, curl, defaults, pgrep, osascript, open and rex resolve to stubs and to nothing else" {
  for tool in launchctl gh brew claude starship sleep curl defaults pgrep osascript open rex; do
    run in_sandbox sh -c 'IFS=:; for dir in $PATH; do [ -e "$dir/'$tool'" ] && echo "$dir/'$tool'"; done'
    [ "$status" -eq 0 ]
    [ -n "$output" ]
    while read -r found; do
      [ "$(resolve "$found")" = "$BATS_TEST_DIRNAME/stubs/$tool" ]
    done <<<"$output"
  done
}

@test "age and age-keygen are the real tools, and a key made in the sandbox round-trips in it" {
  for tool in age age-keygen; do
    run in_sandbox sh -c "command -v $tool"
    [ "$status" -eq 0 ]
    [ "$(resolve "$output")" != "$BATS_TEST_DIRNAME/stubs/$tool" ]
  done
  recipient=$(age_identity "$HOME/.config/chezmoi/key.txt")
  [[ $recipient == age1* ]] || false
  echo 'a secret' | in_sandbox age -a -r "$recipient" >"$HOME/sealed.age"
  [ "$(head -1 "$HOME/sealed.age")" = '-----BEGIN AGE ENCRYPTED FILE-----' ]
  run in_sandbox age -d -i "$HOME/.config/chezmoi/key.txt" "$HOME/sealed.age"
  [ "$output" = 'a secret' ]
}

@test "a tool nobody listed does not exist: no wget, ssh or nc" {
  for tool in wget ssh nc; do
    run in_sandbox sh -c "command -v $tool"
    [ "$status" -ne 0 ]
  done
}

@test "hide removes a tool for the rest of the test and leaves the suite's copy alone" {
  hide jq
  run in_sandbox sh -c 'command -v jq'
  [ "$status" -ne 0 ]
  [ -e "$SUITE_TOOLS/jq" ]
}

@test "a stub refuses to run outside a sandbox" {
  run env -i PATH=/usr/bin:/bin STUB_HOME="$BATS_TEST_DIRNAME/stubs" "$BATS_TEST_DIRNAME/stubs/launchctl" print gui/1/x
  [ "$status" -eq 99 ]
  [[ $output == *"no sandbox"* ]] || false
}

@test "a stub fails closed on a call it does not model, and teardown reports it" {
  run in_sandbox launchctl frobnicate
  [ "$status" -eq 99 ]
  [[ $output == *"unexpected call: frobnicate"* ]] || false
  run sandbox_check
  [ "$status" -eq 1 ]
  rm "$STUB_STATE/unexpected"   # this test provoked it on purpose
}

@test "a stub rejects a verb it does not have" {
  run stub launchctl nonsense
  [ "$status" -eq 2 ]
}

@test "stub fail makes matching calls fail and leaves the others alone" {
  stub launchctl fail 'kickstart' 7 'kickstart refused'
  run in_sandbox launchctl kickstart -k gui/1/x
  [ "$status" -eq 7 ]
  [[ $output == *"kickstart refused"* ]] || false
  run in_sandbox launchctl print gui/1/x
  [ "$status" -eq 113 ]
}

@test "stub calls lists every call in order, quoting awkward arguments" {
  in_sandbox gh auth status >/dev/null
  in_sandbox gh api repos/a/b --jq '.a | .b' >/dev/null
  run stub gh calls
  [ "$output" = "auth status
api repos/a/b --jq .a\\ \\|\\ .b" ]
}

@test "git in the sandbox has a fixed identity and never signs" {
  run in_sandbox git config user.email
  [ "$output" = test@dotfiles.test ]
  run in_sandbox git config commit.gpgsign
  [ "$output" = false ]
}

@test "git cannot use a network protocol" {
  run in_sandbox git ls-remote https://github.com/bravely/dotfiles.git
  [ "$status" -ne 0 ]
  [[ $output == *"not allowed"* ]] || false
}

@test "tools that honour proxy settings are pointed at a closed port" {
  run in_sandbox sh -c 'printf %s "$HTTPS_PROXY"'
  [ "$output" = http://127.0.0.1:9 ]
}

@test "in_sandbox refuses when no sandbox was built" {
  unset SANDBOX
  run in_sandbox true
  [ "$status" -eq 99 ]
}

@test "in_sandbox refuses when HOME has been pointed outside the sandbox" {
  HOME=/somewhere/else run in_sandbox true
  [ "$status" -eq 99 ]
}

@test "a command is not handed the caller's terminal or socket as stdin" {
  run in_sandbox sh -c 'cat'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a command is handed the test's stdin when that is a pipe or file" {
  run in_sandbox sh -c 'cat' <<<"from the test"
  [ "$output" = "from the test" ]
}

@test "the kernel refuses a write outside the test's own sandbox" {
  run in_sandbox sh -c "echo x >'$BATS_SUITE_TMPDIR/outside-canary'"
  [ "$status" -ne 0 ]
  [[ $output == *"Operation not permitted"* ]] || false
  [ ! -e "$BATS_SUITE_TMPDIR/outside-canary" ]
}

@test "the kernel refuses to read or write the real HOME, but not the repo under test" {
  # The profile is tested against a stand-in for the real HOME, so a broken profile
  # exposes a fixture and not the actual one.
  fake_real_home=$(cd "$BATS_SUITE_TMPDIR" && pwd -P)/fake-real-home   # resolved, as the profile needs
  mkdir -p "$fake_real_home/.config"
  echo '{"secret": true}' >"$fake_real_home/.claude.json"
  confined() {
    /usr/bin/sandbox-exec -D "ROOT=$SANDBOX" -D "REAL_HOME=$fake_real_home" -D "REPO=$fake_real_home/dev/repo" \
      -f "$SUITE_PROFILE" "$@"
  }
  mkdir -p "$fake_real_home/dev/repo" && echo readme >"$fake_real_home/dev/repo/README.md"
  run confined cat "$fake_real_home/.claude.json"
  [ "$status" -ne 0 ]
  [[ $output == *"Operation not permitted"* ]] || false
  run confined sh -c "echo x >'$fake_real_home/.config/planted'"
  [ "$status" -ne 0 ]
  run confined cat "$fake_real_home/dev/repo/README.md"
  [ "$output" = readme ]
}

@test "chezmoi reads a repo that links into the real HOME, whose targets can be stat'ed and not read" {
  # A jj workspace links its .claude/settings.local.json to the main checkout's, and
  # chezmoi stats every entry of its source through links, ignored ones included.
  fake_real_home=$(cd "$BATS_SUITE_TMPDIR" && pwd -P)/linked-real-home
  main=$fake_real_home/dev/repo workspace=$fake_real_home/workspaces/repo
  mkdir -p "$main/.claude" "$workspace/.claude"
  echo '{"secret": true}' >"$main/.claude/settings.local.json"
  echo '{}' >"$main/.claude/settings.json"
  ln -s "$main/.claude/settings.local.json" "$workspace/.claude/settings.local.json"
  echo 'greeting = "hello"' >"$workspace/.chezmoidata.toml"
  suite_write_profile "$SANDBOX/linked.sb" "$workspace" "$fake_real_home"
  confined() { SUITE_PROFILE=$SANDBOX/linked.sb SUITE_REAL_HOME=$fake_real_home REPO_ROOT=$workspace in_sandbox "$@"; }
  chezmoi_source "$workspace"
  run confined chezmoi execute-template '{{ .greeting }}'
  [ "$status" -eq 0 ]
  [ "$output" = hello ]
  run confined cat "$workspace/.claude/settings.local.json"
  [ "$status" -ne 0 ]
  [[ $output == *"Operation not permitted"* ]] || false
  run confined /usr/bin/stat "$main/.claude/settings.json"
  [ "$status" -ne 0 ]
}

@test "on_terminal gives the command a terminal, under the same seatbelt: a write outside the sandbox is refused" {
  run on_terminal 'expect done' sh -c "[ -t 0 ] && [ -t 1 ] && echo on a terminal; echo x >'$BATS_SUITE_TMPDIR/terminal-canary'; echo done"
  [ "$status" -eq 0 ]
  [[ $output == *"on a terminal"* ]] || false
  [[ $output == *"Operation not permitted"* ]] || false
  [ ! -e "$BATS_SUITE_TMPDIR/terminal-canary" ]
}

@test "the Deno packages a test's HOME links to are the suite's, and the kernel refuses a write to them" {
  [ "$(readlink "$HOME/Library/Caches/deno/npm")" = "$SUITE_DENO_NPM" ]
  run in_sandbox sh -c "echo x >'$HOME/Library/Caches/deno/npm/planted'"
  [ "$status" -ne 0 ]
  [[ $output == *"Operation not permitted"* ]] || false
  [ ! -e "$SUITE_DENO_NPM/planted" ]
}

@test "the kernel refuses to run the real launchctl, even by absolute path" {
  run in_sandbox /bin/launchctl version
  [ "$status" -ne 0 ]
  [[ $output == *"Operation not permitted"* ]] || false
}

@test "the kernel refuses to run the real defaults, osascript or open, which would act on the real machine" {
  for tool in /usr/bin/defaults /usr/bin/osascript /usr/bin/open; do
    run in_sandbox $tool -h
    [ "$status" -ne 0 ]
    [[ $output == *"Operation not permitted"* ]] || false
  done
}

@test "the kernel refuses a network connection, not just a proxy setting" {
  run in_sandbox bash -c 'exec 3<>/dev/tcp/127.0.0.1/9'
  [ "$status" -ne 0 ]
  [[ $output != *"Connection refused"* ]] || false
}

@test "a test starts in the sandbox's HOME, not in the checkout" {
  [ "$PWD" = "$HOME" ]
}
