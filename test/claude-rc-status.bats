#!/usr/bin/env bats
#
# Tests for dot_local/bin/executable_claude-rc, which keeps a `claude
# remote-control` server running per repo as a LaunchAgent. The script runs as
# chezmoi installs it, against a stubbed launchctl that remembers what is loaded,
# a stubbed claude, and the real plutil, jq and git, all inside the sandbox
# (harness.bash).
#
# `claude-rc status`, `restart` and `remove`. The helpers are in claude-rc.bash.

bats_require_minimum_version 1.5.0
load harness
load claude-rc

@test "status with no servers says so and exits 0" {
  run claude-rc status
  [ "$status" -eq 0 ]
  [ "$output" = "claude-rc: no servers installed" ]
}

@test "status shows a running server's pid and a loaded updater, a loaded server that is not running, and a failing one's last exit code and log" {
  repo=$(serve dotfiles)
  stub launchctl loaded "$(label_for dotfiles)" pid=777
  run claude-rc status
  [ "$status" -eq 0 ]
  [ "$output" = "$repo: running (pid 777)
updater: loaded" ]
  stub launchctl loaded "$(label_for dotfiles)"
  run claude-rc status
  [[ $output == "$repo: loaded, not running"* ]] || false
  stub launchctl loaded "$(label_for dotfiles)" exit=78
  run claude-rc status
  [ "$status" -eq 0 ]
  [[ $output == "$repo: loaded, not running; last exit 78, see $HOME/Library/Logs/claude-rc-dev-dotfiles.log"* ]] || false
}

@test "status shows a server that is installed but not loaded" {
  repo=$(serve dotfiles)
  in_sandbox launchctl bootout "$DOMAIN/$(label_for dotfiles)"
  run claude-rc status
  [ "$status" -eq 0 ]
  [[ $output == "$repo: not loaded (run: claude-rc ensure in the repo)"* ]] || false
}

@test "status flags a server whose directory is gone and says how to remove it" {
  repo=$(serve dotfiles)
  rm -rf "$repo"
  run claude-rc status
  [ "$status" -eq 0 ]
  [[ $output == *"directory is gone (run: claude-rc remove '$repo')"* ]] || false
}

@test "status lists every server" {
  one=$(serve alpha)
  two=$(serve beta)
  run claude-rc status
  [[ $output == *"$one: running"* ]] || false
  [[ $output == *"$two: running"* ]] || false
}

@test "status says when the updater is not loaded" {
  serve dotfiles >/dev/null
  in_sandbox launchctl bootout "$DOMAIN/$UPDATER"
  run claude-rc status
  [[ $output == *"updater: not loaded (run: claude-rc ensure in any served repo)"* ]] || false
}

@test "status says when the installed claude-rc is missing" {
  serve dotfiles >/dev/null
  rm "$HOME/.local/bin/claude-rc"
  run claude-rc status
  [[ $output == *"updater: $HOME/.local/bin/claude-rc is missing (run: chezmoi apply), so servers won't restart when claude updates"* ]] || false
}

@test "restart kickstarts the repo's server" {
  repo=$(serve dotfiles)
  run claude-rc restart "$repo"
  [ "$status" -eq 0 ]
  [ "$output" = "claude-rc: $repo: restarted" ]
  [ "$(mutations | tail -1)" = "kickstart -k $DOMAIN/$(label_for dotfiles)" ]
}

@test "restart --all kickstarts every server and not the updater" {
  serve alpha >/dev/null
  serve beta >/dev/null
  run claude-rc restart --all
  [ "$status" -eq 0 ]
  [ "$(mutations | grep -c '^kickstart')" -eq 2 ]
  [[ $(mutations) != *"kickstart -k $DOMAIN/$UPDATER"* ]] || false
}

# kickstarts: how many servers launchd has been asked to restart so far.
kickstarts() { mutations | grep -c '^kickstart' || true; }

# update_claude: an update installs a new version and repoints ~/.local/bin/claude at it.
update_claude() {
  cp "$(readlink "$HOME/.local/bin/claude")" "$HOME/claude-next"
  ln -sfn "$HOME/claude-next" "$HOME/.local/bin/claude"
}

@test "restart --if-updated restarts every server when nothing records which claude they run" {
  serve alpha >/dev/null
  serve beta >/dev/null
  run claude-rc restart --if-updated
  [ "$status" -eq 0 ]
  [ "$(kickstarts)" -eq 2 ]
}

@test "restart --if-updated leaves the servers alone while claude still points at the file they were restarted onto" {
  serve alpha >/dev/null
  claude-rc restart --if-updated >/dev/null
  before=$(kickstarts)
  run claude-rc restart --if-updated
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(kickstarts)" -eq "$before" ]
}

@test "restart --if-updated restarts every server once an update repoints claude" {
  serve alpha >/dev/null
  serve beta >/dev/null
  claude-rc restart --if-updated >/dev/null
  before=$(kickstarts)
  update_claude
  run claude-rc restart --if-updated
  [ "$status" -eq 0 ]
  [ "$(kickstarts)" -eq $((before + 2)) ]
}

@test "after restart --all, restart --if-updated has nothing to do" {
  serve alpha >/dev/null
  claude-rc restart --all >/dev/null
  before=$(kickstarts)
  run claude-rc restart --if-updated
  [ "$status" -eq 0 ]
  [ "$(kickstarts)" -eq "$before" ]
}

@test "restart skips a server that is not loaded, says so, and exits 1" {
  repo=$(serve dotfiles)
  in_sandbox launchctl bootout "$DOMAIN/$(label_for dotfiles)"
  run claude-rc restart "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"$repo: not loaded, skipped (run: claude-rc ensure in the repo)"* ]] || false
  [[ $(mutations) != *kickstart* ]] || false
}

@test "restart --all restarts the servers it can and still exits 1 for one that is not loaded" {
  serve alpha >/dev/null
  serve beta >/dev/null
  in_sandbox launchctl bootout "$DOMAIN/$(label_for alpha)"
  run claude-rc restart --all
  [ "$status" -eq 1 ]
  [ "$(mutations | grep -c '^kickstart')" -eq 1 ]
  [[ $(mutations) == *"kickstart -k $DOMAIN/$(label_for beta)"* ]] || false
}

@test "restart exits 1 for a repo that has no server" {
  repo=$(git_repo dev/dotfiles)
  run claude-rc restart "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"has no server (run: claude-rc ensure)"* ]] || false
}

@test "remove unloads the server and deletes its agent, and removing the last server removes the updater too" {
  repo=$(serve dotfiles)
  run claude-rc remove "$repo"
  [ "$status" -eq 0 ]
  [[ $output == *"claude-rc: $repo: removed"* ]] || false
  [ ! -e "$(agents)/$(label_for dotfiles).plist" ]
  [[ $(stub launchctl loaded-labels) != *"$(label_for dotfiles)"* ]] || false
  [[ $output == *"claude-rc: removed the updater"* ]] || false
  [ ! -e "$(agents)/$UPDATER.plist" ]
  [ -z "$(stub launchctl loaded-labels)" ]
}

@test "remove works on a repo that has since been deleted" {
  repo=$(serve dotfiles)
  rm -rf "$repo"
  run claude-rc remove "$repo"
  [ "$status" -eq 0 ]
  [[ $output == *"$repo: removed"* ]] || false
  [ ! -e "$(agents)/$(label_for dotfiles).plist" ]
}

@test "remove of a repo with no server says so and exits 0" {
  repo=$(git_repo dev/dotfiles)
  run claude-rc remove "$repo"
  [ "$status" -eq 0 ]
  [ "$output" = "claude-rc: $repo: no server installed" ]
}

@test "removing one of several servers keeps the updater" {
  keep=$(serve alpha)
  drop=$(serve beta)
  run claude-rc remove "$drop"
  [ "$status" -eq 0 ]
  [[ $output != *"removed the updater"* ]] || false
  [ -f "$(agents)/$UPDATER.plist" ]
  [[ $(stub launchctl loaded-labels) == *"$UPDATER"* ]] || false
  [[ $(stub launchctl loaded-labels) == *"$(label_for alpha)"* ]] || false
}
