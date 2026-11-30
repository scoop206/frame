#!/usr/bin/env zsh
# The source archive (git archive, a GitHub tag tarball): .gitattributes trims
# it, and what is left must still be a whole, runnable frame.
source "${${(%):-%x}:A:h:h}/helpers/harness.zsh"

# Everything frame reads at runtime, plus what ships alongside it.
KEEP=(bin commands lib layouts claude services templates docs examples
      buffers.json kv.defaults LICENSE README.md assets/frame_badge.png)

# Unpack HEAD's archive, with the working tree's .gitattributes, at $SANDBOX/src.
unpack() {
  mkdir "$SANDBOX/src"
  git -C "$FRAME_CHECKOUT" archive --worktree-attributes HEAD | tar -x -C "$SANDBOX/src"
}

is_checkout() { [[ -e "$FRAME_CHECKOUT/.git" ]] || { skip "not a git checkout"; return 1 } }

test_every_runtime_file_is_in_the_archive() {
  is_checkout || return 0
  unpack
  local f n=0
  for f in ${(f)"$(git -C "$FRAME_CHECKOUT" ls-tree -r --name-only HEAD -- $KEEP)"}; do
    [[ -f "$SANDBOX/src/$f" ]] || fail "missing from the archive: $f"
    cmp -s "$SANDBOX/src/$f" <(git -C "$FRAME_CHECKOUT" show "HEAD:$f") || fail "differs in the archive: $f"
    [[ ! -x "$FRAME_CHECKOUT/$f" || -x "$SANDBOX/src/$f" ]] || fail "lost its executable bit: $f"
    n=$((n + 1))
  done
  (( n > 40 )) || fail "only $n runtime files listed"
}

test_every_root_relative_path_in_the_code_is_in_the_archive() {
  # A literal $FRAME_ROOT/… path (or the layout's '…/kv.defaults') must resolve.
  is_checkout || return 0
  unpack
  local p n=0
  for p in $(cd "$SANDBOX/src" && {
      grep -rhoE '\$FRAME_ROOT/[A-Za-z0-9_./-]+' bin commands lib
      grep -hoE "FRAME_ROOT or ''\) \.\. '/[A-Za-z0-9_./-]+" layouts/*.lua | sed "s|.*'/|/|"
    } | sed -e 's|^.FRAME_ROOT/||' -e 's|^/||' | sort -u); do
    case "$p" in
      .git|VERSION|commands/) continue ;;        # optional, or a computed name
    esac
    [[ -e "$SANDBOX/src/$p" ]] || fail "the code reads \$FRAME_ROOT/$p, which the archive lacks"
    n=$((n + 1))
  done
  (( n > 8 )) || fail "only $n paths found"
}

test_what_an_install_does_not_need_is_left_out() {
  is_checkout || return 0
  unpack
  local p
  for p in site tests .github .frame Makefile .gitignore .gitattributes \
           assets/demo.gif assets/clips assets/demo-kit assets/demo.tape assets/frame_social.png; do
    assert_file_absent "$SANDBOX/src/$p"
  done
  assert_eq "$(ls "$SANDBOX/src/assets")" frame_badge.png
}

test_the_archive_runs() {
  is_checkout || return 0
  unpack
  FRAME_BIN="$SANDBOX/src/bin/frame"
  run_frame --help
  assert_status 0
  assert_contains "$OUT" "frame wt TOPIC"
  run_frame --version
  assert_status 0
  assert_eq "$OUT" "frame unknown"
  print -r -- v0.1.1 > "$SANDBOX/src/VERSION"
  run_frame --version
  assert_status 0
  assert_eq "$OUT" "frame v0.1.1"
  # and reads its data files
  run_frame init --types
  assert_status 0
  assert_contains "$OUT" astrojs
  run_frame kv
  assert_status 0
  assert_contains "$OUT" autocommit
}

run_tests "$0"
