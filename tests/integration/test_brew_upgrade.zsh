#!/usr/bin/env zsh
# A live frame across a Homebrew upgrade: boot one from a fake keg with a REAL
# headless nvim, repoint opt and delete the old version, and check the running
# session and the CLI still work. Skipped where no real nvim is installed.
source "${${(%):-%x}:A:h:h}/helpers/harness.zsh"
source "$TESTS_DIR/helpers/brew.zsh"

REAL_NVIM=""
for _n in $(whence -pa nvim); do
  [[ $_n == $FRAME_CHECKOUT/tests/stubs/* ]] || { REAL_NVIM=$_n; break }
done

real_nvim() {
  # Put the real nvim on PATH, except for the window (--remote-ui), which needs
  # a terminal: that just exits, leaving the frame detached.
  if [[ -z "$REAL_NVIM" ]]; then skip "no real nvim"; return 1; fi
  (( $+commands[perl] )) || { skip "no perl"; return 1 }
  mkdir "$SANDBOX/nvim-bin"
  print -rl -- '#!/bin/sh' '[ "$1" = --remote-ui ] && exit 0' \
    "exec ${(qq)REAL_NVIM} \"\$@\"" > "$SANDBOX/nvim-bin/nvim"
  chmod +x "$SANDBOX/nvim-bin/nvim"
  export PATH="$SANDBOX/nvim-bin:$PATH"
  export FRAME_HEADLESS=1
  # the sandbox HOME: no user config or data
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME VIMINIT NVIM_APPNAME
}

rpc() { nvim --headless --server "$SOCK" --remote-expr "$1" 2>&1; }

upgrade_a_live_frame() {
  # upgrade_a_live_frame PREFIX
  local p=$1 root="$1/opt/frame/libexec" i out
  brew_install "$p" 1.0
  make_repo
  write_config <<'EOC'
BUFFERS=(local)
EOC
  git -C "$REPO" add -A; git -C "$REPO" commit -qm config
  run_frame wt jam
  SOCK="$FRAME_RUNDIR/$TNAME-jam.nvim"
  [[ -S "$SOCK" ]] || { fail "the frame didn't boot: $OUT"; return 0 }
  {
    assert_eq "$(rpc '$FRAME_ROOT')" "$root"
    brew_upgrade "$p" 1.0 2.0
    assert_dir_absent "$p/Cellar/frame/1.0"

    # the session's own root: the CLI and data files behind the Vim commands
    assert_eq "$(rpc 'system([$FRAME_ROOT."/bin/frame", "--version"])')" "frame v2.0"
    assert_eq "$(rpc 'filereadable($FRAME_ROOT."/kv.defaults")')" 1
    assert_contains "$(rpc 'execute("FrameKvGet autocommit") . getcompletion("FrameKvGet auto", "cmdline")[0]')" autocommit
    # a terminal buffer in the session, with the frame's environment
    assert_contains "$(rpc 'system(["zsh", "-fc", "\"$FRAME_ROOT/bin/frame\" kv get autocommit"])')" false

    # the CLI from outside
    run_frame ls
    assert_status 0
    assert_contains "$OUT" jam
    cd "$SANDBOX/_$TNAME-jam"
    run_frame status upgraded
    assert_status 0
    assert_eq "$(rpc 'v:lua.FrameInfo()' | cut -f4)" upgraded
    run_frame kv set autocommit true
    assert_status 0
    run_frame kv get autocommit
    assert_eq "$OUT" true

    # stop, then a reboot, from the new version
    cd "$SANDBOX"
    run_frame stop -f "$TNAME/jam"
    assert_status 0
    [[ ! -S "$SOCK" ]] || fail "frame stop left the session running"
    # and :FrameDown reaps a frame booted before an upgrade
    FRAME_BIN="$p/bin/frame"
    cd "$REPO"
    run_frame wt jam
    [[ -S "$SOCK" ]] || { fail "the frame didn't reboot: $OUT"; return 0 }
    brew_upgrade "$p" 2.0 3.0
    rpc 'execute("FrameDown!")' >/dev/null
    for (( i = 0; i < 150; i++ )); do
      [[ ! -d "$SANDBOX/_$TNAME-jam" ]] && break
      sleep 0.1
    done
    assert_dir_absent "$SANDBOX/_$TNAME-jam"
  } always {
    [[ -S "$SOCK" ]] && nvim --headless --server "$SOCK" --remote-send '<C-\><C-N>:qa!<CR>' >/dev/null 2>&1
  }
  return 0
}

test_live_frame_survives_an_upgrade() {
  real_nvim || return 0
  upgrade_a_live_frame "$SANDBOX/brew"
}

test_live_frame_survives_an_upgrade_at_a_path_with_spaces() {
  real_nvim || return 0
  upgrade_a_live_frame "$SANDBOX/my brew"
}

run_tests "$0"
