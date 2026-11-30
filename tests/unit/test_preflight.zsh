#!/usr/bin/env zsh
# In-process tests of the dependency preflight (frame_require / frame_dep_hint /
# frame_check_terminal in lib/helpers.sh). frame_require exits 127 on a miss, so
# each call runs in its own subshell and captures rc explicitly.
source "${${(%):-%x}:A:h:h}/helpers/harness.zsh"
export FRAME_ROOT="$FRAME_CHECKOUT"
source "$FRAME_ROOT/lib/helpers.sh"

# zsh is guaranteed present (we're running under it); git too in any dev/CI box.

test_require_passes_when_present() {
  local out rc
  out=$( frame_require zsh git 2>&1 ) && rc=0 || rc=$?
  assert_eq "$rc" 0
  assert_eq "$out" ""
}

test_require_exits_127_on_missing() {
  local out rc
  out=$( frame_require zsh frame-nope-xyz 2>&1 ) && rc=0 || rc=$?
  assert_eq "$rc" 127
  assert_contains "$out" "missing required dependency"
  assert_contains "$out" "frame-nope-xyz"
}

test_require_lists_every_missing_dep() {
  local out rc
  out=$( frame_require frame-nope-1 frame-nope-2 2>&1 ) && rc=0 || rc=$?
  assert_eq "$rc" 127
  assert_contains "$out" "missing required dependencies"   # plural
  assert_contains "$out" "frame-nope-1"
  assert_contains "$out" "frame-nope-2"
}

test_dep_hint_names_installer() {
  assert_contains "$(frame_dep_hint nvim)"   "neovim"
  assert_contains "$(frame_dep_hint claude)" "Claude Code"
  assert_contains "$(frame_dep_hint git)"    "git"
}

# ── the nvim version (the stub answers --version from FAKE_NVIM_VERSION) ─────

nvim_ok() {  # nvim_ok VERSION-LINE-TEXT — sets OUT and STATUS
  OUT=$( export FAKE_NVIM_VERSION=$1; frame_nvim_ok 2>&1 ) && STATUS=0 || STATUS=$?
}

test_old_nvim_is_refused_in_one_line() {
  nvim_ok v0.9.5
  assert_status 1
  assert_eq "$OUT" "$X_MARK frame: nvim v0.9.5 at $TESTS_DIR/stubs/nvim is too old — frame needs $FRAME_NVIM_MIN or newer"
}

test_older_version_strings_are_refused() {
  local v
  for v in v0.9.5 0.9.5 v0.9 v0.9.99 v0.8.3 v0.9.5-ubuntu1 v0.9.0-dev-1234+gabcdef0 v0.09.5; do
    nvim_ok "$v"
    (( STATUS == 1 )) || fail "$v was accepted"
  done
}

test_new_enough_version_strings_pass() {
  local v
  for v in v$FRAME_NVIM_MIN $FRAME_NVIM_MIN v0.10 v0.10.4 v0.11.0 v0.12.6 v1.0.0 v1.0 v0.10.0-dev-99+gabcdef0 \
      v0.13.0-nightly+20261101 v0.13.0-dev v0.10.4-Debian 'v0.12.4 (distro 1~2)' v0.010.0; do
    nvim_ok "$v"
    (( STATUS == 0 )) && [[ -z "$OUT" ]] || fail "$v was refused: $OUT"
  done
}

test_unreadable_nvim_version_passes() {
  local v
  for v in "" nightly dev vX.Y 10 "v.9.5"; do
    nvim_ok "$v"
    (( STATUS == 0 )) && [[ -z "$OUT" ]] || fail "[$v] was refused: $OUT"
  done
}

test_nvim_that_fails_or_chatters_on_version() {
  mkdir "$SANDBOX/b"
  export PATH="$SANDBOX/b:$PATH"
  print -rl -- '#!/bin/sh' 'exit 3' > "$SANDBOX/b/nvim"; chmod +x "$SANDBOX/b/nvim"
  nvim_ok x
  assert_status 0
  assert_eq "$OUT" ""
  # a wrapper that prints something first
  print -rl -- '#!/bin/sh' 'echo loading 0.1.2' 'echo NVIM v0.9.5' 'exit 1' > "$SANDBOX/b/nvim"
  nvim_ok x
  assert_status 1
  assert_contains "$OUT" "nvim v0.9.5 at $SANDBOX/b/nvim is too old"
}

test_no_nvim_is_left_to_frame_require() {
  OUT=$( path=("$SANDBOX"); frame_nvim_ok 2>&1 ) && STATUS=0 || STATUS=$?
  assert_status 0
  assert_eq "$OUT" ""
}

test_nvim_is_asked_once() {
  local rc
  export FAKE_NVIM_VERSION_LOG="$SANDBOX/v.log" FAKE_NVIM_VERSION=v0.9.5
  frame_nvim_ok 2>/dev/null && rc=0 || rc=$?
  assert_eq "$rc" 1
  OUT=$( frame_nvim_ok 2>&1 ) && STATUS=0 || STATUS=$?
  assert_status 1
  assert_eq "$OUT" ""
  assert_eq "$(grep -c . "$SANDBOX/v.log")" 1
}

test_nvim_minimum_is_the_same_everywhere() {
  assert_contains "$(grep -E '^- neovim ≥ ' "$FRAME_ROOT/README.md")" "≥ ${FRAME_NVIM_MIN%.0} "
  assert_contains "$(<$FRAME_ROOT/.github/workflows/test-linux.yml)" "nvim: v$FRAME_NVIM_MIN"
  assert_contains "$(<$FRAME_ROOT/.github/workflows/suite.yml)" "v$FRAME_NVIM_MIN-Linux-X64)"
  assert_contains "$(frame_dep_hint nvim)" "$FRAME_NVIM_MIN"
}

# OSTYPE can be reassigned in-process (zsh only pins it at startup), so the
# platform gate and the docker-refusal paths are testable here — but NOT via
# run_frame: a child zsh recomputes OSTYPE and ignores the exported fake.
# docker/open are shadowed as functions so the PATH tripwire stubs never fire.

test_is_macos_matches_ostype() {
  local rc
  ( OSTYPE=darwin25.0; frame_is_macos ) && rc=0 || rc=$?
  assert_eq "$rc" 0
  ( OSTYPE=linux-gnu; frame_is_macos ) && rc=0 || rc=$?
  assert_eq "$rc" 1
}

test_ensure_docker_quiet_when_daemon_up() {
  local out rc
  docker() { return 0 }
  out=$( ensure_docker 2>&1 ) && rc=0 || rc=$?
  assert_eq "$rc" 0
  assert_eq "$out" ""
}

test_ensure_docker_refuses_off_macos_instead_of_hanging() {
  local out rc
  docker() { return 1 }
  out=$( OSTYPE=linux-gnu; ensure_docker 2>&1 ) && rc=0 || rc=$?
  assert_eq "$rc" 1
  assert_contains "$out" "start your docker daemon"
}

test_ensure_docker_refuses_when_orbstack_launch_fails() {
  local out rc
  docker() { return 1 }
  open() { return 1 }
  out=$( OSTYPE=darwin25.0; ensure_docker 2>&1 ) && rc=0 || rc=$?
  assert_eq "$rc" 1
  assert_contains "$out" "couldn't launch OrbStack"
}

test_check_terminal_quiet_in_ghostty() {
  local out
  out=$( TERM_PROGRAM=ghostty frame_check_terminal 2>&1 )
  assert_eq "$out" ""
}

test_check_terminal_warns_elsewhere() {
  local out
  out=$( TERM_PROGRAM=Apple_Terminal frame_check_terminal 2>&1 )
  assert_contains "$out" "not running in Ghostty"
  assert_contains "$out" "Apple_Terminal"
}

run_tests "$0"
