#!/bin/sh
#
# Warn on every apply when this Mac's signing key is close to the date sc_auth gives
# it, or gone from the Secure Enclave. machine-key check only warns, and nothing here
# fails the apply: a key that still signs today shouldn't block the rest of it.

[ -x "$HOME/.local/bin/machine-key" ] || exit 0
"$HOME/.local/bin/machine-key" check || true
