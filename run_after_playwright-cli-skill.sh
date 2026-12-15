#!/bin/sh
#
# Give Claude Code the Playwright CLI's own skill, so a session knows how to drive
# a browser, record video and attach it to a PR with playwright-cli. The CLI
# writes it to ~/.claude/skills/playwright-cli/ and overwrites any copy there, so
# reinstalling it on every apply keeps it in step with the installed version. Runs on every apply: on a new machine
# playwright-cli arrives with `mise install`, which an apply runs once mise is
# installed, so until then this does nothing.

set -eu

command -v playwright-cli >/dev/null 2>&1 || exit 0
playwright-cli install --skills --global >/dev/null
