#!/usr/bin/env zsh
# Buffer definitions from several files (layouts/buffers.lua, read by
# layouts/session.lua): frame's buffers.json, the user's, the project's. Run in
# a REAL headless nvim; skipped when none is installed. Every file lives in the
# sandbox, XDG_CONFIG_HOME included.
source "${${(%):-%x}:A:h:h}/helpers/harness.zsh"

_real_nvim() {
  local d
  for d in ${(s.:.)PATH}; do
    [[ "$d" == "$TESTS_DIR/stubs" ]] && continue
    [[ -x "$d/nvim" ]] && { print -r -- "$d/nvim"; return 0; }
  done
  return 1
}

_need_nvim() { _real_nvim >/dev/null || { skip "no real nvim"; return 1; } }

layers_up() {
  export XDG_CONFIG_HOME="$SANDBOX/xdg"
  USER_FILE="$XDG_CONFIG_HOME/frame/buffers.json"
  PROJ_FILE="$SANDBOX/proj/.frame/buffers.json"
  mkdir -p "${USER_FILE:h}" "${PROJ_FILE:h}" "$SANDBOX/root"
  cp "$FRAME_CHECKOUT/buffers.json" "$SANDBOX/root/buffers.json"
}

# load_layers — the merged index, one "name mode=… command=… dir=… focus=…"
# line each (fields a definition lacks are -), then "warn: …" lines.
load_layers() {
  cat > "$SANDBOX/load.lua" <<'LUA'
local m = dofile(arg[1])
local index, warnings = m.load(arg[2], { arg[3], arg[4] })
local names = {}
for n in pairs(index) do names[#names + 1] = n end
table.sort(names)
for _, n in ipairs(names) do
  local b = index[n]
  io.stdout:write(('%s mode=%s command=%s dir=%s focus=%s\n'):format(n,
    b.mode or '-', b.command or '-', b.dir or '-', tostring(b.focus or '-')))
end
for _, w in ipairs(warnings) do io.stdout:write('warn: ' .. w .. '\n') end
LUA
  "$(_real_nvim)" -u NONE -l "$SANDBOX/load.lua" "$FRAME_CHECKOUT/layouts/buffers.lua" \
    "$SANDBOX/root/buffers.json" "$USER_FILE" "$PROJ_FILE" 2>&1
}

# boot BUFFERS… — source session.lua with those buffers, print messages + buffers.
boot() {
  print -r -- 'pcall(function()
  io.stdout:write(vim.fn.execute("messages") .. "\n" .. _G.FrameDebug() .. "\n")
end)
vim.cmd("qa!")' > "$SANDBOX/t.lua"
  FRAME_NAME=tgt FRAME_TOPIC=t FRAME_BUFFERS="$*" FRAME_ROOT="$SANDBOX/root" \
    "$(_real_nvim)" --headless -u NONE -c "source $FRAME_CHECKOUT/layouts/session.lua" \
    -c "luafile $SANDBOX/t.lua" 2>/dev/null
}

test_no_override_files_is_frames_registry() {
  _need_nvim || return 0
  layers_up
  local out; out=$(load_layers)
  assert_eq "$out" "claude mode=durable command=claude \${FRAME_CLAUDE_FLAGS} dir=- focus=true
local mode=bare command=- dir=- focus=-
ngrok mode=prefill command=ngrok http \${FRAME_VITE_PORT} dir=- focus=-
server mode=durable command=\${SERVER_CMD} dir=- focus=-
vite mode=durable command=npm run dev dir=\${VITE_DIR} focus=-"
}

test_user_file_adds_and_replaces_whole_entries() {
  _need_nvim || return 0
  layers_up
  print -r -- '[{"name":"logs","command":"tail -f x"},{"name":"vite","command":"pnpm dev"}]' > "$USER_FILE"
  local out; out=$(load_layers)
  assert_contains "$out" "logs mode=- command=tail -f x"
  assert_contains "$out" "vite mode=- command=pnpm dev dir=- focus=-"   # dir is gone
  assert_contains "$out" "server mode=durable"
  assert_not_contains "$out" "warn:"
}

test_project_beats_user() {
  _need_nvim || return 0
  layers_up
  print -r -- '[{"name":"logs","command":"user","dir":"u"},{"name":"mine","mode":"bare"}]' > "$USER_FILE"
  print -r -- '[{"name":"logs","command":"project"}]' > "$PROJ_FILE"
  local out; out=$(load_layers)
  assert_contains "$out" "logs mode=- command=project dir=-"
  assert_contains "$out" "mine mode=bare"
}

test_malformed_file_is_named_and_the_rest_loads() {
  _need_nvim || return 0
  layers_up
  print -r -- '[{"name":"logs",]' > "$USER_FILE"
  print -r -- '[{"name":"ok","mode":"bare"}]' > "$PROJ_FILE"
  local out; out=$(load_layers)
  assert_contains "$out" "warn: $USER_FILE: ignored — not valid JSON"
  assert_contains "$out" "ok mode=bare"
  assert_contains "$out" "claude mode=durable"
}

test_empty_and_wrong_shape_files_warn() {
  _need_nvim || return 0
  layers_up
  : > "$USER_FILE"
  print -r -- '{"name":"logs"}' > "$PROJ_FILE"
  local out; out=$(load_layers)
  assert_contains "$out" "warn: $USER_FILE: ignored — not valid JSON"
  assert_contains "$out" "warn: $PROJ_FILE: ignored — not a JSON array"
  assert_contains "$out" "claude mode=durable"
}

test_unreadable_path_warns() {
  _need_nvim || return 0
  layers_up
  mkdir "$USER_FILE"
  assert_contains "$(load_layers)" "warn: $USER_FILE: ignored — can't be read"
}

test_bad_entries_are_dropped_one_by_one() {
  _need_nvim || return 0
  layers_up
  print -r -- '["x", null, {}, {"name":7}, {"name":"two words"}, {"name":"local","mode":"fancy"},
    {"name":"a","command":1}, {"name":"b","dir":[]}, {"name":"c","env":"PORT"},
    {"name":"d","env":[1]}, {"name":"e","focus":"yes"}, {"name":"nulls","dir":null},
    {"name":"typo","cmd":"x"}, {"name":"twice","command":"1"}, {"name":"twice","command":"2"}]' > "$USER_FILE"
  local out; out=$(load_layers)
  local w="warn: $USER_FILE:"
  assert_contains "$out" "$w entry 1 ignored — not an object"
  assert_contains "$out" "$w entry 2 ignored — not an object"
  assert_contains "$out" "$w entry 3 ignored — needs a name"
  assert_contains "$out" "$w entry 4 ignored — needs a name"
  assert_contains "$out" "$w buffer \"two words\" ignored — needs a name"
  assert_contains "$out" "$w buffer \"local\" ignored — mode must be"
  assert_contains "$out" "$w buffer \"a\" ignored — command must be a string"
  assert_contains "$out" "$w buffer \"b\" ignored — dir must be a string"
  assert_contains "$out" "$w buffer \"c\" ignored — env must be"
  assert_contains "$out" "$w buffer \"d\" ignored — env must be"
  assert_contains "$out" "$w buffer \"e\" ignored — focus must be"
  assert_contains "$out" "$w buffer \"typo\" has fields frame does not know: \"cmd\""
  assert_contains "$out" "$w buffer \"twice\" is defined twice"
  assert_contains "$out" "local mode=bare"            # frame's own stands
  assert_contains "$out" $'\nnulls mode=-'
  assert_contains "$out" "twice mode=- command=2"
}

test_claude_override_that_keeps_frames_contract() {
  _need_nvim || return 0
  layers_up
  print -r -- '[{"name":"claude","command":"FOO=1 claude ${FRAME_CLAUDE_FLAGS} --model opus","env":["FOO"],"focus":true}]' > "$USER_FILE"
  local out; out=$(load_layers)
  assert_contains "$out" "claude mode=- command=FOO=1 claude \${FRAME_CLAUDE_FLAGS} --model opus"
  assert_not_contains "$out" "warn:"
}

test_claude_override_that_breaks_it_is_refused() {
  _need_nvim || return 0
  layers_up
  local e want out
  for e want in \
    '{"name":"claude","command":"claude"}'                                       'must include ${FRAME_CLAUDE_FLAGS}' \
    '{"name":"claude"}'                                                          'must include ${FRAME_CLAUDE_FLAGS}' \
    '{"name":"claude","command":"other ${FRAME_CLAUDE_FLAGS}"}'                  'must run claude' \
    '{"name":"claude","mode":"prefill","command":"claude ${FRAME_CLAUDE_FLAGS}"}' 'mode must be durable' \
    '{"name":"claude","mode":"bare"}'                                            'mode must be durable' \
    '{"name":"claude","dir":"web","command":"claude ${FRAME_CLAUDE_FLAGS}"}'     "can't set dir"
  do
    print -r -- "[$e]" > "$PROJ_FILE"
    out=$(load_layers)
    assert_contains "$out" "warn: $PROJ_FILE: buffer \"claude\" ignored — "
    assert_contains "$out" "$want"
    assert_contains "$out" "claude mode=durable command=claude \${FRAME_CLAUDE_FLAGS} dir=- focus=true"
  done
}

test_refused_project_claude_leaves_the_users() {
  _need_nvim || return 0
  layers_up
  print -r -- '[{"name":"claude","command":"claude ${FRAME_CLAUDE_FLAGS} --verbose"}]' > "$USER_FILE"
  print -r -- '[{"name":"claude","command":"claude"}]' > "$PROJ_FILE"
  assert_contains "$(load_layers)" "claude mode=- command=claude \${FRAME_CLAUDE_FLAGS} --verbose"
}

test_session_opens_buffers_from_both_files() {
  _need_nvim || return 0
  layers_up
  print -r -- '[{"name":"ulog","command":"cat"}]' > "$USER_FILE"
  print -r -- '[{"name":"plog","mode":"bare"}]' > "$PROJ_FILE"
  local out; out=$(FRAME_PROJECT_BUFFERS="$PROJ_FILE" boot local ulog plog)
  assert_contains "$out" $'buffers\tlocal,plog,ulog'
}

test_session_without_a_project_uses_frame_and_user() {
  _need_nvim || return 0
  layers_up
  print -r -- '[{"name":"ulog","command":"cat"}]' > "$USER_FILE"
  print -r -- '[{"name":"plog","mode":"bare"}]' > "$PROJ_FILE"
  local out; out=$(boot local ulog plog)
  assert_contains "$out" $'buffers\tlocal,ulog'
  assert_contains "$out" "unknown buffer \"plog\" — define it in $USER_FILE"
}

test_session_falls_back_to_home_config() {
  _need_nvim || return 0
  layers_up
  unset XDG_CONFIG_HOME
  mkdir -p "$HOME/.config/frame"
  print -r -- '[{"name":"hlog","command":"cat"}]' > "$HOME/.config/frame/buffers.json"
  assert_contains "$(boot hlog)" $'buffers\thlog'
}

test_session_warns_and_still_boots() {
  _need_nvim || return 0
  layers_up
  print -r -- 'nope' > "$PROJ_FILE"
  local out; out=$(FRAME_PROJECT_BUFFERS="$PROJ_FILE" boot local ghost)
  assert_contains "$out" "frame: $PROJ_FILE: ignored — not valid JSON"
  assert_contains "$out" "unknown buffer \"ghost\" — define it in $PROJ_FILE or $USER_FILE"
  assert_contains "$out" $'buffers\tlocal'
}

run_tests "$0"
