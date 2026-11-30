# frame_stable_root — where frame is installed, by a path that outlives a brew
# upgrade. Sourced (before anything else) by every script that derives
# FRAME_ROOT from its own location: bin/frame, bin/buf-preview.sh.

frame_stable_root() {
  # frame_stable_root DIR — print the root to use for a frame whose real
  # (symlink-resolved) location is DIR. DIR itself, except in a Homebrew keg:
  #
  #   <prefix>/Cellar/<name>/<version>/<rest>  →  <prefix>/opt/<name>/<rest>
  #
  # brew deletes the versioned dir some time after an upgrade, while running
  # frames still hold the root they booted with; opt/<name> is brew's own link
  # to the current version. Only when the opt path is this very directory: opt
  # may be missing, or point at another version than the one running.
  # The prefix comes from DIR (brew's default differs per platform, and it can
  # be anywhere). Never :A the result — that undoes it.
  emulate -L zsh
  local dir=$1 prefix keg name rest opt
  prefix=${dir%/Cellar/*}          # the last /Cellar/, if there are several
  if [[ "$prefix" != "$dir" ]]; then
    keg=${dir#"$prefix"/Cellar/}   # <name>/<version>[/<rest>]
    name=${keg%%/*}
    if [[ "$keg" == ?*/?* ]]; then
      rest=${keg#*/}               # <version>[/<rest>]
      [[ "$rest" == */* ]] && rest=/${rest#*/} || rest=""
      opt=$prefix/opt/$name$rest
      [[ "$opt" -ef "$dir" ]] && dir=$opt
    fi
  fi
  print -r -- "$dir"
}
