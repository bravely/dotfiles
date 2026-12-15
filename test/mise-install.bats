#!/usr/bin/env bats
#
# Tests for run_onchange_after_mise-install.sh.tmpl, which runs `mise install` on the
# apply after ~/.config/mise/config.toml changes, and for the pinned versions in that
# config. The real chezmoi renders the script from this repo, and it runs against the
# stubbed mise.

bats_require_minimum_version 1.5.0
load harness

run_script() {
  chezmoi_config
  render run_onchange_after_mise-install.sh.tmpl >"$HOME/run.sh"
  run in_sandbox sh "$HOME/run.sh"
}

@test "installs the tools the mise config names" {
  run_script
  [ "$status" -eq 0 ]
  [ "$(stub mise calls)" = install ]
}

@test "does nothing before mise is installed, so the apply still passes" {
  hide mise
  run_script
  [ "$status" -eq 0 ]
  [ -z "$(stub mise calls)" ]
}

@test "fails when mise install fails, so the apply fails and the next apply retries" {
  stub mise fail install 1 'mise ERROR failed to install core:erlang'
  run_script
  [ "$status" -eq 1 ]
}

@test "carries the mise config's hash, so chezmoi reruns it whenever the config changes" {
  chezmoi_config
  config_hash=$(in_sandbox shasum -a 256 "$REPO_ROOT/dot_config/mise/config.toml" | cut -d' ' -f1)
  run render run_onchange_after_mise-install.sh.tmpl
  [ "$status" -eq 0 ]
  [[ $output == *"$config_hash"* ]] || false
}

@test "the mise config pins every tool to an exact version, so a new release installs nothing" {
  run in_sandbox sed -nE -e 's/^("[^"]+"|[a-z][a-z0-9-]*) *= *\{.*version *= *("[^"]*").*/\2/p;t' -e 's/^("[^"]+"|[a-z][a-z0-9-]*) *= *//p' "$REPO_ROOT/dot_config/mise/config.toml"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ -z "$(grep -vE '^"[0-9]+\.[0-9]+' <<<"$output")" ]
}

@test "the mise config installs td through mise's npm backend, so a node upgrade keeps it" {
  run in_sandbox grep -E '^"npm:@todoist/cli" *= *' "$REPO_ROOT/dot_config/mise/config.toml"
  [ "$status" -eq 0 ]
}

@test "the Brewfile leaves td to mise, so only one copy is installed" {
  run in_sandbox grep -E 'npm "@(doist/todoist-cli|todoist/cli)"' "$REPO_ROOT/.chezmoitemplates/Brewfile.common"
  [ "$status" -eq 1 ]
}

@test "the mise config installs the Playwright CLI, Graphite and corepack through mise's npm backend" {
  for pkg in @playwright/cli @withgraphite/graphite-cli corepack; do
    in_sandbox grep -qE "^\"npm:$pkg\" *= *" "$REPO_ROOT/dot_config/mise/config.toml" || { echo "missing $pkg"; return 1; }
  done
}

@test "the Brewfile leaves the Playwright CLI, Graphite and corepack to mise" {
  run in_sandbox grep -E 'npm "(@playwright/cli|@withgraphite/graphite-cli|corepack)"' "$REPO_ROOT/.chezmoitemplates/Brewfile.common"
  [ "$status" -eq 1 ]
}

@test "the mise config installs skepsis through mise's npm backend, approving its low download count by name" {
  run in_sandbox grep -E '^"npm:@oxide/skepsis" *= *\{ *version *= *"[^"]+", *allow_low_downloads *= *true *\}$' "$REPO_ROOT/dot_config/mise/config.toml"
  [ "$status" -eq 0 ]
}

@test "the mise config installs jj-gh from its GitHub release, its jj-gh-v tag prefix stripped so the pin stays a bare version" {
  run in_sandbox grep -E '^"github:mrjones2014/jj-gh" *= *\{ *version *= *"[0-9][^"]*", *version_prefix *= *"jj-gh-v" *\}$' "$REPO_ROOT/dot_config/mise/config.toml"
  [ "$status" -eq 0 ]
}

@test "the Brewfile leaves skepsis to mise" {
  run in_sandbox grep -F 'npm "@oxide/skepsis"' "$REPO_ROOT/.chezmoitemplates/Brewfile.common"
  [ "$status" -eq 1 ]
}
