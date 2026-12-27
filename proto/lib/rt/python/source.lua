-- SPDX-License-Identifier: MIT
-- Filesystem search for the trusted Python frontend.
local M = {}

local function join(dir, leaf)
  return (dir == "/" and "" or dir) .. "/" .. leaf
end

-- (in a working directory that was deleted there is no absolute name: the path stays as it is)
local function absolute(path)
  local cwd = path:sub(1,1) ~= "/" and vp.getcwd()
  return cwd and join(cwd, path) or path
end

-- What CPython calls the program's own file (__file__, its code, tracebacks and warnings): the working directory at
-- the start and the path as typed. "./", ".." and symbolic links stay in it; os.path.realpath() is for the script.
M.program_file = absolute

local function regular(path)
  local st = vp.stat(path)
  return st and st.type == "f"
end

local function absolute_entry(entry)
  local parts = {}
  for part in absolute(entry):gmatch("[^/]+") do
    if part == ".." then
      parts[#parts] = nil
    elseif part ~= "." then
      parts[#parts+1] = part
    end
  end
  return "/" .. table.concat(parts, "/")
end

local function read_pth(file, dir, add)
  if not regular(file) then return end
  local fd = vp.open(file, "r")
  if not fd then return end
  local chunks = {}
  while true do
    local chunk = vp.read(fd, 65536)
    if not chunk or chunk == "" then break end
    chunks[#chunks+1] = chunk
  end
  vp.close(fd)
  local text = table.concat(chunks):gsub("^\239\187\191", "")
  for line in text:gmatch("[^\r\n]+") do
    line = line:match("^(.*%S)") or ""
    if line ~= "" and not line:find("%z") and not line:match("^#") and not line:match("^import[ \t]") then
      add(line:sub(1,1) == "/" and line or join(dir, line), true)
    end
  end
end

function M.path(P, S)
  local first = ""
  if S.file then
    local script = vp.realpath(S.file) or absolute(S.file)
    first = script:match("^(.+)/") or "/"
  end
  local paths = {first}
  local seen = {}
  local function add(path, existing)
    path = absolute_entry(path)
    if seen[path] then return end
    if existing then
      local st = vp.stat(path)
      if not st or st.type ~= "d" then return end
    end
    seen[path] = true
    paths[#paths+1] = path
  end
  local env = not S.python_ignore_env and R.get(S, "PYTHONPATH")
  if env and env ~= "" then
    for entry in (env .. ":"):gmatch("([^:]*):") do add(entry) end
  end
  local function site(root)
    if not root or root == "" then return end
    local dir = absolute_entry(join(root, "lib/python3.13/site-packages"))
    if not vp.readdir(dir) then return end
    add(dir)
    M.pth(dir, add)
  end
  site(R.get(S, "VIRTUAL_ENV"))
  site(M.user_base(function(key) return R.get(S, key) end))
  return P.list(paths)
end

-- The user base is PYTHONUSERBASE, else HOME/.local, as site and sysconfig report it.
function M.user_base(getenv)
  local base = getenv("PYTHONUSERBASE")
  if base and base ~= "" then return base end
  local home = getenv("HOME")
  if home and home ~= "" then return join(home, ".local") end
end

-- Adds the directories named by the sorted, non-hidden .pth files in dir.
function M.pth(dir, add)
  local names = vp.readdir(dir)
  if not names then return end
  table.sort(names)
  for _, name in ipairs(names) do
    if name:match("^[^.].*%.pth$") then read_pth(join(dir, name), dir, add) end
  end
end

M.absolute_entry = absolute_entry

function M.find(P, paths, key)
  if key:find("[/%z]") or key == "" then return end
  local dirs = {}
  for entry in P.iter(paths) do
    local root = P.payload(entry)
    if type(root) == "string" and not root:find("%z") then
      local base = join(absolute(root), key)
      local st = vp.stat(base)
      if st and st.type == "d" then
        local init = join(base, "__init__.py")
        if regular(init) then return {filename=init, package=true, dirs={base}} end
        dirs[#dirs+1] = base
      end
      if regular(base .. ".py") then return {filename=base .. ".py"} end
    end
  end
  if #dirs > 0 then return {package=true, dirs=dirs, namespace=true} end
end

function M.execute(P, record, mapping)
  if record.namespace then return end
  local file = record.filename
  if record.init then return P.run_unit(record.init, mapping, mapping, file) end
  local stream = {name=file}
  R.need("python/disk").attach(P, stream, "r")
  local chunks = {}
  local function read()
    while true do
      local bytes = stream.pull()
      if bytes == "" then return end
      chunks[#chunks+1] = bytes
    end
  end
  local ok, err = pcall(read)
  stream.close()
  if not ok then error(err, 0) end
  local source = table.concat(chunks):gsub("^\239\187\191", "")
  local unit = P.compile_source(source, file, "exec", false, 0)
  return P.run_unit(unit.init, mapping, mapping, file, nil, unit)
end

return M
