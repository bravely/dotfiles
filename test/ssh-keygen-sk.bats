#!/usr/bin/env bats
#
# Tests for ssh-keygen-sk, the program git and jj sign through on a Mac whose key
# lives in the Secure Enclave. It runs as chezmoi installs it, against the stubbed
# ssh-keygen, which records what it was called with and the SSH_SK_PROVIDER it saw.

bats_require_minimum_version 1.5.0
load harness

@test "runs ssh-keygen with Apple's Secure Enclave library as the security key provider" {
  run ssh-keygen-sk -Y sign -n git -f "$HOME/.ssh/key" /tmp/buffer
  [ "$status" -eq 0 ]
  [ "$(stub ssh-keygen providers)" = /usr/lib/ssh-keychain.dylib ]
}

@test "passes every argument through untouched, spaces included" {
  run ssh-keygen-sk -Y sign -n git -f "$HOME/.ssh/a key" '/tmp/a buffer'
  [ "$status" -eq 0 ]
  [ "$(stub ssh-keygen calls)" = "-Y sign -n git -f $(printf '%q' "$HOME/.ssh/a key") /tmp/a\\ buffer" ]
}

@test "hands back ssh-keygen's exit status, so a failed signature fails the commit" {
  stub ssh-keygen fail '-Y sign' 255 'No FIDO SecurityKeyProvider specified'
  run ssh-keygen-sk -Y sign -n git -f "$HOME/.ssh/key" /tmp/buffer
  [ "$status" -eq 255 ]
  [[ $output == *'No FIDO SecurityKeyProvider specified'* ]] || false
}
