#!/usr/bin/env bats
#
# Tests for machine-key, which gives a machine its own key to sign commits and push to
# GitHub unattended, revokes one, and warns before a Secure Enclave key's date. It
# runs as chezmoi installs it, against stubbed sc_auth, ssh-keygen, gh, op and uname,
# with a chezmoi source of its own (the repo's data file, without its entries) so the
# entries it writes land in the sandbox.

bats_require_minimum_version 1.5.0
load harness

setup() {
  sandbox_init
  mkdir -p "$SANDBOX/source/.chezmoidata" "$SANDBOX/source/.chezmoitemplates" "$HOME/.ssh"
  # The repo's data file without its entries, so a test run on a machine that has a key
  # starts from no key, the same as anywhere else.
  sed '/^\[machineKeys\./,$d' "$REPO_ROOT/.chezmoidata/machine-keys.toml" \
    >"$SANDBOX/source/.chezmoidata/machine-keys.toml"
  cp "$REPO_ROOT/.chezmoitemplates/machine-key.json" "$SANDBOX/source/.chezmoitemplates/"
  chezmoi_config source="$SANDBOX/source"
  HOST=$(in_sandbox chezmoi execute-template '{{ .chezmoi.hostname }}')
  TODAY=$(date +%F)
  ENTRY=$HOST-$TODAY
}

# This machine's unrevoked entry, as the templates see it: JSON, {} when none.
active_key() { in_sandbox chezmoi execute-template '{{ includeTemplate "machine-key.json" . }}'; }

# An entry in the source's data file, as `machine-key add` would have written it.
with_entry() {
  cat >>"$SANDBOX/source/.chezmoidata/machine-keys.toml" <<TOML

[machineKeys."$1"]
machine = "$2"
publicKey = "$3"
keyFile = ".ssh/id_ecdsa_sk_rk_github-$1"
secureEnclave = true
created = "2026-11-01"
TOML
}

@test "add on a Mac: makes a Secure Enclave key that can't leave the machine and needs no Touch ID" {
  run machine-key add
  [ "$status" -eq 0 ]
  [ "$(stub sc_auth calls | grep create)" = "create-ctk-identity -l github-$ENTRY -k p-256-ne -t none" ]
  [ -f "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY" ]
  [ -f "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY.pub" ]
}

@test "add on a Mac: answers the key's PIN prompt with its empty PIN, so the run never waits at the terminal" {
  run machine-key add
  [ "$status" -eq 0 ]
  [ "$(stub ssh-keygen pins)" = "askpass:" ]
}

@test "add: registers the key on GitHub for login and for signing, titled with the machine's name" {
  run machine-key add
  [ "$status" -eq 0 ]
  pub=$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY.pub
  stub gh calls | grep -qxF "ssh-key add $pub --title $HOST --type authentication"
  stub gh calls | grep -qxF "ssh-key add $pub --title $HOST --type signing"
}

# The stubs record each call as the bash that runs them quotes it, and macOS's bash 3.2
# escapes the commas in a scope list.

@test "add: holds GitHub's admin key scopes only for the run, keeping the read ones after" {
  run machine-key add
  [ "$status" -eq 0 ]
  [ "$(stub gh calls | head -1)" = 'auth refresh -h github.com -s admin:public_key\,admin:ssh_signing_key' ]
  [ "$(stub gh calls | tail -1)" = 'auth refresh -h github.com -s read:public_key\,read:ssh_signing_key\,read:gpg_key -r admin:public_key\,admin:ssh_signing_key' ]
}

@test "add: drops the admin scopes even when GitHub turns the key away" {
  stub gh fail 'ssh-key add' 1 'key is already in use'
  run machine-key add
  [ "$status" -ne 0 ]
  [ "$(stub gh calls | tail -1)" = 'auth refresh -h github.com -s read:public_key\,read:ssh_signing_key\,read:gpg_key -r admin:public_key\,admin:ssh_signing_key' ]
}

@test "add: writes this machine's entry, so its templates sign and push with the new key" {
  run machine-key add
  [ "$status" -eq 0 ]
  key=$(active_key)
  [ "$(jq -r .machine <<<"$key")" = "$HOST" ]
  [ "$(jq -r .publicKey <<<"$key")" = "sk-ecdsa-sha2-nistp256@openssh.com AAAAgithub-$ENTRY" ]
  [ "$(jq -r .keyFile <<<"$key")" = ".ssh/id_ecdsa_sk_rk_github-$ENTRY" ]
  [ "$(jq -r .secureEnclave <<<"$key")" = true ]
  [ "$(jq -r .created <<<"$key")" = "$TODAY" ]
}

# field LABEL: the value of the field LABEL in the 1Password item last sent to op.
field() { stub op sent | jq -r --arg l "$1" '.fields[] | select(.label == $l) | .value'; }

@test "add on a Mac: records the key in 1Password as an inventory note, since the key itself can't leave the machine" {
  run machine-key add
  [ "$status" -eq 0 ]
  [ "$(stub op calls | tail -1)" = "item create --tags machine-key --format json -" ]
  [ "$(stub op sent | jq -r .title)" = "SSH key — $HOST" ]
  [ "$(stub op sent | jq -r .category)" = SECURE_NOTE ]
  [ "$(field 'public key')" = "sk-ecdsa-sha2-nistp256@openssh.com AAAAgithub-$ENTRY" ]
  [ "$(field fingerprint)" = "SHA256:fp-id_ecdsa_sk_rk_github-$ENTRY.pub" ]
  [ "$(field 'GitHub title')" = "$HOST" ]
  [ "$(field created)" = "$TODAY" ]
  [ "$(field 'valid to')" = 2027-12-05 ]
  [ "$(stub op sent | jq '[.fields[] | select(.type == "SSHKEY")] | length')" -eq 0 ]
}

# GitHub already holds this run's new key, as a run that registered it and then failed
# would leave it.
github_has_new_key() {
  stub gh route user/keys <<JSON
[{"id": 301, "key": "$1", "title": "$HOST"}]
JSON
  stub gh route user/ssh_signing_keys <<JSON
[{"id": 401, "key": "$1", "title": "$HOST"}]
JSON
}

@test "add on a Mac: when 1Password turns the item away, takes back the key it made, here and on GitHub, so a rerun starts clean" {
  github_has_new_key "sk-ecdsa-sha2-nistp256@openssh.com AAAAgithub-$ENTRY"
  stub op fail 'item create' 1 '[ERROR] vault is locked'
  run machine-key add
  [ "$status" -ne 0 ]
  [ -z "$(stub sc_auth labels)" ]
  [ ! -e "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY" ] || false
  [ ! -e "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY.pub" ] || false
  [ "$(stub gh calls | grep -- '-X DELETE')" = "api -X DELETE user/keys/301
api -X DELETE user/ssh_signing_keys/401" ]
  [ "$(stub gh calls | tail -1)" = 'auth refresh -h github.com -s read:public_key\,read:ssh_signing_key\,read:gpg_key -r admin:public_key\,admin:ssh_signing_key' ]
  [ "$(active_key)" = '{}' ]
}

@test "add on a Mac: when GitHub turns the key away, takes back the Secure Enclave key, and leaves other keys alone" {
  stub sc_auth identity github-other-2026-01-01
  stub gh fail 'ssh-key add' 1 'key is already in use'
  run machine-key add
  [ "$status" -ne 0 ]
  [ "$(stub sc_auth labels)" = github-other-2026-01-01 ]
  [ ! -e "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY" ] || false
}

DROP_SCOPES='auth refresh -h github.com -s read:public_key\,read:ssh_signing_key\,read:gpg_key -r admin:public_key\,admin:ssh_signing_key'

@test "add on a Mac: takes back what it made and drops the admin scopes even when it can't write to stderr" {
  github_has_new_key "sk-ecdsa-sha2-nistp256@openssh.com AAAAgithub-$ENTRY"
  stub op fail 'item create' 1 '[ERROR] vault is locked'
  run in_sandbox bash -c 'exec "$0" add 2>&-' "$SUITE_HOME/.local/bin/machine-key"
  [ "$status" -ne 0 ]
  [ -z "$(stub sc_auth labels)" ]
  [ ! -e "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY" ] || false
  [ "$(stub gh calls | tail -1)" = "$DROP_SCOPES" ]
}

# add_signalled_at_1password SIGNAL: runs add in a process group of its own, as a
# terminal does, and sends SIGNAL to the group while 1Password is creating the item.
add_signalled_at_1password() {
  github_has_new_key "sk-ecdsa-sha2-nistp256@openssh.com AAAAgithub-$ENTRY"
  stub op hang 'item create'
  in_sandbox bash -c '
    set -m
    "$0" add >/dev/null 2>&1 &
    pid=$!
    i=0
    while [ ! -e "$STUB_STATE/op/hanging" ] && [ "$i" -lt 100 ]; do i=$((i + 1)); /bin/sleep 0.1; done
    kill -"$1" -- -"$pid"
    wait "$pid" || true' "$SUITE_HOME/.local/bin/machine-key" "$1"
}

@test "add on a Mac: a hangup at the 1Password step, as closing the terminal sends, takes back what it made" {
  add_signalled_at_1password HUP
  [ -z "$(stub sc_auth labels)" ]
  [ ! -e "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY" ] || false
  [ "$(stub gh calls | grep -- '-X DELETE')" = "api -X DELETE user/keys/301
api -X DELETE user/ssh_signing_keys/401" ]
  [ "$(stub gh calls | tail -1)" = "$DROP_SCOPES" ]
}

@test "add on a Mac: being terminated at the 1Password step takes back what it made" {
  add_signalled_at_1password TERM
  [ -z "$(stub sc_auth labels)" ]
  [ "$(stub gh calls | grep -c -- '-X DELETE')" -eq 2 ]
}

@test "add: a failure after the entry is written keeps the key, since the run finished" {
  run in_sandbox bash -c 'exec "$0" add >&-' "$SUITE_HOME/.local/bin/machine-key"
  [ "$(active_key | jq -r .keyFile)" = ".ssh/id_ecdsa_sk_rk_github-$ENTRY" ]
  [ "$(stub sc_auth labels)" = "github-$ENTRY" ]
  [ -e "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY" ]
  [ -z "$(stub gh calls | grep -- '-X DELETE')" ]
}

@test "add: when writing its entry fails, deletes the 1Password item it made, so a rerun doesn't make a second" {
  chmod a-w "$SANDBOX/source/.chezmoidata/machine-keys.toml"
  run machine-key add
  [ "$status" -ne 0 ]
  [ "$(stub op calls | tail -1)" = "item delete item-1" ]
}

@test "add: says so when 1Password keeps the item it made" {
  chmod a-w "$SANDBOX/source/.chezmoidata/machine-keys.toml"
  stub op fail 'item delete' 1 '[ERROR] vault is locked'
  run machine-key add
  [ "$status" -ne 0 ]
  [[ $output == *"couldn't delete 1Password item item-1"* ]] || false
}

@test "add on a Mac: leaves no temp directory when downloading the key's handle fails" {
  stub ssh-keygen fail '-w' 1 'sk_load_resident failed'
  run machine-key add
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$SANDBOX/tmp")" ]
}

@test "add on a Mac: leaves no temp directory of every Secure Enclave key's handle when it can't move its own into ~/.ssh" {
  stub sc_auth identity github-other-2026-01-01
  chmod a-w "$HOME/.ssh"
  run machine-key add
  chmod u+w "$HOME/.ssh"
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$SANDBOX/tmp")" ]
  [ "$(stub sc_auth labels)" = github-other-2026-01-01 ]
}

@test "add: says so when GitHub keeps one of the keys it made, and still deletes the other" {
  github_has_new_key "sk-ecdsa-sha2-nistp256@openssh.com AAAAgithub-$ENTRY"
  stub op fail 'item create' 1 '[ERROR] vault is locked'
  stub gh fail 'api -X DELETE user/keys/' 1 'gh: HTTP 502'
  run machine-key add
  [ "$status" -ne 0 ]
  [[ $output == *"couldn't delete the key from GitHub"* ]] || false
  stub gh calls | grep -qxF 'api -X DELETE user/ssh_signing_keys/401'
}

@test "add: says so when it can't read GitHub's key lists to delete its key" {
  stub op fail 'item create' 1 '[ERROR] vault is locked'
  stub gh route-fails user/keys
  run machine-key add
  [ "$status" -ne 0 ]
  [[ $output == *"couldn't delete the key from GitHub"* ]] || false
}

@test "add on a Mac: says so when it can't find its key in the Secure Enclave to delete it" {
  stub op fail 'item create' 1 '[ERROR] vault is locked'
  stub sc_auth fail list-ctk-identities 1 'sc_auth: error'
  run machine-key add
  [ "$status" -ne 0 ]
  [[ $output == *"couldn't delete github-$ENTRY from the Secure Enclave"* ]] || false
}

@test "add on a Mac: fails, recording nothing, when it can't read its key's date from sc_auth" {
  stub sc_auth fail list-ctk-identities 1 'sc_auth: error'
  run machine-key add
  [ "$status" -ne 0 ]
  [[ $output == *"the Secure Enclave has no key labelled github-$ENTRY"* ]] || false
  ! stub op calls | grep -q 'item create' || false
  [ "$(active_key)" = '{}' ]
}

# This machine's key from earlier today, already revoked: its entry, dated, and its
# Secure Enclave key, which revoke leaves in place.
revoked_today() {
  with_entry "$ENTRY" "$HOST" "sk-ecdsa-sha2-nistp256@openssh.com AAAAold"
  echo "revoked = \"$TODAY\"" >>"$SANDBOX/source/.chezmoidata/machine-keys.toml"
  stub sc_auth identity "github-$ENTRY"
  touch "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY" "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY.pub"
}

@test "add on a Mac: replacing a key the day it was made gives the new one names of its own" {
  revoked_today
  run machine-key add
  [ "$status" -eq 0 ]
  [ "$(active_key | jq -r .keyFile)" = ".ssh/id_ecdsa_sk_rk_github-$ENTRY-2" ]
  [ "$(entry "$ENTRY" | jq -r .revoked)" = "$TODAY" ]
  [ "$(stub sc_auth labels)" = "github-$ENTRY
github-$ENTRY-2" ]
}

@test "add on a Mac: a failed replacement the day the key was made leaves the old key alone" {
  revoked_today
  stub op fail 'item create' 1 '[ERROR] vault is locked'
  run machine-key add
  [ "$status" -ne 0 ]
  [ "$(stub sc_auth labels)" = "github-$ENTRY" ]
  [ -e "$HOME/.ssh/id_ecdsa_sk_rk_github-$ENTRY" ]
}

@test "add on WSL: replacing a key the day it was made leaves the old key file alone" {
  stub uname wsl
  with_entry "$ENTRY" "$HOST" "ssh-ed25519 AAAAold"
  echo "revoked = \"$TODAY\"" >>"$SANDBOX/source/.chezmoidata/machine-keys.toml"
  echo old >"$HOME/.ssh/id_ed25519_github-$ENTRY"
  run machine-key add
  [ "$status" -eq 0 ]
  [ "$(active_key | jq -r .keyFile)" = ".ssh/id_ed25519_github-$ENTRY-2" ]
  [ "$(cat "$HOME/.ssh/id_ed25519_github-$ENTRY")" = old ]
}

@test "add: refuses a machine that already has an unrevoked key, and touches nothing" {
  with_entry "$HOST-2026-11-01" "$HOST" "sk-ecdsa-sha2-nistp256@openssh.com AAAAold"
  run machine-key add
  [ "$status" -eq 1 ]
  [[ $output == *"$HOST already has a key"*"machine-key revoke $HOST"* ]] || false
  [ -z "$(stub gh calls)" ]
  [ -z "$(stub sc_auth calls)" ]
  [ -z "$(stub op calls)" ]
}

@test "add: stops before making anything when 1Password isn't signed in, since the run can't finish without it" {
  stub op fail whoami 1 '[ERROR] account is not signed in'
  run machine-key add
  [ "$status" -eq 1 ]
  [[ $output == *"1Password isn't signed in"*"op signin"* ]] || false
  [ -z "$(stub gh calls)" ]
  [ -z "$(stub sc_auth calls)" ]
}

@test "add on WSL: makes an ed25519 key file and hands its private half to 1Password on stdin, never a command line" {
  stub uname wsl
  run machine-key add
  [ "$status" -eq 0 ]
  key_file=$HOME/.ssh/id_ed25519_github-$ENTRY
  [ "$(stub ssh-keygen calls | head -1)" = "-t ed25519 -N '' -C $HOST -f $key_file" ]
  [ -z "$(stub sc_auth calls)" ]
  [ "$(stub op sent | jq -r .category)" = SSH_KEY ]
  [ "$(stub op sent | jq -r '.fields[] | select(.type == "SSHKEY") | .value')" = "$(cat "$key_file")" ]
  ! stub op calls | grep -q secret || false
  ! stub gh calls | grep -q secret || false
  stub gh calls | grep -qxF "ssh-key add $key_file.pub --title $HOST --type signing"
  key=$(active_key)
  [ "$(jq -r .keyFile <<<"$key")" = ".ssh/id_ed25519_github-$ENTRY" ]
  [ "$(jq -r .secureEnclave <<<"$key")" = false ]
}

# entry NAME: the entry NAME from the source's data, as JSON.
@test "add on WSL: when 1Password turns the item away, deletes the key file it made" {
  stub uname wsl
  stub op fail 'item create' 1 '[ERROR] vault is locked'
  run machine-key add
  [ "$status" -ne 0 ]
  [ ! -e "$HOME/.ssh/id_ed25519_github-$ENTRY" ] || false
  [ ! -e "$HOME/.ssh/id_ed25519_github-$ENTRY.pub" ] || false
}

entry() { in_sandbox chezmoi data --format json | jq -c --arg n "$1" '.machineKeys[$n]'; }

# The account's keys on GitHub: nerv's own key, plus one that is someone else's
# business (the shared key), each registered for login and for signing.
github_has_nerv_and_shared_keys() {
  stub gh route user/keys <<'JSON'
[{"id": 101, "key": "sk-ecdsa-sha2-nistp256@openssh.com AAAAnerv", "title": "nerv"},
 {"id": 102, "key": "ssh-ed25519 AAAAshared", "title": "shared"}]
JSON
  stub gh route user/ssh_signing_keys <<'JSON'
[{"id": 201, "key": "ssh-ed25519 AAAAshared", "title": "shared"},
 {"id": 202, "key": "sk-ecdsa-sha2-nistp256@openssh.com AAAAnerv", "title": "nerv"}]
JSON
}

@test "revoke: deletes exactly that machine's key from GitHub, for login and for signing" {
  with_entry nerv-2026-11-01 nerv "sk-ecdsa-sha2-nistp256@openssh.com AAAAnerv"
  github_has_nerv_and_shared_keys
  run machine-key revoke nerv
  [ "$status" -eq 0 ]
  [ "$(stub gh calls | grep -- '-X DELETE')" = "api -X DELETE user/keys/101
api -X DELETE user/ssh_signing_keys/202" ]
}

@test "revoke: dates the machine's entry, so what it signs from today stops verifying, and marks its 1Password item" {
  with_entry nerv-2026-11-01 nerv "sk-ecdsa-sha2-nistp256@openssh.com AAAAnerv"
  github_has_nerv_and_shared_keys
  run machine-key revoke nerv
  [ "$status" -eq 0 ]
  [ "$(entry nerv-2026-11-01 | jq -r .revoked)" = "$TODAY" ]
  [ "$(entry nerv-2026-11-01 | jq -r .publicKey)" = "sk-ecdsa-sha2-nistp256@openssh.com AAAAnerv" ]
  expected=$(in_sandbox bash -c 'printf "%q " "$@"' _ item edit "SSH key — nerv" --tags machine-key,revoked "revoked[text]=$TODAY")
  [ "$(stub op calls | tail -1)" = "${expected% }" ]
}

@test "revoke: refuses a machine with no unrevoked key, and touches nothing" {
  with_entry nerv-2026-11-01 nerv "sk-ecdsa-sha2-nistp256@openssh.com AAAAnerv"
  echo 'revoked = "2026-11-02"' >>"$SANDBOX/source/.chezmoidata/machine-keys.toml"
  for machine in nerv unknown-machine; do
    run machine-key revoke "$machine"
    [ "$status" -eq 1 ]
    [[ $output == *"$machine has no unrevoked key"* ]] || false
  done
  [ -z "$(stub gh calls)" ]
  [ -z "$(stub op calls)" ]
}

@test "revoke: stops before touching GitHub when 1Password isn't signed in" {
  with_entry nerv-2026-11-01 nerv "sk-ecdsa-sha2-nistp256@openssh.com AAAAnerv"
  stub op fail whoami 1 '[ERROR] account is not signed in'
  run machine-key revoke nerv
  [ "$status" -eq 1 ]
  [[ $output == *"1Password isn't signed in"*"op signin"* ]] || false
  [ -z "$(stub gh calls)" ]
  [ "$(entry nerv-2026-11-01 | jq -r 'has("revoked")')" = false ]
}

@test "revoke: still deletes the signing key when GitHub refuses the login key's delete, and fails" {
  with_entry nerv-2026-11-01 nerv "sk-ecdsa-sha2-nistp256@openssh.com AAAAnerv"
  github_has_nerv_and_shared_keys
  stub gh fail 'api -X DELETE user/keys/' 1 'gh: HTTP 502'
  run machine-key revoke nerv
  [ "$status" -ne 0 ]
  [[ $output == *"couldn't delete nerv's key from GitHub"* ]] || false
  stub gh calls | grep -qxF 'api -X DELETE user/ssh_signing_keys/202'
  [ "$(entry nerv-2026-11-01 | jq -r 'has("revoked")')" = false ]
}

@test "revoke: drops the admin scopes even when GitHub refuses a delete" {
  with_entry nerv-2026-11-01 nerv "sk-ecdsa-sha2-nistp256@openssh.com AAAAnerv"
  github_has_nerv_and_shared_keys
  stub gh fail 'api -X DELETE' 1 'gh: Not Found (HTTP 404)'
  run machine-key revoke nerv
  [ "$status" -ne 0 ]
  [ "$(stub gh calls | tail -1)" = 'auth refresh -h github.com -s read:public_key\,read:ssh_signing_key\,read:gpg_key -r admin:public_key\,admin:ssh_signing_key' ]
}

# This machine has a Secure Enclave key that sc_auth says is valid until VALID_TO (M/D/YY).
this_mac_has_key_valid_to() {
  with_entry "$HOST-2026-11-01" "$HOST" "sk-ecdsa-sha2-nistp256@openssh.com AAAAmine"
  stub sc_auth identity "github-$HOST-2026-11-01" "$1"
}

@test "check: warns, without failing, when this Mac's key is within 30 days of the date sc_auth gives it" {
  this_mac_has_key_valid_to "$(date -v+10d +%-m/%-d/%y)"
  run machine-key check
  [ "$status" -eq 0 ]
  [[ $output == *"$HOST's key is valid until $(date -v+10d +%F)"*"machine-key revoke $HOST, then machine-key add"* ]] || false
}

@test "check: says nothing when the date is further off" {
  this_mac_has_key_valid_to "$(date -v+40d +%-m/%-d/%y)"
  run machine-key check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "check: says nothing on a machine with no key of its own, or one whose key is a file" {
  run machine-key check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  cat >>"$SANDBOX/source/.chezmoidata/machine-keys.toml" <<TOML

[machineKeys."$HOST-2026-11-01"]
machine = "$HOST"
publicKey = "ssh-ed25519 AAAAfile"
keyFile = ".ssh/id_ed25519_github-$HOST-2026-11-01"
secureEnclave = false
created = "2026-11-01"
TOML
  run machine-key check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$(stub sc_auth calls)" ]
}

@test "check: warns when the Secure Enclave no longer holds this Mac's key, since nothing can sign" {
  with_entry "$HOST-2026-11-01" "$HOST" "sk-ecdsa-sha2-nistp256@openssh.com AAAAmine"
  run machine-key check
  [ "$status" -eq 0 ]
  [[ $output == *"the Secure Enclave has no key labelled github-$HOST-2026-11-01"* ]] || false
}
