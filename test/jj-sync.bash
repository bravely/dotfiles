# Helpers for the jj-sync tests (jj-sync.bats), which load this after the harness.
#
# The fixture is a stack of two PRs on a stand-in for GitHub: a bare git repository at
# ~/github.git. ~/repo is a jj clone of it, where a is on bookmark pr-a and b, above it,
# is on bookmark pr-b, both pushed. github_merges_bottom then does to the bare repository
# what GitHub does when the bottom PR of a native stack is squash-merged.

# stack_repo: ~/github.git and ~/repo, as above, with ~/repo the current directory.
stack_repo() {
  in_sandbox git init -q --bare -b main "$HOME/github.git" || return 1
  in_sandbox git clone -q "$HOME/github.git" "$HOME/seed" 2>/dev/null || return 1
  echo base >"$HOME/seed/base"
  in_sandbox git -C "$HOME/seed" add base || return 1
  in_sandbox git -C "$HOME/seed" commit -q -m base || return 1
  in_sandbox git -C "$HOME/seed" push -q origin main || return 1
  in_sandbox jj git clone --quiet "$HOME/github.git" "$HOME/repo" || return 1
  cd "$HOME/repo" || return 1
  in_sandbox jj new --quiet main || return 1
  commit_on_top a pr-a || return 1
  commit_on_top b pr-b || return 1
  in_sandbox jj git push --quiet -b pr-a -b pr-b || return 1
}

# commit_on_top NAME [BOOKMARK]: a commit on top of @ described NAME that adds the file
# NAME, with BOOKMARK on it when given. @ is left as a new empty change on top.
commit_on_top() {
  echo "$1" >"$1"
  in_sandbox jj commit --quiet -m "$1" || return 1
  [ -z "${2:-}" ] || in_sandbox jj bookmark create --quiet "$2" -r @- || return 1
}

# work_on BOOKMARK NAME: unpushed work described NAME, adding the file NAME, on top of
# BOOKMARK, in a new change of its own. @ is left on that change.
work_on() {
  in_sandbox jj new --quiet "$1" || return 1
  echo "$2" >"$2"
  in_sandbox jj describe --quiet -m "$2" || return 1
}

# github_merges_bottom: GitHub squash-merges pr-a into main as "a (#1)", rebases pr-b onto
# the new main, and deletes pr-a, as Solace's repos do once a PR merges.
github_merges_bottom() {
  local work=$HOME/github-work
  in_sandbox git clone -q "$HOME/github.git" "$work" 2>/dev/null || return 1
  in_sandbox git -C "$work" merge -q --squash origin/pr-a >/dev/null || return 1
  in_sandbox git -C "$work" commit -q -m "a (#1)" || return 1
  in_sandbox git -C "$work" checkout -q -b pr-b origin/pr-b || return 1
  in_sandbox git -C "$work" rebase -q --onto main origin/pr-a || return 1
  in_sandbox git -C "$work" push -q --force origin main pr-b || return 1
  in_sandbox git -C "$work" push -q origin --delete pr-a || return 1
}

# parent_of DESCRIPTION: "<description of the parent> <its local bookmarks>" for the
# commit described DESCRIPTION.
parent_of() {
  in_sandbox jj log --no-graph -r "description(exact:\"$1\n\")-" \
    -T 'description.first_line() ++ " " ++ local_bookmarks.map(|b| b.name()).join(",")'
}

# files_in DESCRIPTION: the files in the commit described DESCRIPTION, one line, sorted.
files_in() {
  in_sandbox jj file list -r "description(exact:\"$1\n\")" | sort | tr '\n' ' '
}
