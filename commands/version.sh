# frame --version — print which frame this is.
#
#   frame --version   (-V)
#
# "frame " plus, for the frame bin/frame resolves to ($FRAME_ROOT), wherever it
# is run from:
#   a checkout        `git describe --tags --always --dirty`
#   anything else     the one line in $FRAME_ROOT/VERSION, which a package (a
#                     source archive has no .git) writes at install time
# and "frame unknown" when that gives nothing. A .git at $FRAME_ROOT makes it a
# checkout, even one git can't read: a VERSION file there is a stray, and
# "unknown" beats a wrong answer.
# Sourced by bin/frame; helpers + set -euo pipefail already active.

frame_version_git() {
  # Subshell: the environment is scrubbed below. A caller inside a git hook has
  # GIT_DIR, GIT_INDEX_FILE, … pointing at its own repo.
  (
    command -v git >/dev/null 2>&1 || exit 1
    unset ${(k)parameters[(I)GIT_*]}
    # Name the repo explicitly, so git never searches upward: an archive unpacked
    # inside some other repo must not report that repo's version.
    git -C "$FRAME_ROOT" --git-dir="$FRAME_ROOT/.git" --work-tree="$FRAME_ROOT" \
      describe --tags --always --dirty 2>/dev/null
  )
}

frame_version_file() {
  # The first line of VERSION, when it looks like a version: one word, starting
  # with a letter or digit, of the characters a tag uses. Surrounding blanks (and
  # a CR) are trimmed; anything else — empty, prose, binary — is no version.
  local line=""
  [[ -f "$FRAME_ROOT/VERSION" && -r "$FRAME_ROOT/VERSION" ]] || return 1
  # read fails on a missing final newline but still fills $line
  IFS=$' \t' read -r line < "$FRAME_ROOT/VERSION" || true
  line=${line%$'\r'}
  [[ ${#line} -le 64 && "$line" == [A-Za-z0-9]* && "$line" != *[^A-Za-z0-9._+~-]* ]] || return 1
  print -r -- "$line"
}

if [[ -e "$FRAME_ROOT/.git" ]]; then
  version=$(frame_version_git) || version=""
else
  version=$(frame_version_file) || version=""
fi
echo "frame ${version:-unknown}"
