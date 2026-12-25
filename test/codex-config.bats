#!/usr/bin/env bats
#
# Tests for dot_codex/modify_config.toml, which keeps Codex's ChatGPT login in the
# macOS keychain instead of a plain-text ~/.codex/auth.json. Codex writes its own
# settings into the same file, so chezmoi edits that one line and keeps the rest.

bats_require_minimum_version 1.5.0
load harness

KEYRING='cli_auth_credentials_store = "keyring"'

setup() {
  sandbox_init
  chezmoi_config
}

apply() { chezmoi_apply "$HOME/.codex/config.toml"; }

@test "writes the keychain setting on a Mac where Codex has never run" {
  apply
  [ "$(cat "$HOME/.codex/config.toml")" = "$KEYRING" ]
}

@test "keeps the settings Codex wrote, with the keychain setting above them" {
  mkdir -p "$HOME/.codex"
  printf 'model = "gpt-6.2-sol"\n\n[projects."/Users/me/dev/app"]\ntrust_level = "trusted"\n' \
    >"$HOME/.codex/config.toml"
  apply
  [ "$(cat "$HOME/.codex/config.toml")" = "$KEYRING
model = \"gpt-6.2-sol\"

[projects.\"/Users/me/dev/app\"]
trust_level = \"trusted\"" ]
}

@test "moves a plain-text store back to the keychain" {
  mkdir -p "$HOME/.codex"
  printf 'cli_auth_credentials_store = "file"\nmodel = "gpt-6.2-sol"\n' >"$HOME/.codex/config.toml"
  apply
  [ "$(cat "$HOME/.codex/config.toml")" = "$KEYRING
model = \"gpt-6.2-sol\"" ]
}

@test "leaves a file that already uses the keychain unchanged" {
  mkdir -p "$HOME/.codex"
  printf '%s\nmodel = "gpt-6.2-sol"\n' "$KEYRING" >"$HOME/.codex/config.toml"
  apply
  [ "$(cat "$HOME/.codex/config.toml")" = "$KEYRING
model = \"gpt-6.2-sol\"" ]
}

@test "replaces an indented setting instead of defining the key twice" {
  mkdir -p "$HOME/.codex"
  printf '  cli_auth_credentials_store = "file"\n[notice]\nhide_full_access_warning = true\n' \
    >"$HOME/.codex/config.toml"
  apply
  [ "$(cat "$HOME/.codex/config.toml")" = "$KEYRING
[notice]
hide_full_access_warning = true" ]
}

@test "keeps a [ that starts a line inside a value, and a store set in a profile" {
  mkdir -p "$HOME/.codex"
  cat >"$HOME/before.toml" <<'EOF'
developer_instructions = """
[ ] be concise
"""
nested = [
[1, 2],
]

  [profiles.work]
cli_auth_credentials_store = "file"
EOF
  cp "$HOME/before.toml" "$HOME/.codex/config.toml"
  apply
  [ "$(cat "$HOME/.codex/config.toml")" = "$KEYRING
$(cat "$HOME/before.toml")" ]
}
