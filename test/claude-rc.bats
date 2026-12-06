#!/usr/bin/env bats
#
# Tests for dot_local/bin/executable_claude-rc, which keeps a `claude
# remote-control` server running per repo as a LaunchAgent. The script runs as
# chezmoi installs it, against a stubbed launchctl that remembers what is loaded,
# a stubbed claude, and the real plutil, jq and git, all inside the sandbox
# (harness.bash).
#
# Usage, what it refuses, and which checkout a directory serves. The helpers are in claude-rc.bash.

bats_require_minimum_version 1.5.0
load harness
load claude-rc

@test "usage: no command prints usage on stderr and exits 2" {
  run --separate-stderr claude-rc
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [[ $stderr == "Usage: claude-rc ensure"* ]] || false
}

@test "usage: --help prints usage on stdout and exits 0" {
  run --separate-stderr claude-rc --help
  [ "$status" -eq 0 ]
  [[ $output == "Usage: claude-rc ensure"* ]] || false
  [ -z "$stderr" ]
}

@test "usage: an unknown command exits 2" {
  run claude-rc bounce
  [ "$status" -eq 2 ]
}

@test "usage: ensure with two directories exits 2" {
  run claude-rc ensure /a /b
  [ "$status" -eq 2 ]
}

@test "usage: status takes no directory" {
  run claude-rc status /a
  [ "$status" -eq 2 ]
}

@test "refuses when jq is not installed" {
  hide jq
  run claude-rc status
  [ "$status" -eq 1 ]
  [[ $output == *"jq is not installed"* ]] || false
}

@test "refuses when claude is neither in ~/.local/bin nor on PATH" {
  rm "$HOME/.local/bin/claude"
  hide claude
  run claude-rc status
  [ "$status" -eq 1 ]
  [[ $output == *"claude not found at $HOME/.local/bin/claude or on PATH"* ]] || false
}

@test "without ~/.local/bin/claude, the server and updater use the claude on PATH" {
  # As Homebrew installs it: only in a directory on PATH.
  claude=$HOME/brew/bin/claude
  mkdir -p "${claude%/*}"
  mv "$HOME/.local/bin/claude" "$claude"
  SANDBOX_PATH=${claude%/*}:$SANDBOX_PATH
  serve dotfiles >/dev/null
  [ "$(plutil -extract ProgramArguments json -o - "$(agents)/$(label_for dotfiles).plist" | jq -r '.[0]')" = "$claude" ]
  [ "$(plutil -extract WatchPaths json -o - "$(agents)/$UPDATER.plist" | jq -r '.[]')" = "${claude%/*}" ]
}

@test "the native install in ~/.local/bin wins over a claude earlier on PATH" {
  mkdir -p "$HOME/brew/bin"
  cp "$HOME/.local/bin/claude" "$HOME/brew/bin/claude"
  SANDBOX_PATH=$HOME/brew/bin:$SANDBOX_PATH
  serve dotfiles >/dev/null
  [ "$(plutil -extract ProgramArguments json -o - "$(agents)/$(label_for dotfiles).plist" | jq -r '.[0]')" = "$HOME/.local/bin/claude" ]
}

@test "ensure with no directory serves the one it is run in" {
  repo=$(git_repo dev/dotfiles)
  trust "$repo"
  cd "$repo"
  run claude-rc ensure
  [ "$status" -eq 0 ]
  [[ $output == "claude-rc: $repo: started."* ]] || false
}

@test "a subdirectory serves the checkout that contains it" {
  repo=$(git_repo dev/dotfiles)
  trust "$repo"
  mkdir "$repo/src"
  run claude-rc ensure "$repo/src"
  [ "$status" -eq 0 ]
  [ "$(plist_field "$(agents)/$(label_for dotfiles).plist" WorkingDirectory)" = "$repo" ]
}

@test "a linked worktree serves its main checkout, so all of a repo's worktrees share one server" {
  repo=$(git_repo dev/dotfiles)
  worktree=$(git_worktree "$repo" dev/dotfiles-wip wip)
  trust "$repo"
  run claude-rc ensure "$worktree"
  [ "$status" -eq 0 ]
  [ "$(plist_field "$(agents)/$(label_for dotfiles).plist" WorkingDirectory)" = "$repo" ]
  [ "$(ls "$(agents)" | grep -c "^$PREFIX\.")" -eq 1 ]
}

@test "a submodule is served as itself, not as the repo that holds it" {
  parent=$(git_repo dev/parent)
  sub=$(git_submodule "$parent" libs/sub)
  trust "$sub"
  run claude-rc ensure "$sub"
  [ "$status" -eq 0 ]
  [ "$(plist_field "$(agents)/$(label_for parent/libs/sub).plist" WorkingDirectory)" = "$sub" ]
}

@test "a directory outside any checkout is refused" {
  mkdir -p "$HOME/dev/notes"
  run claude-rc ensure "$HOME/dev/notes"
  [ "$status" -eq 1 ]
  [[ $output == *"is not inside a git checkout"* ]] || false
}

@test "refuses when claude is not logged in" {
  repo=$(git_repo dev/dotfiles)
  trust "$repo"
  stub claude logged-out
  run claude-rc ensure "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"not logged in"* ]] || false
  nothing_installed
}

@test "refuses a folder that has not been trusted" {
  repo=$(git_repo dev/dotfiles)
  run claude-rc ensure "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"hasn't been trusted yet"* ]] || false
  nothing_installed
}

@test "refuses a folder whose trust was declined, not just never asked" {
  repo=$(git_repo dev/dotfiles)
  jq --arg d "$repo" '.projects[$d] = {hasTrustDialogAccepted: false}' "$HOME/.claude.json" >"$HOME/c.json"
  mv "$HOME/c.json" "$HOME/.claude.json"
  run claude-rc ensure "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"hasn't been trusted yet"* ]] || false
}

@test "accepts a folder trusted through an ancestor" {
  repo=$(git_repo dev/dotfiles)
  trust "$HOME/dev"
  run claude-rc ensure "$repo"
  [ "$status" -eq 0 ]
}

@test "refuses when there is no ~/.claude.json at all" {
  repo=$(git_repo dev/dotfiles)
  rm "$HOME/.claude.json"
  run claude-rc ensure "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"hasn't been trusted yet"* ]] || false
  nothing_installed
}

@test "refuses until Remote Control has been enabled on this Mac" {
  repo=$(git_repo dev/dotfiles)
  echo '{}' >"$HOME/.claude.json"
  trust "$repo"
  run claude-rc ensure "$repo"
  [ "$status" -eq 1 ]
  [[ $output == *"Remote Control hasn't been enabled"* ]] || false
  nothing_installed
}
