#!/bin/sh
#
# Keep a Remote Control server running for jake-mode, the one repo every machine
# has, so I can start a session in it from my phone. Runs on every apply, so a
# server whose LaunchAgent claude-rc now writes differently, or that was unloaded,
# is put right.
#
# On a new machine the first applies come before claude is installed and before
# the two one-time prompts claude-rc needs, so when ensure can't do its job this
# passes on its message and lets the apply go on. Issue #49 is about making the
# new-machine setup handle that.

set -eu

"$HOME/.local/bin/claude-rc" ensure "$HOME/dev/jake-mode" ||
  echo "claude-rc-jake-mode: skipped, see above; apply again once that is fixed"
