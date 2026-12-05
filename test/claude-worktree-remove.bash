# Helpers for the claude-worktree-remove test files, which load this after the harness.

claude-worktree-remove() { in_sandbox "$SUITE_HOME/.local/bin/claude-worktree-remove" "$@"; }

# remove_input CWD WORKTREE_PATH: what Claude Code writes to the hook's stdin.
remove_input() {
  jq -nc --arg cwd "$1" --arg path "$2" \
    '{session_id: "9f0b", transcript_path: "", cwd: $cwd, hook_event_name: "WorktreeRemove", worktree_path: $path}'
}

# git_repo NAME: ~/dev/NAME, a git repository with one commit, and no jj.
git_repo() {
  local repo=$HOME/dev/$1
  mkdir -p "$repo"
  in_sandbox git -C "$repo" init -q || return 1
  in_sandbox git -C "$repo" commit -q --allow-empty -m init || return 1
}

# colocated_repo NAME: ~/dev/NAME, a git repository with one commit that jj has taken over.
colocated_repo() {
  git_repo "$1" || return 1
  (cd "$HOME/dev/$1" && in_sandbox jj git init --colocate) || return 1
}

# The names of the workspaces of the jj repository in the directory $1, sorted.
workspace_names() {
  (cd "$1" && in_sandbox jj workspace list -T 'name ++ "\n"' | sort)
}

# The folders that git lists as worktrees of the repository in the directory $1, sorted.
git_worktrees() {
  in_sandbox git -C "$1" worktree list --porcelain | sed -n 's/^worktree //p' | sort
}

# deno_shim REFUSED_UNDER: a deno in mise's shims folder that fails, as mise does in a folder
# whose mise.toml it doesn't trust, when it runs anywhere under REFUSED_UNDER (everywhere for
# "", as when mise has no deno), and elsewhere runs the real deno.
deno_shim() {
  mkdir -p "$HOME/.local/share/mise/shims"
  cat >"$HOME/.local/share/mise/shims/deno" <<SHIM
#!/bin/sh
case "\$(pwd -P)/" in
  "$1"/*) echo "mise ERROR Config files in \$(pwd -P) are not trusted." >&2; exit 1 ;;
esac
exec "$SUITE_TOOLS/deno" "\$@"
SHIM
  chmod +x "$HOME/.local/share/mise/shims/deno"
}
