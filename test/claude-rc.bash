# Helpers for the claude-rc test files, which load this after the harness.

PREFIX=com.bravely.claude-remote-control
UPDATER=com.bravely.claude-rc-updater

setup() {
  sandbox_init
  echo '{"remoteDialogSeen": true}' >"$HOME/.claude.json"   # Remote Control enabled on this Mac
}

# git_repo PATH: a checkout with one commit at ~/PATH. Prints its path.
git_repo() {
  mkdir -p "$HOME/$1"
  in_sandbox git -C "$HOME/$1" init -q || return 1
  in_sandbox git -C "$HOME/$1" commit -q --allow-empty -m init || return 1
  echo "$HOME/$1"
}

# git_worktree REPO PATH BRANCH: a linked worktree of REPO at ~/PATH.
git_worktree() {
  in_sandbox git -C "$1" worktree add -q "$HOME/$2" -b "$3" || return 1
  echo "$HOME/$2"
}

# git_submodule PARENT PATH: a submodule of PARENT at PARENT/PATH. Prints its path.
git_submodule() {
  local upstream
  upstream=$(git_repo "upstream-of-${2//\//-}") || return 1
  in_sandbox git -C "$1" submodule add -q "$upstream" "$2" || return 1
  echo "$1/$2"
}

# trust DIR...: the folder-trust prompt was accepted there.
trust() {
  local dir json
  json=$(cat "$HOME/.claude.json")
  for dir in "$@"; do
    json=$(jq --arg d "$dir" '.projects[$d] = {hasTrustDialogAccepted: true}' <<<"$json")
  done
  printf '%s\n' "$json" >"$HOME/.claude.json"
}

# serve NAME: a trusted checkout at ~/dev/NAME whose server is installed. Prints its path.
# Callers run it in $(...), where bash 3.2 does not stop at a failing command, so every
# step here returns explicitly.
serve() {
  local dir
  dir=$(git_repo "dev/$1") || return 1
  trust "$dir" || return 1
  run claude-rc ensure "$dir"
  [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
  echo "$dir"
}

# label_for NAME: the label of the server for ~/dev/NAME.
label_for() { echo "$PREFIX.dev-${1//\//-}"; }

agents() { echo "$HOME/Library/LaunchAgents"; }

# What reached launchd, other than looking: the calls that change what is loaded.
mutations() { stub launchctl calls | grep -E '^(bootstrap|bootout|kickstart)' || true; }

plist_field() { plutil -extract "$2" raw -o - "$1"; }















# Nothing reached the machine: no agents directory, nothing loaded.
nothing_installed() {
  [ ! -e "$(agents)" ]
  [ -z "$(stub launchctl loaded-labels)" ]
  [ -z "$(mutations)" ]
}



















# An agent written by an older version of the script, as launchd has it loaded.
make_stale() {
  sed 's/--permission-mode/--permission-mode-old/' "$1" >"$1.old"
  mv "$1.old" "$1"
}
