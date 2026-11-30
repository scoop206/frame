-- buffers.lua — the buffer definitions a frame boots with, merged from up to
-- three files of the same shape (README "Buffer Definitions"):
--
--   frame    $FRAME_ROOT/buffers.json       what ships with frame
--   user     ~/.config/frame/buffers.json   every project on this machine
--   project  <checkout>/.frame/buffers.json committed, beside the .frame config
--
-- load() merges them by name, in the order given: a later file's entry replaces
-- the whole entry of the same name (no field-by-field merge), other entries are
-- kept, new names are added. A missing file is skipped. Nothing here fails a
-- boot: an unparsable file, or an entry that can't work, is left out with a
-- warning that names the file, and whatever the earlier files said stands.
--
-- Entries of frame's own file are taken as they are (tests/unit checks them).

local M = {}

local MODES = { bare = true, durable = true, prefill = true }
local FIELDS = { name = true, mode = true, command = true, dir = true,
  env = true, focus = true }

local function is_array(t)
  if type(t) ~= 'table' then return false end
  for k in pairs(t) do if type(k) ~= 'number' then return false end end
  return true
end

-- read(path) → entries | nil, why (nil, nil when there is no such file)
local function read(path)
  if vim.fn.getftype(path) == '' then return nil end
  if vim.fn.filereadable(path) ~= 1 then return nil, "can't be read" end
  local ok, data = pcall(vim.json.decode,
    table.concat(vim.fn.readfile(path), '\n'), { luanil = { object = true } })
  if not ok then return nil, 'not valid JSON (' .. tostring(data) .. ')' end
  if not is_array(data) then return nil, 'not a JSON array of buffers' end
  return data
end

-- What frame needs from the buffer it calls claude, whoever defines it. The
-- name is what the broker, `frame req` and FrameReady go by, so that part holds
-- for any definition. The rest has to be in the entry: ${FRAME_CLAUDE_FLAGS}
-- carries frame's hooks (status, notify, replies — without them a brokered
-- request never ends) and --resume; FrameClaudeAlive looks for a claude process
-- under the buffer's shell; and the folder trust and the transcript a resume
-- needs are set up for the frame's own directory, so claude has to run there.
local function claude_problem(b)
  if (b.mode or 'durable') ~= 'durable' then
    return 'its mode must be durable — frame has to start claude itself'
  end
  local command = b.command or ''
  local rest, n = command:gsub('%${FRAME_CLAUDE_FLAGS}', '')
  if n ~= 1 then
    return 'its command must include ${FRAME_CLAUDE_FLAGS} once — it carries'
      .. " frame's hooks and session resume"
  end
  if not rest:find('claude', 1, true) then
    return 'its command must run claude (or something with claude in its name)'
      .. ' — frame tells by that whether claude is running'
  end
  if (b.dir or '') ~= '' then
    return "it can't set dir — claude's folder trust and session resume go by"
      .. " the frame's own directory"
  end
end

local function problem(b)
  if type(b) ~= 'table' or (is_array(b) and next(b) ~= nil) then
    return 'not an object'
  end
  if type(b.name) ~= 'string' or not b.name:match('^%w[%w._-]*$') then
    return 'needs a name (letters, digits, . _ -; starting with a letter or digit)'
  end
  if b.mode ~= nil and not MODES[b.mode] then
    return 'mode must be bare, durable or prefill'
  end
  for _, f in ipairs({ 'command', 'dir' }) do
    if b[f] ~= nil and type(b[f]) ~= 'string' then return f .. ' must be a string' end
  end
  if b.env ~= nil then
    local ok = is_array(b.env)
    if ok then for _, e in ipairs(b.env) do ok = ok and type(e) == 'string' end end
    if not ok then return 'env must be an array of variable names' end
  end
  if b.focus ~= nil and type(b.focus) ~= 'boolean' then
    return 'focus must be true or false'
  end
  if b.name == 'claude' then return claude_problem(b) end
end

-- load(frame_path, overrides) → index (name → entry), warnings. `overrides` is
-- a list of paths, lowest precedence first; '' is skipped.
function M.load(frame_path, overrides)
  local index, warnings = {}, {}
  local function warn(path, text) warnings[#warnings + 1] = path .. ': ' .. text end

  local function each(path, take)
    if path == '' then return end
    local entries, why = read(path)
    if why then warn(path, 'ignored — ' .. why) end
    for i, b in ipairs(entries or {}) do take(i, b) end
  end

  each(frame_path, function(_, b) index[b.name] = b end)
  for _, path in ipairs(overrides) do
    local seen = {}
    each(path, function(i, b)
      local why = problem(b)
      local label = (type(b) == 'table' and type(b.name) == 'string' and b.name ~= '')
        and ('buffer "' .. b.name .. '"') or ('entry ' .. i)
      if why then return warn(path, label .. ' ignored — ' .. why) end
      local unknown = {}
      for k in pairs(b) do
        if not FIELDS[k] then unknown[#unknown + 1] = '"' .. tostring(k) .. '"' end
      end
      if #unknown > 0 then
        table.sort(unknown)
        warn(path, label .. ' has fields frame does not know: ' .. table.concat(unknown, ', '))
      end
      if seen[b.name] then warn(path, label .. ' is defined twice — using the last') end
      seen[b.name] = true
      index[b.name] = b
    end)
  end
  return index, warnings
end

return M
