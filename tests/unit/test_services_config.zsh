#!/usr/bin/env zsh
# The shared-services credential contract (services/docker-compose.yml +
# frame_source_machine_config). The suite never runs docker (stub tripwire),
# so the compose side is a drift guard on the file itself: the FRAME_* env
# interpolations and the loopback-only port bindings are load-bearing —
# overrides documented in the README stop working if they drift.
source "${${(%):-%x}:A:h:h}/helpers/harness.zsh"
export FRAME_ROOT="$FRAME_CHECKOUT"
source "$FRAME_ROOT/lib/helpers.sh"

_compose="$FRAME_ROOT/services/docker-compose.yml"

test_compose_credentials_are_env_overridable() {
  local _y="$(<$_compose)"
  assert_contains "$_y" 'POSTGRES_USER: ${FRAME_PG_USER:-frame}'
  assert_contains "$_y" 'POSTGRES_PASSWORD: ${FRAME_PG_PASSWORD:-devpassword}'
  assert_contains "$_y" 'MINIO_ROOT_USER: ${FRAME_MINIO_USER:-minioadmin}'
  assert_contains "$_y" 'MINIO_ROOT_PASSWORD: ${FRAME_MINIO_PASSWORD:-minioadmin}'
  # ensure_minio_bucket execs mc inside minio itself; no tools image to pull.
  assert_not_contains "$_y" 'minio/mc'
}

test_compose_ports_bind_loopback_only() {
  assert_contains "$(<$_compose)" '127.0.0.1:5432:5432'
  assert_contains "$(<$_compose)" '127.0.0.1:9000:9000'
  assert_contains "$(<$_compose)" '127.0.0.1:9001:9001'
  assert_eq "$(grep -cE '^\s+- "[0-9]+:[0-9]+"' "$_compose")" "0" \
    "a published port is missing its 127.0.0.1 host binding"
}

test_machine_config_sourced_when_present() {
  mkdir -p "$HOME/.config/frame"
  cat > "$HOME/.config/frame/config.sh" <<'EOF'
export FRAME_PG_PASSWORD=sekret
EOF
  frame_source_machine_config
  assert_eq "$FRAME_PG_PASSWORD" "sekret"
}

test_machine_config_absent_is_a_silent_noop() {
  unset FRAME_PG_PASSWORD
  local _out _rc
  _out=$(frame_source_machine_config 2>&1) && _rc=0 || _rc=$?
  assert_eq "$_rc" "0"
  assert_eq "$_out" ""
  assert_eq "${FRAME_PG_PASSWORD:-}" ""
}

test_ensure_minio_bucket_execs_mc_inside_minio() {
  docker() { print -r -- "docker $*" >> "$HOME/docker.log"; print "Bucket created"; }
  local _out
  _out=$(ensure_minio_bucket proj-dev 2>&1); assert_eq "$?" "0"
  assert_contains "$_out" "bucket proj-dev"
  local _log="$(<$HOME/docker.log)"
  assert_contains "$_log" "exec -T minio sh -c"
  assert_contains "$_log" "proj-dev"
  assert_not_contains "$_log" "run --rm"
}

test_ensure_minio_bucket_failure_is_loud_and_nonzero() {
  docker() { print -r -- "mc: <ERROR> Unable to make bucket"; return 1; }
  local _out _rc
  _out=$(ensure_minio_bucket proj-dev 2>&1) && _rc=0 || _rc=$?
  assert_eq "$_rc" "1"
  assert_contains "$_out" "couldn't create minio bucket proj-dev"
  assert_contains "$_out" "Unable to make bucket"
  assert_not_contains "$_out" "✓"
}

# ── the user's override (~/.config/frame/services.yml) ───────────────────────

_fake_docker() {
  # Log each call's arguments one per line, so spacing and quoting differences
  # show. `config` answers like compose: the merged project name, the services,
  # or a failure, from FAKE_* below.
  docker() {
    print -r -- "docker" >> "$HOME/docker.log"
    print -rl -- "$@" >> "$HOME/docker.log"
    print -r -- "--" >> "$HOME/docker.log"
    local _merged=0
    [[ "$*" == *services.yml* ]] && _merged=1
    case "$*" in
      *" config --services") print -l minio postgres redis ;;
      *" config")
        if (( _merged )) && [[ -n "${FAKE_OVERRIDE_ERROR:-}" ]]; then
          print -r -- "$FAKE_OVERRIDE_ERROR" >&2; return 1
        fi
        [[ -n "${FAKE_BASE_ERROR:-}" ]] && return 1
        print "name: frame" ;;
      *"SELECT 1"*) print 1 ;;
    esac
    return 0
  }
  curl() { return 0; }
}

_calls() { print -rl -- "docker" "$@" "--"; }

_override() {
  # the real file's content is irrelevant to the stub; only its path matters
  mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/frame"
  print "services: {}" > "${XDG_CONFIG_HOME:-$HOME/.config}/frame/services.yml"
}

test_no_override_passes_exactly_the_stock_arguments() {
  _fake_docker
  local _want
  frame_services_up >/dev/null
  _want=$(_calls info; _calls compose -f "$_compose" up -d postgres minio
    _calls compose -f "$_compose" exec -T postgres pg_isready -U frame -d frame)
  assert_eq "$(<$HOME/docker.log)" "$_want"

  rm "$HOME/docker.log"; ensure_pg_db proj >/dev/null
  _want=$(
    _calls compose -f "$_compose" exec -T postgres psql -U frame -d frame \
      -v ON_ERROR_STOP=1 -qAt -c "SELECT 1 FROM pg_roles WHERE rolname='proj'"
    _calls compose -f "$_compose" exec -T postgres psql -U frame -d frame \
      -v ON_ERROR_STOP=1 -qAt -c "SELECT 1 FROM pg_database WHERE datname='proj'")
  assert_eq "$(<$HOME/docker.log)" "$_want"

  rm "$HOME/docker.log"; ensure_minio_bucket b >/dev/null
  assert_eq "$(sed -n 2,8p $HOME/docker.log)" \
    "$(print -rl -- compose -f "$_compose" exec -T minio sh)"
}

test_override_is_a_second_f_everywhere() {
  _fake_docker; _override
  local _ov="$HOME/.config/frame/services.yml" _n
  frame_services_up postgres >/dev/null
  ensure_pg_db proj >/dev/null
  ensure_minio_bucket b >/dev/null
  # every call that acts on the stack (not the base-only `config` comparison)
  _n=$(grep -c -x -e exec -e up "$HOME/docker.log")
  assert_eq "$_n" "5"
  assert_eq "$(grep -x -B1 -e exec -e up "$HOME/docker.log" | grep -cFx "$_ov")" "$_n"
  assert_contains "$(<$HOME/docker.log)" \
    "$(print -rl -- compose -f "$_compose" -f "$_ov" up -d postgres)"
  assert_not_contains "$(<$HOME/docker.log)" "--project-directory"
}

test_override_extra_services_come_up_by_default() {
  _fake_docker; _override
  frame_services_up >/dev/null
  assert_contains "$(<$HOME/docker.log)" "$(print -rl -- up -d postgres minio redis --)"
}

test_override_found_under_xdg_config_home_with_spaces() {
  _fake_docker
  export XDG_CONFIG_HOME="$SANDBOX/my config"
  _override
  frame_services_compose ps
  assert_eq "$(<$HOME/docker.log)" \
    "$(_calls compose -f "$_compose" -f "$XDG_CONFIG_HOME/frame/services.yml" ps)"
}

test_reassigned_services_compose_still_leads() {
  _fake_docker
  FRAME_SERVICES_COMPOSE=/elsewhere/compose.yml
  frame_services_compose ps
  _override
  frame_services_compose ps
  assert_eq "$(<$HOME/docker.log)" "$(
    _calls compose -f /elsewhere/compose.yml ps
    _calls compose -f /elsewhere/compose.yml -f "$HOME/.config/frame/services.yml" ps)"
}

test_machine_config_can_reassign_services_compose() {
  _fake_docker
  mkdir -p "$HOME/.config/frame"
  print 'FRAME_SERVICES_COMPOSE=/elsewhere/compose.yml' > "$HOME/.config/frame/config.sh"
  frame_services_up postgres >/dev/null
  assert_contains "$(<$HOME/docker.log)" \
    "$(print -rl -- compose -f /elsewhere/compose.yml up -d postgres)"
}

test_malformed_override_names_the_file_and_starts_nothing() {
  _fake_docker; _override
  local FAKE_OVERRIDE_ERROR="yaml: line 3: did not find expected node content"
  local _fn _out _rc
  for _fn in frame_services_up wait_for_pg "ensure_pg_db p" "ensure_minio_bucket b"; do
    _out=$( ${=_fn} 2>&1 ) && _rc=0 || _rc=$?
    assert_eq "$_rc" "1" "$_fn should fail"
    assert_contains "$_out" "$HOME/.config/frame/services.yml"
    assert_contains "$_out" "did not find expected node content"
  done
  assert_eq "$(grep -c -x -e up -e exec "$HOME/docker.log")" "0"
}

test_broken_stock_file_is_not_blamed_on_the_override() {
  _fake_docker; _override
  local FAKE_OVERRIDE_ERROR="boom" FAKE_BASE_ERROR=1
  local _out _rc
  _out=$( frame_services_check_override 2>&1 ) && _rc=0 || _rc=$?
  assert_eq "$_rc" "0"
  assert_eq "$_out" ""
}

test_override_that_renames_the_project_is_refused() {
  _override
  docker() { [[ "$*" == *services.yml* ]] && print "name: other" || print "name: frame"; }
  local _out _rc
  _out=$( frame_services_check_override 2>&1 ) && _rc=0 || _rc=$?
  assert_eq "$_rc" "1"
  assert_contains "$_out" "$HOME/.config/frame/services.yml"
  assert_contains "$_out" "'other' instead of 'frame'"
}

test_services_down_and_ps_use_the_override() {
  # black-box: a docker on PATH that logs, in place of the tripwire stub
  mkdir -p "$SANDBOX/bin"
  print -r -- '#!/bin/sh
echo "$*" >> "$HOME/docker.log"; echo "name: frame"' > "$SANDBOX/bin/docker"
  chmod +x "$SANDBOX/bin/docker"
  export PATH="$SANDBOX/bin:$PATH"
  run_frame services down
  assert_status 0
  run_frame services ps
  local _base="$FRAME_CHECKOUT/services/docker-compose.yml"
  assert_eq "$(<$HOME/docker.log)" "compose -f $_base down
compose -f $_base ps"
  _override
  run_frame services down
  run_frame services ps
  assert_contains "$(<$HOME/docker.log)" \
    "compose -f $_base -f $HOME/.config/frame/services.yml down"
  assert_contains "$(<$HOME/docker.log)" \
    "compose -f $_base -f $HOME/.config/frame/services.yml ps"
}

test_services_yaml_warns_once_and_still_starts() {
  _fake_docker
  local _y="$HOME/.config/frame/services.yaml" _out _rc _with
  mkdir -p "${_y:h}"; print "services: {}" > "$_y"
  for _with in "" services.yml; do
    if [[ -n "$_with" ]]; then _override; fi
    _out=$( { frame_services_up && ensure_pg_db p && ensure_minio_bucket b; } 2>&1 ) \
      && _rc=0 || _rc=$?
    assert_eq "$_rc" "0"
    assert_eq "$(print -r -- "$_out" | grep -cF "ignoring $_y")" "1" "override: ${_with:-none}"
    assert_contains "$_out" "only reads services.yml"
  done
  # ignored means ignored: it never reaches docker
  assert_not_contains "$(<$HOME/docker.log)" "services.yaml"
}

test_services_yaml_warns_on_down_and_ps() {
  mkdir -p "$SANDBOX/bin" "$HOME/.config/frame"
  print -r -- '#!/bin/sh
echo "name: frame"' > "$SANDBOX/bin/docker"
  chmod +x "$SANDBOX/bin/docker"
  export PATH="$SANDBOX/bin:$PATH"
  local _c
  for _c in down ps; do
    rm -f "$HOME/.config/frame/services.yaml"
    run_frame services $_c
    assert_not_contains "$OUT" "ignoring"
    print "services: {}" > "$HOME/.config/frame/services.yaml"
    run_frame services $_c
    assert_status 0
    assert_eq "$(print -r -- "$OUT" | grep -c ignoring)" "1"
  done
}

test_slow_health_wait_mentions_the_override_only_when_there_is_one() {
  assert_eq "$(_frame_services_wait_hint 60 postgres 2>&1)" ""
  _override
  assert_eq "$(_frame_services_wait_hint 59 postgres 2>&1)" ""
  assert_contains "$(_frame_services_wait_hint 60 postgres 2>&1)" "services.yml"
}

test_stack_is_driven_only_through_the_helper() {
  # a new `docker compose -f "$FRAME_SERVICES_COMPOSE"` would miss the override;
  # the helper and the check's two base-only reads are the exceptions.
  local _hits=$(cat "$FRAME_ROOT"/lib/*.sh "$FRAME_ROOT"/commands/*.sh "$FRAME_ROOT"/bin/frame \
    | grep 'docker compose -f' | grep -v ' config ' | grep -c .)
  assert_eq "$_hits" "1"
}

run_tests "$0"
