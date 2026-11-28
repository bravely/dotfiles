# jjw: manage jj workspaces. The work is jjw-cmd's (~/.local/bin/jjw-cmd); this function
# exists because a script can't change the shell's directory. For the subcommands that
# end in a directory, jjw-cmd writes its path to the descriptor in JJW_CD_FD, which is
# the pipe this function reads, and the shell cds there. Whatever else jjw-cmd prints
# goes to the terminal. Any other subcommand runs as it is. Adapted from the jjw function
# in David Crespo's https://github.com/david-crespo/dotfiles/blob/main/.zprofile
jjw() {
  case $1 in
    ('' | cd | create | c)
      local workspace_dir
      workspace_dir=$(JJW_CD_FD=3 jjw-cmd "$@" 3>&1 1>&2) || return
      [[ -z $workspace_dir ]] || cd -- "$workspace_dir"
      ;;
    (*) jjw-cmd "$@" ;;
  esac
}
