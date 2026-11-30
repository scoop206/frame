#!/usr/bin/env zsh
# FRAME_ROOT: the real location of bin/frame, except in a Homebrew keg, where it
# is the opt path that survives an upgrade (lib/root.sh).
source "${${(%):-%x}:A:h:h}/helpers/harness.zsh"
source "$TESTS_DIR/helpers/brew.zsh"
source "$FRAME_CHECKOUT/lib/root.sh"

# booted_root — boot a shell frame with $FRAME_BIN and print the FRAME_ROOT its
# nvim got; fails unless the layout was sourced from there too.
booted_root() {
  local log="$SANDBOX/nvim.log" root
  mkdir -p "$SANDBOX/w"
  (cd "$SANDBOX/w" && FAKE_NVIM_LOG="$log" "$FRAME_BIN" shell jam) >/dev/null 2>&1
  root=${${(M)${(f)"$(<$log)"}:#FRAME_ROOT=*}#FRAME_ROOT=}
  [[ "$(<$log)" == *"-S $root/layouts/session.lua"* ]] || print -rn -- "layout not from: "
  print -r -- "$root"
}

# ── the mapping ──────────────────────────────────────────────────────────────

test_keg_maps_to_opt() {
  local p="$SANDBOX/brew"
  brew_keg "$p" 1.0; brew_link "$p" 1.0
  assert_eq "$(frame_stable_root "$p/Cellar/frame/1.0/libexec")" "$p/opt/frame/libexec"
  # any depth below the keg, and the keg itself
  assert_eq "$(frame_stable_root "$p/Cellar/frame/1.0/libexec/lib")" "$p/opt/frame/libexec/lib"
  assert_eq "$(frame_stable_root "$p/Cellar/frame/1.0")" "$p/opt/frame"
}

test_keg_of_another_name() {
  local p="$SANDBOX/brew"
  mkdir -p "$p/Cellar/frame@2/2.0_1/libexec" "$p/opt"
  ln -s ../Cellar/frame@2/2.0_1 "$p/opt/frame@2"
  assert_eq "$(frame_stable_root "$p/Cellar/frame@2/2.0_1/libexec")" "$p/opt/frame@2/libexec"
}

test_opt_at_another_version_is_not_used() {
  local p="$SANDBOX/brew"
  brew_keg "$p" 1.0; brew_keg "$p" 2.0; brew_link "$p" 2.0
  assert_eq "$(frame_stable_root "$p/Cellar/frame/1.0/libexec")" "$p/Cellar/frame/1.0/libexec"
  assert_eq "$(frame_stable_root "$p/Cellar/frame/2.0/libexec")" "$p/opt/frame/libexec"
}

test_opt_missing_or_broken_is_not_used() {
  local p="$SANDBOX/brew" dir
  brew_keg "$p" 1.0
  dir="$p/Cellar/frame/1.0/libexec"
  assert_eq "$(frame_stable_root "$dir")" "$dir"                  # no opt at all
  mkdir "$p/opt"
  ln -s ../Cellar/frame/0.9 "$p/opt/frame"
  assert_eq "$(frame_stable_root "$dir")" "$dir"                  # dangling
  rm "$p/opt/frame"; mkdir -p "$p/opt/frame/libexec"
  assert_eq "$(frame_stable_root "$dir")" "$dir"                  # a real dir
}

test_the_last_cellar_is_the_keg() {
  local p="$SANDBOX/Cellar/x/y/brew"
  brew_keg "$p" 1.0; brew_link "$p" 1.0
  assert_eq "$(frame_stable_root "$p/Cellar/frame/1.0/libexec")" "$p/opt/frame/libexec"
}

test_paths_that_are_no_keg_are_untouched() {
  local d
  for d in /frame "$SANDBOX" "$SANDBOX/Cellar" "$SANDBOX/Cellar/frame" \
           "$SANDBOX/MyCellar/frame/1.0/libexec" /Cellar/frame/1.0/libexec; do
    assert_eq "$(frame_stable_root "$d")" "$d"
  done
}

# ── installs ─────────────────────────────────────────────────────────────────

test_brew_install_boots_with_the_opt_root() {
  brew_install "$SANDBOX/brew" 1.0
  assert_eq "$(booted_root)" "$SANDBOX/brew/opt/frame/libexec"
  run_frame --version
  assert_eq "$OUT" "frame v1.0"
  run_frame --help
  assert_status 0
  assert_contains "$OUT" "frame wt TOPIC"
}

test_brew_install_under_the_default_prefixes() {
  local p
  for p in opt/homebrew usr/local home/linuxbrew/.linuxbrew; do
    brew_install "$SANDBOX/$p" 1.0
    assert_eq "$(booted_root)" "$SANDBOX/$p/opt/frame/libexec"
  done
}

test_brew_install_at_a_path_with_spaces() {
  brew_install "$SANDBOX/my brew" 1.0
  assert_eq "$(booted_root)" "$SANDBOX/my brew/opt/frame/libexec"
  run_frame --version
  assert_eq "$OUT" "frame v1.0"
}

test_brew_install_run_through_its_opt_path() {
  # How a frame's own nvim, tabs and banners run it: the link must not resolve
  # back to the keg.
  brew_install "$SANDBOX/brew" 1.0
  FRAME_BIN="$SANDBOX/brew/opt/frame/libexec/bin/frame"
  assert_eq "$(booted_root)" "$SANDBOX/brew/opt/frame/libexec"
}

test_brew_install_at_another_version_than_opt() {
  brew_install "$SANDBOX/brew" 1.0
  brew_keg "$SANDBOX/brew" 2.0
  brew_link "$SANDBOX/brew" 2.0
  FRAME_BIN="$SANDBOX/brew/Cellar/frame/1.0/bin/frame"
  assert_eq "$(booted_root)" "$SANDBOX/brew/Cellar/frame/1.0/libexec"
  run_frame --version
  assert_eq "$OUT" "frame v1.0"
}

test_root_survives_an_upgrade() {
  local p root f
  for p in "$SANDBOX/brew" "$SANDBOX/my brew"; do
    brew_install "$p" 1.0
    root=$(booted_root)
    brew_upgrade "$p" 1.0 2.0
    assert_dir_absent "$p/Cellar/frame/1.0"
    # what a running frame reads or runs through the root it booted with
    FRAME_BIN="$root/bin/frame"
    run_frame --version
    assert_status 0
    assert_eq "$OUT" "frame v2.0"
    run_frame kv
    assert_status 0
    assert_contains "$OUT" autocommit
    assert_eq "$(booted_root)" "$root"
    for f in buffers.json kv.defaults claude/hooks.json layouts/session.lua services/docker-compose.yml; do
      assert_file_exists "$root/$f"
    done
  done
}

test_restored_tab_command_survives_an_upgrade() {
  # The quoted boot string a spawned tab runs when its session ends.
  local p="$SANDBOX/my brew" root boot
  brew_install "$p" 1.0
  root=$(booted_root)
  boot="${(q)root}/bin/frame --version"
  brew_upgrade "$p" 1.0 2.0
  assert_eq "$(zsh -fc "$boot" 2>&1)" "frame v2.0"
}

test_buf_preview_under_brew() {
  local p="$SANDBOX/my brew" trace
  brew_install "$p" 1.0
  print -r -- hello > "$SANDBOX/file"
  local script="$p/opt/frame/libexec/bin/buf-preview.sh"
  trace=$(zsh -fx "$script" "" "$SANDBOX/file" "" 2>&1)
  assert_contains "$trace" "hello"
  assert_contains "$trace" "opt/frame/libexec/lib/helpers.sh"
  assert_not_contains "$trace" "Cellar/frame/1.0/libexec/lib/helpers.sh"
  brew_upgrade "$p" 1.0 2.0
  assert_eq "$("$script" "" "$SANDBOX/file" "" 2>&1)" hello
}

# ── everything else is as before ─────────────────────────────────────────────

test_checkout_root() {
  assert_eq "$(booted_root)" "$FRAME_CHECKOUT"
}

test_plain_symlink_install() {
  mkdir "$SANDBOX/bin"
  ln -s "$FRAME_CHECKOUT/bin/frame" "$SANDBOX/bin/frame"
  FRAME_BIN="$SANDBOX/bin/frame"
  assert_eq "$(booted_root)" "$FRAME_CHECKOUT"
}

test_copied_install_with_spaces() {
  mkdir "$SANDBOX/my tools"
  local f
  for f in bin commands lib layouts claude services templates buffers.json kv.defaults; do
    cp -R "$FRAME_CHECKOUT/$f" "$SANDBOX/my tools/"
  done
  ln -s "my tools" "$SANDBOX/link"
  FRAME_BIN="$SANDBOX/link/bin/frame"
  assert_eq "$(booted_root)" "$SANDBOX/my tools"      # links still resolve
}

run_tests "$0"
