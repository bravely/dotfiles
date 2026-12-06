#!/usr/bin/env bats
#
# Tests for dot_local/bin/executable_claude-rc, which keeps a `claude
# remote-control` server running per repo as a LaunchAgent. The script runs as
# chezmoi installs it, against a stubbed launchctl that remembers what is loaded,
# a stubbed claude, and the real plutil, jq and git, all inside the sandbox
# (harness.bash).
#
# `claude-rc ensure`: the agents it writes and loads, and how it repairs them. The helpers are in claude-rc.bash.

bats_require_minimum_version 1.5.0
load harness
load claude-rc

@test "the first ensure installs and loads the server's agent and the updater, and says so and where the log is" {
  repo=$(git_repo dev/dotfiles)
  trust "$repo"
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  [[ $output == *"claude-rc: $repo: started. Log: $HOME/Library/Logs/claude-rc-dev-dotfiles.log"* ]] || false
  [[ $output == *"claude-rc: updater installed; it restarts servers when claude updates"* ]] || false
  [[ $(stub launchctl loaded-labels) == *"$(label_for dotfiles)"* ]] || false
  [[ $(stub launchctl loaded-labels) == *"$UPDATER"* ]] || false
  [ -f "$(agents)/$(label_for dotfiles).plist" ]
}

@test "the agent runs claude remote-control in the repo, per-session worktrees, auto permissions, from login, restarted if it dies, logging to ~/Library/Logs/claude-rc-<slug>.log" {
  repo=$(serve dotfiles)
  plist=$(agents)/$(label_for dotfiles).plist
  run plutil -lint -s "$plist"
  [ "$status" -eq 0 ]
  [ "$(plist_field "$plist" Label)" = "$(label_for dotfiles)" ]
  [ "$(plist_field "$plist" WorkingDirectory)" = "$repo" ]
  [ "$(plutil -extract ProgramArguments json -o - "$plist" | jq -r 'join(" ")')" = \
    "$HOME/.local/bin/claude remote-control --spawn=worktree --permission-mode auto --no-create-session-in-dir --name dotfiles" ]
  [ "$(plist_field "$plist" RunAtLoad)" = true ]
  [ "$(plist_field "$plist" KeepAlive)" = true ]
  [ "$(plist_field "$plist" StandardOutPath)" = "$HOME/Library/Logs/claude-rc-dev-dotfiles.log" ]
}

# launchd's WatchPaths never fires when a watched symlink is repointed, which is how
# an update installs a new claude, but it does fire for a change to the folder
# holding the link.
@test "the updater runs restart --if-updated whenever the folder holding claude changes, with Homebrew on its PATH, since launchd's default has none" {
  serve dotfiles >/dev/null
  plist=$(agents)/$UPDATER.plist
  [ "$(plutil -extract ProgramArguments json -o - "$plist" | jq -r 'join(" ")')" = "$HOME/.local/bin/claude-rc restart --if-updated" ]
  [ "$(plutil -extract WatchPaths json -o - "$plist" | jq -r '.[]')" = "$HOME/.local/bin" ]
  [[ $(plist_field "$plist" EnvironmentVariables.PATH) == *:/opt/homebrew/bin:* ]] || false
}

@test "paths with & < > are escaped in the agent, and read back unchanged" {
  repo=$(git_repo 'dev/a&b<c>')
  trust "$repo"
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  plist=$(agents)/$PREFIX.dev-a-b-c-.plist
  run plutil -lint -s "$plist"
  [ "$status" -eq 0 ]
  [ "$(plist_field "$plist" WorkingDirectory)" = "$repo" ]
  [ "$(plutil -extract ProgramArguments json -o - "$plist" | jq -r '.[-1]')" = 'a&b<c>' ]
}

@test "the label is the path under HOME with slashes and spaces turned into dashes" {
  repo=$(git_repo 'dev/my repo')
  trust "$repo"
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  [ -f "$(agents)/$PREFIX.dev-my-repo.plist" ]
}

@test "two paths that flatten to the same slug get distinct labels" {
  first=$(serve foo-bar)
  second=$(git_repo dev/foo/bar)
  trust "$second"
  run claude-rc ensure "$second"
  [ "$status" -eq 0 ]
  [ "$(ls "$(agents)" | grep -c "^$PREFIX\.")" -eq 2 ]
  collided=$(ls "$(agents)" | grep -E "^$PREFIX\.dev-foo-bar-[0-9a-f]{8}\.plist$")
  [ "$(plist_field "$(agents)/$collided" WorkingDirectory)" = "$second" ]
  [ "$(plist_field "$(agents)/$(label_for foo-bar).plist" WorkingDirectory)" = "$first" ]
}

@test "a second ensure reuses the repo's label rather than minting another" {
  repo=$(serve dotfiles)
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  [ "$(ls "$(agents)" | grep -c "^$PREFIX\.")" -eq 1 ]
}

@test "ensure is a no-op for a server that is up to date and running" {
  repo=$(serve dotfiles)
  before=$(mutations)
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  [[ $output =~ "claude-rc: $repo: already running (pid "[0-9]+")" ]] || false
  [ "$(mutations)" = "$before" ]
}

@test "ensure says launchd is about to start a server that is loaded but not running yet" {
  repo=$(serve dotfiles)
  stub launchctl loaded "$(label_for dotfiles)"
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  [[ $output == *"claude-rc: $repo: loaded; launchd is about to start it. Log: "* ]] || false
}

@test "ensure exits 1 for a server that is loaded but failing, and points at the log" {
  repo=$(serve dotfiles)
  stub launchctl loaded "$(label_for dotfiles)" exit=78
  run claude-rc ensure "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"loaded but failing (last exit 78)"* ]] || false
  [[ $output == *"See $HOME/Library/Logs/claude-rc-dev-dotfiles.log"* ]] || false
}

@test "ensure still repairs the updater when the server is failing" {
  repo=$(serve dotfiles)
  stub launchctl loaded "$(label_for dotfiles)" exit=78
  rm "$(agents)/$UPDATER.plist"
  run claude-rc ensure "$repo"
  [ "$status" -eq 1 ]
  [ -f "$(agents)/$UPDATER.plist" ]
}

@test "ensure loads a server whose agent is installed but not loaded" {
  repo=$(serve dotfiles)
  in_sandbox launchctl bootout "$DOMAIN/$(label_for dotfiles)"
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  [[ $output == *"$repo: started."* ]] || false
  [[ $(stub launchctl loaded-labels) == *"$(label_for dotfiles)"* ]] || false
}

@test "ensure rewrites and reloads an agent that differs from what the script writes now" {
  repo=$(serve dotfiles)
  plist=$(agents)/$(label_for dotfiles).plist
  make_stale "$plist"
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  [[ $output == *"$repo: started."* ]] || false
  [ "$(plutil -extract ProgramArguments json -o - "$plist" | jq -r '.[3]')" = --permission-mode ]
  [ "$(mutations | tail -2)" = "bootout $DOMAIN/$(label_for dotfiles)
bootstrap $DOMAIN $plist" ]
}

@test "ensure waits for launchd to finish unloading before it loads the new agent" {
  repo=$(serve dotfiles)
  make_stale "$(agents)/$(label_for dotfiles).plist"
  stub launchctl unload-lag 3
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  [[ $(stub launchctl loaded-labels) == *"$(label_for dotfiles)"* ]] || false
  [ -n "$(stub sleep calls)" ]   # it did wait, so the run above exercised the wait
}

@test "ensure gives up, and loads nothing, when launchd never finishes unloading" {
  repo=$(serve dotfiles)
  make_stale "$(agents)/$(label_for dotfiles).plist"
  stub launchctl unload-lag forever
  before=$(mutations)
  run claude-rc ensure "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"launchd is still unloading $(label_for dotfiles)"* ]] || false
  [ "$(mutations)" = "$before
bootout $DOMAIN/$(label_for dotfiles)" ]
}

@test "ensure exits 1 when launchctl cannot load the agent" {
  repo=$(git_repo dev/dotfiles)
  trust "$repo"
  stub launchctl fail bootstrap 5 'Bootstrap failed: 5: Input/output error'
  run claude-rc ensure "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"launchctl could not load $(agents)/$(label_for dotfiles).plist"* ]] || false
}

@test "ensure warns, and still succeeds, when ~/.local/bin/claude-rc is not installed" {
  repo=$(git_repo dev/dotfiles)
  trust "$repo"
  rm "$HOME/.local/bin/claude-rc"
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
  [[ $output == *"warning: updater: $HOME/.local/bin/claude-rc is missing (run: chezmoi apply)"* ]] || false
}
