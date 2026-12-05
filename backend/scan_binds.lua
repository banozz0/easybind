-- scan_binds.lua — easybind's declared-bind scan: runs the user's hyprland.lua against a stub `hl` and prints
-- every bind it declares, with the file and line that declared it. Never talks to Hyprland.
-- Derived from the scan in Omarchy's omarchy-menu-keybindings (Omarchy 4.5.0, MIT License,
-- "Copyright (c) David Heinemeier Hansson"; see NOTICE);
-- easybind adds MOD2/MOD3/MOD5, binds without a description, bind flags, submaps and file:line attribution.
-- Run: lua -E scan_binds.lua <hyprland.lua>   (HOME and OMARCHY_PATH pick the tree; EASYBIND_CONFIG_ROOT sets both)
-- Output: one tab-separated record per event, in config order:
--   submap modmask key description kind arg file line flags
-- kind is the bind's dispatcher kind (exec, lua, function, "") or one of:
--   unbind (an hl.unbind), load / loaded (a file starts / finishes loading), ok (the scan finished cleanly;
--   a scan without it failed). Tabs and newlines inside fields are escaped as \t and \n.
-- EASYBIND_OVERRIDE="<path>=<candidate>\n..." reads <candidate> wherever the config loads or opens <path>
-- (easybind validates a file before writing it without touching real paths).

local modifiers = { SHIFT = 1, CTRL = 4, CONTROL = 4, ALT = 8, MOD2 = 16, MOD3 = 32, SUPER = 64, MOD4 = 64,
  MOD5 = 128 }

local function split_keys(keys)
  local modmask = 0
  local key = ""

  for part in string.gmatch(tostring(keys or ""), "[^+]+") do
    local value = part:gsub("^%s+", ""):gsub("%s+$", "")
    local modifier = modifiers[string.upper(value)]

    if modifier then
      modmask = modmask + modifier
    else
      key = value
    end
  end

  return modmask, key
end

local function lua_literal(value)
  local value_type = type(value)

  if value_type == "string" then
    return string.format("%q", value)
  elseif value_type == "number" or value_type == "boolean" then
    return tostring(value)
  elseif value_type == "table" then
    local parts = {}
    local keys = {}
    local array_length = #value

    for index = 1, array_length do
      parts[#parts + 1] = lua_literal(value[index])
    end

    for key in pairs(value) do
      if not (type(key) == "number" and key >= 1 and key <= array_length and math.floor(key) == key) then
        keys[#keys + 1] = key
      end
    end

    table.sort(keys, function(left, right)
      return tostring(left) < tostring(right)
    end)

    for _, key in ipairs(keys) do
      local key_prefix
      if type(key) == "string" and key:match("^[%a_][%w_]*$") then
        key_prefix = key .. " = "
      else
        key_prefix = "[" .. lua_literal(key) .. "] = "
      end

      parts[#parts + 1] = key_prefix .. lua_literal(value[key])
    end

    return "{ " .. table.concat(parts, ", ") .. " }"
  elseif value_type == "nil" then
    return "nil"
  else
    return "nil"
  end
end

local function call_expression(path, ...)
  local args = {}

  for index = 1, select("#", ...) do
    args[index] = lua_literal(select(index, ...))
  end

  return path .. "(" .. table.concat(args, ", ") .. ")"
end

local function dispatcher(kind, arg, expr)
  return {
    __omarchy_dispatcher = true,
    kind = kind or "",
    arg = arg or "",
    expr = expr or "",
  }
end

local function dsp_proxy(path)
  return setmetatable({ path = path }, {
    __index = function(self, key)
      return dsp_proxy(self.path .. "." .. tostring(key))
    end,
    __call = function(self, ...)
      local first_arg = ...
      local expr = call_expression(self.path, ...)

      if self.path == "hl.dsp.exec_cmd" and type(first_arg) == "string" then
        return dispatcher("exec", first_arg, expr)
      end

      return dispatcher("lua", expr, expr)
    end,
  })
end

-- Stand-in for every Hyprland value the config reads while we only want its
-- binds. It has to be safe for the loops and comparisons user configs run at
-- load time: `ipairs` over it yields nothing (below), and comparisons,
-- arithmetic, and concatenation degrade to harmless values instead of raising
-- and aborting the scan halfway through the config.
local noop
noop = setmetatable({}, {
  -- A collection answers its first index and `list[#list]` (which is 0) with a
  -- stand-in and every other number with nil, so `while list[i] do` ends.
  __index = function(_, key)
    if type(key) == "number" and key ~= 1 and key ~= 0 then
      return nil
    end

    return noop
  end,
  __call = function()
    return noop
  end,
  __len = function()
    return 0
  end,
  __lt = function()
    return false
  end,
  __le = function()
    return false
  end,
  __unm = function()
    return 0
  end,
  __add = function()
    return 0
  end,
  __sub = function()
    return 0
  end,
  __mul = function()
    return 0
  end,
  __div = function()
    return 0
  end,
  __mod = function()
    return 0
  end,
  __idiv = function()
    return 0
  end,
  __pow = function()
    return 0
  end,
  __concat = function(left, right)
    if rawequal(left, noop) then
      return tostring(right)
    end

    return tostring(left)
  end,
  __tostring = function()
    return ""
  end,
})

-- A stub collection is empty to `ipairs`, so a loop over it never runs its
-- body against stand-in values.
local raw_ipairs = ipairs
function ipairs(list)
  if rawequal(list, noop) then
    return function() end, list, 0
  end

  return raw_ipairs(list)
end

local emit = io.stdout
local function field(value)
  return (tostring(value or ""):gsub("\\", "\\\\"):gsub("\t", "\\t"):gsub("\n", "\\n"))
end

-- The declaring line: the nearest enclosing file's main chunk, so a bind made by a helper function
-- (o.bind in helpers.lua, a local bind_command) is attributed to the line in the file that calls it.
local function declared_at()
  for level = 3, 40 do
    local info = debug.getinfo(level, "Sl")
    if not info then break end
    if info.what == "main" and info.source:sub(1, 1) == "@" then
      return info.source:sub(2), info.currentline
    end
  end
  return "", 0
end

local function event(kind, file)
  emit:write(table.concat({ "", "0", "", "", kind, "", field(file), "0", "" }, "\t"), "\n")
end

local current_submap = ""
local FLAGS = { "release", "repeating", "locked", "non_consuming", "transparent", "ignore_mods", "long_press",
  "submap_universal", "click", "drag", "dont_inhibit" }

hl = setmetatable({
  dsp = dsp_proxy("hl.dsp"),
  bind = function(keys, bind_dispatcher, opts)
    opts = opts or {}
    local modmask, key = split_keys(keys)
    local kind = ""
    local arg = ""

    if type(bind_dispatcher) == "table" and bind_dispatcher.__omarchy_dispatcher then
      kind = bind_dispatcher.kind or ""
      arg = bind_dispatcher.arg or bind_dispatcher.expr or ""
    elseif type(bind_dispatcher) == "string" and bind_dispatcher ~= "" then
      kind = "exec"
      arg = bind_dispatcher
    elseif o and o.bind_commands and o.bind_commands[bind_dispatcher] then
      kind = "exec"
      arg = o.bind_commands[bind_dispatcher]
    elseif o and o.bind_expressions and o.bind_expressions[bind_dispatcher] then
      kind = "lua"
      arg = o.bind_expressions[bind_dispatcher]
    elseif type(bind_dispatcher) == "function" then
      kind = "function"
    end

    local flags = {}
    for _, name in raw_ipairs(FLAGS) do
      if opts[name] == true then flags[#flags + 1] = name end
    end
    local file, line = declared_at()
    emit:write(table.concat({ field(current_submap), tostring(modmask), field(key), field(opts.description or opts.desc),
      field(kind), field(arg), field(file), tostring(line), table.concat(flags, ",") }, "\t"), "\n")

    return noop
  end,
  -- An unbind removes earlier binds of that chord: emitted as kind "unbind", applied by the reader.
  unbind = function(keys)
    local modmask, key = split_keys(keys)
    emit:write(table.concat({ field(current_submap), tostring(modmask), field(key), "", "unbind", "", "", "0", "" },
      "\t"), "\n")
  end,
  define_submap = function(name, reset_or_fn, fn)
    local body = type(reset_or_fn) == "function" and reset_or_fn or fn
    if type(body) ~= "function" then return end
    local outer = current_submap
    current_submap = tostring(name)
    pcall(body)
    current_submap = outer
  end,
  get_config = function()
    return nil
  end,
}, {
  __index = function()
    return noop
  end,
})

-- EASYBIND_CMD_PATH: the PATH the config sees when it looks programs up (Omarchy's o.cmd_present). A fixture
-- tree sets it to <root>/bin, so which programs are "installed" comes from the tree, not the host.
local TRACE, CMD_PATH = os.getenv("EASYBIND_TRACE") == "1", os.getenv("EASYBIND_CMD_PATH")
local raw_getenv = os.getenv
os.getenv = function(name)
  if name == "PATH" and CMD_PATH then return CMD_PATH end
  return raw_getenv(name)
end

-- EASYBIND_OVERRIDE: <real path> -> <candidate path>, applied by io.open and the loaders below.
local OVERRIDE = {}
for real, cand in (os.getenv("EASYBIND_OVERRIDE") or ""):gmatch("([^\n=]+)=([^\n]+)") do OVERRIDE[real] = cand end

-- The scan only reads. A config can start processes or write files at load (an app's shortcut file
-- may open a pipe to its daemon): every such call becomes a no-op here.
local null_file
null_file = setmetatable({}, { __index = function(_, method)
  if method == "lines" then return function() return function() return nil end end end
  if method == "read" then return function() return nil end end
  return function() return null_file end
end })
local raw_open, raw_popen = io.open, io.popen

-- Two pipes Omarchy's config reads stay working, both read-only:
-- require_all.lua's directory listing, matched as its whole command template;
-- `omarchy-default-dictation` with no argument, answered here from the file it reads, so no process starts.
local LISTING = "^find '[^']*' %-maxdepth 1 %-type f %-name '%*%.lua' %-printf '%%f\\n' 2>/dev/null | sort$"
local function lines_of(text)
  return setmetatable({}, { __index = function(self, method)
    if method == "read" then return function() local t = text; text = nil; return t end end
    if method == "lines" then return function() local done = false; return function()
      if done then return nil end; done = true; return text end end end
    return function() return self end
  end })
end
io.popen = function(cmd, mode)
  if type(cmd) == "string" and (mode == nil or mode == "r") then
    if cmd:match(LISTING) then
      return raw_popen(cmd, "r")
    end
    if cmd == "omarchy-default-dictation 2>/dev/null" then
      local home = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
      local f = raw_open(home .. "/omarchy/defaults/dictation", "r")
      local backend = f and f:read("l")
      if f then f:close() end
      return lines_of(backend and backend:match("^[a-z0-9][a-z0-9-]*$") and backend or nil)
    end
  end
  io.stderr:write("easybind denied popen: ", tostring(cmd), "\n")
  return null_file
end
io.open = function(path, mode)
  if type(path) ~= "string" then return nil, "not a path" end
  if mode and mode:find("[wa+]") then return null_file end
  return raw_open(OVERRIDE[path] or path, mode)
end
io.write = function() return null_file end
io.output = function() return null_file end
print = function() end
os.execute = function() return nil end
os.remove = function() return nil end
os.rename = function() return nil end
local raw_exit = os.exit
os.exit = function() error("os.exit during bind scan") end

-- File loading: every dofile/loadfile/require goes through one loader, which applies EASYBIND_OVERRIDE and
-- brackets the file's run with load/loaded events. Chunks keep their real path as source name, so
-- attribution names the real file even when a candidate is read.
local raw_load, raw_require = load, require

-- package.searchpath, but a candidate in EASYBIND_OVERRIDE counts as present even when its real path does not exist
-- yet (a bindings.lua easybind is about to create).
local function searchpath(name, path)
  local fname = name:gsub("%.", "/")
  for template in path:gmatch("[^;]+") do
    local file = template:gsub("%?", fname)
    if OVERRIDE[file] then return file end
    local f = raw_open(file, "r")
    if f then
      f:close()
      return file
    end
  end
  return nil
end

local function read_text(path)
  local f = raw_open(OVERRIDE[path] or path, "r")
  if not f then return nil end
  local text = f:read("a")
  f:close()
  return text
end

local function bracketed(path, chunk)
  return function(...)
    event("load", path)
    local results = table.pack(chunk(...))
    event("loaded", path)
    return table.unpack(results, 1, results.n)
  end
end

function loadfile(path, mode, env)
  local text = read_text(path)
  if not text then return nil, "cannot open " .. tostring(path) end
  text = text:gsub("^#[^\n]*", "")
  local chunk, err
  if env == nil then chunk, err = raw_load(text, "@" .. path, mode or "bt")
  else chunk, err = raw_load(text, "@" .. path, mode or "bt", env) end
  if not chunk then return nil, err end
  return bracketed(path, chunk)
end

function dofile(path)
  local chunk = assert(loadfile(path))
  return chunk()
end

function require(name)
  if package.loaded[name] ~= nil or package.preload[name] then return raw_require(name) end
  local path = searchpath(name, package.path)
  if not path then return raw_require(name) end
  local value = assert(loadfile(path))(name, path)
  if value == nil then value = true end
  if package.loaded[name] == nil then package.loaded[name] = value end
  return package.loaded[name]
end

local config = arg and arg[1] or (os.getenv("HOME") .. "/.config/hypr/hyprland.lua")
local file = io.open(config, "r")

if not file then
  io.stderr:write("no config at ", config, "\n")
  raw_exit(3)
else
  file:close()
  -- Stops a runaway loop in the config long before the timeout above, which
  -- stays the backstop for one the hook cannot reach, such as in a coroutine.
  -- EASYBIND_TRACE=1 lists every Lua file the config loads (tests/test_read.py checks they stay in the tree).
  local trace, traced = TRACE, {}
  debug.sethook(function(event)
    if event == "count" then error("instruction limit exceeded") end
    local info = debug.getinfo(2, "S")
    if info and info.source:sub(1, 1) == "@" and not traced[info.source] then
      traced[info.source] = true
      io.stderr:write("EASYBIND_TRACED ", info.source:sub(2), "\n")
    end
  end, trace and "c" or "", 50000000)
  local ok, err = pcall(dofile, config)
  debug.sethook()
  if not ok then
    io.stderr:write("lua bind scan failed: " .. tostring(err) .. "\n")
    raw_exit(3)
  end
  event("ok", config)
end
