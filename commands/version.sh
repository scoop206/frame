# frame --version — print which frame this is.
#
#   frame --version   (-V)
#
# "frame " plus `git describe --tags --always --dirty` of the checkout bin/frame
# resolves to ($FRAME_ROOT), wherever it is run from. Without git, or when that
# checkout has no usable .git (a source archive, say), prints "frame unknown".
# Sourced by bin/frame; helpers + set -euo pipefail already active.

frame_version() {
  # Subshell: the environment is scrubbed below. A caller inside a git hook has
  # GIT_DIR, GIT_INDEX_FILE, … pointing at its own repo.
  (
    command -v git >/dev/null 2>&1 || exit 1
    unset ${(k)parameters[(I)GIT_*]}
    # Name the repo explicitly, so git never searches upward: an archive unpacked
    # inside some other repo must not report that repo's version.
    [[ -e "$FRAME_ROOT/.git" ]] || exit 1
    git -C "$FRAME_ROOT" --git-dir="$FRAME_ROOT/.git" --work-tree="$FRAME_ROOT" \
      describe --tags --always --dirty 2>/dev/null
  )
}

version=$(frame_version) || version=""
echo "frame ${version:-unknown}"
