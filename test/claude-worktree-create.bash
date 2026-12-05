# Helpers for the claude-worktree-create test files, which load this after the harness.

# The hook takes no arguments, only the JSON on stdin.
claude-worktree-create() { in_sandbox "$SUITE_HOME/.local/bin/claude-worktree-create"; }

# create_input NAME CWD: what Claude Code writes to the hook's stdin.
create_input() {
  jq -nc --arg name "$1" --arg cwd "$2" \
    '{session_id: "9f0b", transcript_path: "", cwd: $cwd, hook_event_name: "WorktreeCreate", name: $name}'
}

# git_repo_with_trunk NAME: ~/dev/NAME, a git repository, no jj, whose remote "origin" has
# main at the first of two commits. Sets TRUNK_COMMIT to that commit and HEAD_COMMIT to the
# second, which is checked out.
git_repo_with_trunk() {
  local repo=$HOME/dev/$1
  mkdir -p "$repo" "$HOME/origin"
  in_sandbox git init -q --bare "$HOME/origin/$1.git" || return 1
  in_sandbox git -C "$repo" init -q || return 1
  in_sandbox git -C "$repo" commit -q --allow-empty -m trunk || return 1
  in_sandbox git -C "$repo" remote add origin "$HOME/origin/$1.git" || return 1
  in_sandbox git -C "$repo" push -q origin main || return 1
  TRUNK_COMMIT=$(in_sandbox git -C "$repo" rev-parse HEAD) || return 1
  in_sandbox git -C "$repo" commit -q --allow-empty -m local || return 1
  HEAD_COMMIT=$(in_sandbox git -C "$repo" rev-parse HEAD) || return 1
}

# colocate NAME: has jj take over the git repository ~/dev/NAME.
colocate() {
  (cd "$HOME/dev/$1" && in_sandbox jj git init --colocate) || return 1
}

# The commit ids of the parents of the working copy of the workspace in the directory $1, sorted.
parent_commits() {
  (cd "$1" && in_sandbox jj log --no-graph -r '@-' -T 'commit_id ++ "\n"' | sort)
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

# start_sessions_at_once REPO N: N hooks at the same moment, for sessions agent-1 to agent-N in
# ~/dev/REPO, as Claude Code starts them for subagents run in parallel. Fails, showing what each
# failed one said, unless every hook exited 0 and printed its own session's path, and the repo
# then has exactly those workspaces, each a git worktree whose git works.
start_sessions_at_once() {
  local repo=$1 count=$2 i expected_names=default expected_worktrees=$HOME/dev/$1
  for i in $(seq 1 "$count"); do
    {
      if claude-worktree-create <<<"$(create_input "agent-$i" "$HOME/dev/$repo")" \
        >"$SANDBOX/agent-$i.out" 2>"$SANDBOX/agent-$i.err"; then
        echo 0 >"$SANDBOX/agent-$i.status"
      else
        echo $? >"$SANDBOX/agent-$i.status"
      fi
    } &
  done
  wait
  for i in $(seq 1 "$count"); do
    if [ "$(cat "$SANDBOX/agent-$i.status")" != 0 ] ||
      [ "$(cat "$SANDBOX/agent-$i.out")" != "$HOME/jj-workspaces/$repo-agent-$i" ]; then
      echo "agent-$i exited $(cat "$SANDBOX/agent-$i.status"), printed '$(cat "$SANDBOX/agent-$i.out")':" >&2
      cat "$SANDBOX/agent-$i.err" >&2
      return 1
    fi
    in_sandbox git -C "$HOME/jj-workspaces/$repo-agent-$i" rev-parse --git-dir >/dev/null || return 1
    expected_names+=$'\n'"$repo-agent-$i"
    expected_worktrees+=$'\n'"$HOME/jj-workspaces/$repo-agent-$i"
  done
  [ "$(workspace_names "$HOME/dev/$repo")" = "$(sort <<<"$expected_names")" ] || return 1
  [ "$(git_worktrees "$HOME/dev/$repo")" = "$(sort <<<"$expected_worktrees")" ] || return 1
}
