#!/usr/bin/env bats
#
# Tests for dot_local/lib/pstack-seat/commands.ts, which pstack-seat and its modules run other
# commands with. Each test calls the module as chezmoi installs it.

bats_require_minimum_version 1.5.0
load harness

# typescript [NAME=value...]: runs stdin with the module's exports in scope.
typescript() {
  { echo "import { environment, git, isNotInstalled } from 'file://$SUITE_HOME/.local/lib/pstack-seat/commands.ts'"
    cat; } | in_sandbox "$@" deno run --quiet --no-config --no-prompt -A -
}

@test "environment has what a command needs and leaves an API key out" {
  run typescript OPENAI_API_KEY=1 GIT_DIR=/x <<<'console.log(Object.keys(environment).sort().join(" "))'
  [ "$output" = 'HOME LANG PATH TMPDIR' ]
}

@test "git gives what git prints, and undefined when it fails" {
  repo=$(checkout dev/x git@github.com:bravely/x.git)
  run typescript <<<"console.log(await git('$repo', 'remote', 'get-url', 'origin'))"
  [ "$output" = git@github.com:bravely/x.git ]
  run typescript <<<"console.log(await git('$repo', 'remote', 'get-url', 'upstream'))"
  [ "$output" = undefined ]
}

@test "isNotInstalled knows a missing command from any other error" {
  run typescript <<<'
    const missing = await (async () => new Deno.Command("no-such-command").output())().catch((error) => error)
    console.log(isNotInstalled(missing), isNotInstalled(new Error("no")))'
  [ "$output" = 'true false' ]
}
