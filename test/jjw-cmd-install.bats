#!/usr/bin/env bats
#
# Tests for jjw-cmd, the Deno script behind the `jjw` shell function, as chezmoi
# installs it. It runs against real jj and git in repositories built under the test's
# fake HOME; the assertions read what it left on disk, in jj's commits and workspace
# list and in git's worktree list, and what it printed. The helpers are in jjw-cmd.bash.
#
# What chezmoi installs for jjw-cmd, and how it runs from there: Deno's cache and config, and mise.

bats_require_minimum_version 1.5.0
load harness
load jjw-cmd

@test "a package.json in HOME, above the installed script, neither breaks jjw-cmd nor gets a deno.lock beside it" {
  # Deno looks for a project around the script it runs, and a package.json would make it look
  # for the script's npm imports in the node_modules beside it.
  printf '{}\n' >"$HOME/package.json"
  mkdir "$HOME/node_modules"
  colocated_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr in_sandbox "$HOME/.local/bin/jjw-cmd" ls
  [ "$status" -eq 0 ]
  [[ $output == *default* ]] || false
  # ls imports no npm package, so only the picker, which loads Inquirer, can show the break.
  run --separate-stderr on_terminal 'expect Workspaces; send q' "$HOME/.local/bin/jjw-cmd"
  [ "$status" -eq 0 ]
  [[ $output == *Workspaces* ]] || false
  [ ! -e "$HOME/deno.lock" ]
}

@test "jjw-cmd pins @inquirer/core to the newest release of its major, which confirm and input may also pick, so Deno caches and loads one copy" {
  # confirm and input ask for core with a caret range. When jjw-cmd pins an older core, Deno
  # sometimes fetches only the pin and later loads the newest offline, and the picker fails.
  run in_sandbox grep -o 'npm:@inquirer/core@[0-9.]*' "$HOME/.local/bin/jjw-cmd"
  [ "$status" -eq 0 ]
  pins=$(sort -u <<<"$output")
  [ "$(wc -l <<<"$pins")" -eq 1 ]
  pinned=${pins##*@}
  run in_sandbox jq -r --arg major "${pinned%%.*}." \
    '.versions | keys[] | select(startswith($major) and test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))' \
    "$HOME/Library/Caches/deno/npm/registry.npmjs.org/@inquirer/core/registry.json"
  [ "$status" -eq 0 ]
  newest=$(sort -t. -k1,1n -k2,2n -k3,3n <<<"$output" | tail -1)
  echo "pinned $pinned, newest $newest"
  [ "$pinned" = "$newest" ]
}

@test "create, ls and rm run with an empty Deno cache and no network, since only the picker needs Inquirer" {
  # What a machine that has never run the picker has: no npm packages cached.
  rm "$HOME/Library/Caches/deno/npm"
  colocated_repo shop
  cd "$HOME/dev/shop"
  run --separate-stderr jjw-cmd create a
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/jj-workspaces/shop-a" ]
  run --separate-stderr jjw-cmd ls
  [ "$status" -eq 0 ]
  [[ $output == *shop-a* ]] || false
  run --separate-stderr jjw-cmd rm shop-a
  [ "$status" -eq 0 ]
  [ "$(workspace_names)" = default ]
}

@test "chezmoi installs jjw-cmd as an executable in ~/.local/bin" {
  [ -x "$HOME/.local/bin/jjw-cmd" ]
}

@test "mise config: parses as TOML and lists deno, which jjw-cmd runs on, besides the tools it already had" {
  chezmoi_config
  chezmoi_apply "$HOME/.config/mise/config.toml"
  run in_sandbox chezmoi execute-template \
    '{{ $c := include (joinPath .chezmoi.homeDir ".config/mise/config.toml") | fromToml }}{{ range $tool, $version := $c.tools }}{{ $tool }} = {{ $version }}{{ "\n" }}{{ end }}'
  [ "$status" -eq 0 ]
  [ "$output" = "deno = 2.9.8
elixir = 1.20.5-otp-29
erlang = 29.1.3
github:mrjones2014/jj-gh = map[version:0.3.11 version_prefix:jj-gh-v]
go = 1.27.4
node = 26.5.1
npm:@oxide/skepsis = map[allow_low_downloads:true version:0.12.0]
npm:@playwright/cli = 0.1.27
npm:@todoist/cli = 7.10.2
npm:@withgraphite/graphite-cli = 1.8.7
npm:corepack = 0.37.0
postgres = 19.0
rust = 1.100.1" ]
}
