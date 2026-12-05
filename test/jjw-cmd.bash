# Helpers for the jjw-cmd tests (jjw-cmd*.bats), which load this after the harness.

# git_repo NAME: ~/dev/NAME, a git repository with one commit, and no jj.
git_repo() {
  mkdir -p "$HOME/dev/$1"
  in_sandbox git -C "$HOME/dev/$1" init -q || return 1
  in_sandbox git -C "$HOME/dev/$1" commit -q --allow-empty -m init || return 1
}

# colocated_repo NAME: ~/dev/NAME, a git repository that jj has taken over.
colocated_repo() {
  git_repo "$1" || return 1
  (cd "$HOME/dev/$1" && in_sandbox jj git init --colocate) || return 1
}

# put_file PATH CONTENT: PATH, made with its parent directories, holding CONTENT.
put_file() {
  mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" >"$1"
}

# included_files_repo NAME: a colocated repo with a .gitignore and a .worktreeinclude,
# and these files, each holding "secret in <its path>" unless noted:
#   ignored and listed:   .env  config/secrets.json  sub/.env.local  vendor/lib/x/config.json
#   ignored, not listed:  cache.tmp  vendor/lib/x/other.txt
#   listed, not ignored:  notes.env
#   listed and ignored, but tracked (committed with add -f), then edited so that it holds
#   "edited" while the commit holds "committed":  tracked.env  build/out.js
included_files_repo() {
  local repo=$HOME/dev/$1 file
  git_repo "$1" || return 1
  printf '%s\n' .env '.env.*' config/secrets.json vendor/ build/ tracked.env '*.tmp' >"$repo/.gitignore"
  printf '%s\n' .env '.env.*' '*.env' config/secrets.json 'vendor/**/config.json' build/ >"$repo/.worktreeinclude"
  for file in tracked.env build/out.js; do put_file "$repo/$file" committed; done
  in_sandbox git -C "$repo" add -f .gitignore .worktreeinclude tracked.env build/out.js || return 1
  in_sandbox git -C "$repo" commit -q -m "ignore and include" || return 1
  for file in .env config/secrets.json sub/.env.local vendor/lib/x/config.json cache.tmp vendor/lib/x/other.txt notes.env; do
    put_file "$repo/$file" "secret in $file"
  done
  (cd "$repo" && in_sandbox jj git init --colocate) || return 1
  for file in tracked.env build/out.js; do put_file "$repo/$file" edited; done
}

# local_files_repo NAME: a colocated repo whose .gitignore covers the files an agent keeps
# to itself, all of which exist: .claude/settings.local.json, .claude/notes/todo.md,
# CLAUDE.local.md and .helix/config.toml.
local_files_repo() {
  local repo=$HOME/dev/$1 file
  git_repo "$1" || return 1
  printf '%s\n' .claude/settings.local.json .claude/notes CLAUDE.local.md .helix >"$repo/.gitignore"
  in_sandbox git -C "$repo" add .gitignore || return 1
  in_sandbox git -C "$repo" commit -q -m ignore || return 1
  for file in .claude/settings.local.json .claude/notes/todo.md CLAUDE.local.md .helix/config.toml; do
    put_file "$repo/$file" "local $file"
  done
  (cd "$repo" && in_sandbox jj git init --colocate) || return 1
}

# forked_repo NAME: like colocated_repo, with two commits on top of the first, one each on
# branches left and right, and right checked out. Sets LEFT_COMMIT and RIGHT_COMMIT.
forked_repo() {
  git_repo "$1" || return 1
  local branch
  for branch in left right; do
    in_sandbox git -C "$HOME/dev/$1" switch -q -c "$branch" main || return 1
    in_sandbox git -C "$HOME/dev/$1" commit -q --allow-empty -m "$branch" || return 1
  done
  LEFT_COMMIT=$(in_sandbox git -C "$HOME/dev/$1" rev-parse left) || return 1
  RIGHT_COMMIT=$(in_sandbox git -C "$HOME/dev/$1" rev-parse right) || return 1
  (cd "$HOME/dev/$1" && in_sandbox jj git init --colocate) || return 1
}

# The commit ids of the parents of the working copy of the workspace in the current
# directory, sorted.
parent_commits() {
  in_sandbox jj log --no-graph -r '@-' -T 'commit_id ++ "\n"' | sort
}

# The names of the workspaces of the jj repository the current directory is in, sorted.
workspace_names() {
  in_sandbox jj workspace list -T 'name ++ "\n"' | sort
}

# The short change id of revision REV, as seen from the workspace in the current directory.
change_id() {
  in_sandbox jj log --no-graph -r "$1" -T 'change_id.short(8)'
}

# describe_in DIR MESSAGE: sets the description of the working copy of the workspace at DIR.
describe_in() {
  (cd "$1" && in_sandbox jj describe -m "$2")
}

# The content of FILE in the one commit of the jj repository the current directory is in that
# changes it, found whether or not any workspace still has that commit as its working copy.
recorded_content() {
  in_sandbox jj file show -r "files(\"$1\")" "$1"
}

# The folders that git lists as worktrees of the repository the current directory is in, sorted.
git_worktrees() {
  in_sandbox git worktree list --porcelain | sed -n 's/^worktree //p' | sort
}

# The change ids of the commits of the jj repository the current directory is in that change FILE.
commits_changing() {
  in_sandbox jj log --no-graph -r "files(\"$1\")" -T 'change_id ++ "\n"'
}



























































# pick STEPS [NAME=value...] [ARGS...]: jjw-cmd ARGS (none, for the bare command) on a terminal
# that STEPS drive (see on_terminal), run the way the jjw function runs it, with JJW_CD_FD
# naming a pipe. Prints the path that jjw-cmd hands over on that pipe. What it drew on the
# terminal is in $HOME/screen. Environment words go to jjw-cmd, as for in_sandbox.
pick() {
  local steps=$1; shift
  local -a env_words=()
  while [[ ${1-} == [A-Za-z_]*=* ]]; do env_words+=("$1"); shift; done
  on_terminal "$steps" JJW_CD_FD=3 "${env_words[@]}" "$SUITE_HOME/.local/bin/jjw-cmd" "$@" 3>&1 >"$HOME/screen"
}

# Fails unless each row that `jjw-cmd ls` prints is on the screen the picker drew.
screen_shows_ls_rows() {
  local row
  jjw-cmd ls >"$HOME/rows" || return 1
  while IFS= read -r row; do
    grep -qF -- "$row" "$HOME/screen" || { echo "not on the screen: $row" >&2; return 1; }
  done <"$HOME/rows"
}
