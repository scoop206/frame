#!/usr/bin/env zsh
# frame --version, run against copies of frame in temp repos.
source "${${(%):-%x}:A:h:h}/helpers/harness.zsh"

copy_frame() {
  # copy_frame DIR — a minimal frame install in DIR (no .git); points run_frame
  # at it.
  mkdir -p "$1"
  cp -R "$FRAME_CHECKOUT/bin" "$FRAME_CHECKOUT/lib" "$FRAME_CHECKOUT/commands" "$1/"
  FRAME_BIN="$1/bin/frame"
}

frame_repo() {
  # frame_repo — a frame install committed to its own repo, at $SANDBOX/frame.
  REPO="$SANDBOX/frame"
  copy_frame "$REPO"
  git init -q "$REPO"
  git -C "$REPO" add -A
  git -C "$REPO" commit -qm "initial commit"
}

tag() { git -C "$1" tag -a "$2" -m "$2"; }
short_head() { git -C "$1" rev-parse --short HEAD; }

assert_version() {
  run_frame --version
  (( STATUS == 0 )) || _assert_fail "expected exit 0, got $STATUS: $OUT"
  [[ "$OUT" == "frame $1" ]] || _assert_fail "expected [frame $1], got [$OUT]"
}

test_tagged() {
  frame_repo
  tag "$REPO" v9.8.7
  assert_version v9.8.7
}

test_lightweight_tag() {
  frame_repo
  git -C "$REPO" tag v9.8.7
  assert_version v9.8.7
}

test_short_flag() {
  frame_repo
  tag "$REPO" v9.8.7
  run_frame -V
  assert_status 0
  assert_eq "$OUT" "frame v9.8.7"
}

test_commits_past_a_tag() {
  frame_repo
  tag "$REPO" v9.8.7
  commit_file "$REPO" one.txt
  commit_file "$REPO" two.txt
  assert_version "v9.8.7-2-g$(short_head "$REPO")"
}

test_no_tags() {
  frame_repo
  assert_version "$(short_head "$REPO")"
}

test_dirty() {
  frame_repo
  tag "$REPO" v9.8.7
  print -r -- "# edited" >> "$REPO/lib/helpers.sh"
  assert_version v9.8.7-dirty
}

test_no_git_dir() {
  copy_frame "$SANDBOX/archive"
  assert_version unknown
}

test_no_git_dir_nested_in_another_repo() {
  make_repo
  tag "$REPO" v1.2.3
  copy_frame "$REPO/vendor/frame"
  assert_version unknown
}

test_unusable_git_dir_nested_in_another_repo() {
  make_repo
  tag "$REPO" v1.2.3
  copy_frame "$REPO/vendor/frame"
  mkdir "$REPO/vendor/frame/.git"
  assert_version unknown
}

test_no_commits() {
  copy_frame "$SANDBOX/frame"
  git init -q "$SANDBOX/frame"
  assert_version unknown
}

test_git_not_installed() {
  frame_repo
  tag "$REPO" v9.8.7
  # A PATH with everything frame needs to start, but no git.
  mkdir "$SANDBOX/nogit"
  local tool
  for tool in zsh env mkdir chmod id stat uname ls; do
    ln -s "$(whence -p $tool)" "$SANDBOX/nogit/$tool"
  done
  OUT=$(PATH="$SANDBOX/nogit" "$FRAME_BIN" --version 2>&1) && STATUS=0 || STATUS=$?
  assert_status 0
  assert_eq "$OUT" "frame unknown"
}

test_from_a_different_cwd() {
  frame_repo
  tag "$REPO" v9.8.7
  # outside any repo
  mkdir "$SANDBOX/empty"
  cd "$SANDBOX/empty"
  assert_version v9.8.7
  # inside some other, differently tagged repo
  make_repo
  tag "$REPO" v1.2.3
  assert_version v9.8.7
}

test_caller_git_environment_is_ignored() {
  frame_repo
  tag "$REPO" v9.8.7
  make_repo
  tag "$REPO" v1.2.3
  export GIT_DIR="$REPO/.git" GIT_WORK_TREE="$REPO" GIT_INDEX_FILE="$REPO/.git/index"
  assert_version v9.8.7
}

test_through_a_symlink() {
  frame_repo
  tag "$REPO" v9.8.7
  mkdir "$SANDBOX/links"
  ln -s "$REPO/bin/frame" "$SANDBOX/links/frame"
  FRAME_BIN="$SANDBOX/links/frame"
  cd "$SANDBOX/links"
  assert_version v9.8.7
}

test_from_a_worktree_checkout() {
  frame_repo
  tag "$REPO" v9.8.7
  git -C "$REPO" worktree add -q "$SANDBOX/wt" -b topic
  commit_file "$SANDBOX/wt" one.txt
  FRAME_BIN="$SANDBOX/wt/bin/frame"
  assert_version "v9.8.7-1-g$(short_head "$SANDBOX/wt")"
}

# ── the VERSION file of a packaged install ───────────────────────────────────

# assert_version_file EXPECTED [CONTENT] — CONTENT is a printf format
assert_version_file() {
  [[ -d "$SANDBOX/archive" ]] || copy_frame "$SANDBOX/archive"
  printf -- "$2" > "$SANDBOX/archive/VERSION"
  assert_version "$1"
}

test_version_file() {
  assert_version_file v0.1.1 'v0.1.1\n'
  assert_version_file 0.1.1 '0.1.1\n'
  assert_version_file v0.2.0-rc.1+build 'v0.2.0-rc.1+build\n'
}

test_version_file_is_trimmed() {
  assert_version_file v0.1.1 'v0.1.1'            # no final newline
  assert_version_file v0.1.1 'v0.1.1\r\n'
  assert_version_file v0.1.1 '  v0.1.1\t \n'
}

test_version_file_only_the_first_line_counts() {
  assert_version_file v0.1.1 'v0.1.1\nsomething else\n'
  assert_version_file unknown '\nv0.1.1\n'
}

test_version_file_that_is_no_version() {
  assert_version_file unknown ''
  assert_version_file unknown '\n\n'
  assert_version_file unknown '   \n'
  assert_version_file unknown 'not a version\n'
  assert_version_file unknown '--version\n'
  assert_version_file unknown '<html>\n'
  assert_version_file unknown 'v1\033[31m\n'
  assert_version_file unknown 'v1\000\001\002\n'
  assert_version_file unknown "${(l:300::a:)}\n"
}

test_version_file_unreadable_or_not_a_file() {
  copy_frame "$SANDBOX/archive"
  mkdir "$SANDBOX/archive/VERSION"
  assert_version unknown
  rmdir "$SANDBOX/archive/VERSION"
  mkfifo "$SANDBOX/archive/VERSION"              # must not block
  assert_version unknown
  rm "$SANDBOX/archive/VERSION"
  (( EUID == 0 )) && return 0                    # root reads anything
  print -r -- v0.1.1 > "$SANDBOX/archive/VERSION"
  chmod 000 "$SANDBOX/archive/VERSION"
  assert_version unknown
}

test_version_file_inside_another_repo() {
  make_repo
  tag "$REPO" v1.2.3
  copy_frame "$REPO/vendor/frame"
  print -r -- v0.1.1 > "$REPO/vendor/frame/VERSION"
  assert_version v0.1.1
}

test_version_file_never_overrides_a_checkout() {
  frame_repo
  tag "$REPO" v9.8.7
  print -r -- v0.1.1 > "$REPO/VERSION"
  assert_version v9.8.7                          # untracked: not even dirty
}

test_version_file_is_not_a_fallback_for_a_broken_checkout() {
  copy_frame "$SANDBOX/frame"
  mkdir "$SANDBOX/frame/.git"
  print -r -- v0.1.1 > "$SANDBOX/frame/VERSION"
  assert_version unknown
}

run_tests "$0"
