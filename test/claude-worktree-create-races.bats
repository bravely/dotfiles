#!/usr/bin/env bats
#
# Tests for claude-worktree-create, the WorktreeCreate hook that makes a Claude Code
# worktree session's worktree a jj workspace. Each test feeds the hook the JSON Claude
# Code sends and reads what it printed, plus what jj, git and the disk show afterwards.
# The hook runs as chezmoi installs it, over the real jjw-cmd, jj and git, in
# repositories built under the test's fake HOME.
#
# Sessions that Claude Code starts at the same moment. The helpers are in claude-worktree-create.bash.

bats_require_minimum_version 1.5.0
load harness
load claude-worktree-create

@test "sessions started at once in a git-only repo all start, in their own workspaces" {
  git_repo_with_trunk shop
  start_sessions_at_once shop 3
}

# One round lets through a lock that covers only colocating about one time in five, so it
# takes three to catch that every time.
@test "sessions started at once in a colocated repo all start, in their own workspaces, round after round" {
  for round in 1 2 3; do
    git_repo_with_trunk "shop$round"
    colocate "shop$round"
    start_sessions_at_once "shop$round" 8
  done
}
