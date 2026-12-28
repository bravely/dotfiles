#!/bin/sh
#
# List what ~/Brewfile names and this Mac doesn't have, so a package another machine
# added isn't missed. It only reports: installing can be large, so that waits for me.
# Runs on every apply, not only when the Brewfile changes, so the reminder stays until
# the packages are installed.
#
# --no-upgrade leaves out packages that are installed but outdated. Without
# HOMEBREW_NO_AUTO_UPDATE, brew bundle would run brew update first.

set -eu

command -v brew >/dev/null 2>&1 || exit 0

# brew reports on stderr, along with warnings of its own.
report=$(HOMEBREW_NO_AUTO_UPDATE=1 brew bundle check --verbose --no-upgrade --file="$HOME/Brewfile" 2>&1) && exit 0
missing=$(printf '%s\n' "$report" | sed -n 's/^→ /  /p')

if [ -n "$missing" ]; then
  echo "This Mac is behind ~/Brewfile:"
  echo "$missing"
  echo "To catch up: brew bundle --file=~/Brewfile --no-upgrade"
else
  echo "brew bundle check failed:"
  echo "$report"
fi
