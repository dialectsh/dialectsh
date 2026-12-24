-- SPDX-License-Identifier: MIT
-- rt/ccache.lua - the compile cache of the bash dialect: what a file compiled to, kept by its text.
-- A file is compiled a unit at a time, each parsed after the one before has run (rt/bash.lua X.script1). An entry
-- holds a file's units in order, each with the options it was parsed under (its stamp) and its generated Lua; a
-- unit is reused only under the same stamp. Three places, nearest first:
--   this Lua state: the units with their loaded functions (a file sourced again);
--   this process (vp.ccmem): the entry as text, for the other strands (a nested bash);
--   the disk: ${XDG_CACHE_HOME:-$HOME/.cache}/dialectsh, the entry as text (generated Lua source, never bytecode);
--   an empty or relative XDG_CACHE_HOME counts as unset.
-- The key is a SHA-256 of the compiler's own code, how the file is compiled (first line, kind) and its stamp at
-- the start, and the text. DSH_NOCACHE (environment or shell variable) turns it all off.
local R, vp = R, vp
local C = {}
local concat, sub = table.concat, string.sub
local LIB = DSH_LIB or "."

-- a file larger than this is not kept (its generated Lua is some ten times larger); one smaller than MINSRC
-- compiles faster than the cache's own cost (its key); an entry past MAXENT bytes of Lua is not kept
local MAXSRC, MINSRC, MAXENT = 1 << 20, 2048, 8 << 20
local DISKCAP = 64 << 20
local MAGIC = "DSHC1\n"

-- serialized values: strings, integers, booleans and tables of them (an entry, a syntax error)
local function ser(v, o)
  local t = type(v)
  if t == "string" then o[#o + 1] = "s" .. #v .. ":" o[#o + 1] = v
  elseif math.type(v) == "integer" then o[#o + 1] = "i" .. v .. ";"
  elseif t == "boolean" then o[#o + 1] = v and "T" or "F"
  elseif t == "table" then
    local n = 0 for _ in pairs(v) do n = n + 1 end
    o[#o + 1] = "t" .. n .. ";"
    for k, x in pairs(v) do ser(k, o) ser(x, o) end
  else error("ccache: cannot keep a " .. t, 0) end
end
-- -> value, the position after it; a malformed text raises
local function des(s, i)
  local c = sub(s, i, i)
  if c == "s" then
    local n, j = string.match(s, "^(%d+):()", i + 1) n = tonumber(n)
    if not n or j + n - 1 > #s then error("bad", 0) end
    return sub(s, j, j + n - 1), j + n
  elseif c == "i" then
    local n, j = string.match(s, "^(%-?%d+);()", i + 1) n = math.tointeger(tonumber(n))
    if not n then error("bad", 0) end
    return n, j
  elseif c == "T" then return true, i + 1
  elseif c == "F" then return false, i + 1
  elseif c == "t" then
    local n, j = string.match(s, "^(%d+);()", i + 1) n = tonumber(n)
    if not n then error("bad", 0) end
    local t = {}
    for _ = 1, n do local k, x k, j = des(s, j) x, j = des(s, j) t[k] = x end
    return t, j
  end
  error("bad", 0)
end
-- the fields of a unit kept outside this Lua state (not its loaded functions)
local KEEP = {"s", "a", "c", "x", "e"}
local function pack(key, e)
  local us = {}
  for i, u in ipairs(e.u) do local k = {} for _, f in ipairs(KEEP) do k[f] = u[f] end us[i] = k end
  local o = {MAGIC, key, "\n"}
  ser({done = e.done, u = us}, o)
  return concat(o)
end
local function unpackent(key, t)
  if sub(t, 1, #MAGIC) ~= MAGIC or sub(t, #MAGIC + 1, #MAGIC + 65) ~= key .. "\n" then return nil end
  local ok, e, j = pcall(des, t, #MAGIC + 66)
  if not ok or j ~= #t + 1 or type(e) ~= "table" or type(e.u) ~= "table" then return nil end
  for i = 1, #e.u do local u = e.u[i] if type(u) ~= "table" or type(u.s) ~= "string" or not (type(u.c) == "string" or type(u.e) == "table")
    or u.a ~= nil and type(u.a) ~= "table" or u.x ~= nil and type(u.x) ~= "string" then return nil end end
  return e
end

-- the compiler's fingerprint: its library files as this process loaded them (their bytecode, vp.chunk), with this
-- file and rt/bash.lua (which say how a file is compiled). Nil when one is not known: no entry leaves this state.
-- Each file is digested by XXH64 (some 550 KB of bytecode, hashed in every process that keeps a file: SHA-256
-- took 2 ms); the library is our own, so a digest that only has to tell versions apart is enough. A release build
-- digests its own bytecode of each file (vp.libdigest), so nothing is dumped for it
local fp
local function fingerprint()
  if fp ~= nil then return fp end
  -- (loaded here if nothing has needed it yet: its parts are only known then)
  R.frontend("bash")
  local parts = R.feparts.bash
  local l = {} for _, p in ipairs(parts) do l[#l + 1] = p end
  l[#l + 1] = LIB .. "/rt/bash.lua" l[#l + 1] = LIB .. "/rt/ccache.lua"
  table.sort(l)
  local o = {MAGIC}
  local emb = vp.libembedded()
  if not emb then R.chunkflush() end
  for _, p in ipairs(l) do
    local d = emb and vp.libdigest(p)
    if d then
      o[#o + 1] = p .. "\0" .. d
    else
      if emb then R.chunkflush() emb = false end
      local bc = vp.chunk(p) if not bc then fp = false return fp end o[#o + 1] = p .. "\0" .. #bc .. "\0" .. vp.xxh64(bc)
    end
  end
  fp = vp.sha256(concat(o))
  return fp
end

-- Create an explicit cache root if missing. Leave an implicit HOME/.cache alone. Never cache in
-- an untrusted session or under a policy, which decide what the shell may touch
local dir
local function cachedir()
  if vp.untrusted() or #R.hooks > 0 then return false end
  if dir ~= nil then return dir end
  dir = false
  local x = os.getenv("XDG_CACHE_HOME")
  if x and sub(x, 1, 1) == "/" then
    if not vp.stat(x) then vp.ccdir(x) end
  else
    local h = os.getenv("HOME")
    x = h and sub(h, 1, 1) == "/" and h .. "/.cache"
  end
  if not x then return dir end
  local st = vp.stat(x)
  if st and st.type == "d" and vp.ccdir(x .. "/dialectsh") then dir = x .. "/dialectsh" end
  return dir
end

-- whether a text is compiled through the cache
function C.on(S, src)
  if #src > MAXSRC or #src < MINSRC or vp.untrusted() then return false end
  local x, y = os.getenv("DSH_NOCACHE"), R.get(S, "DSH_NOCACHE")
  return (x == nil or x == "") and (y == nil or y == "")
end

-- whether a build (an entry being made) has grown past what is kept, adding n bytes of Lua
function C.over(build, n) build.bytes = (build.bytes or 0) + n return build.bytes > MAXENT end
-- the disk only for a regular file: not standard input, a pipe or <( ), whose text may be a secret that would
-- outlive it there
local function ondisk(name) local st = name and vp.stat(name) return st and st.type == "f" and cachedir() end
-- the key: the compiler, then what is given (self-delimiting), then the text
function C.key(how, src) return vp.sha256(fingerprint() or "nofp", "\0", #how .. ":" .. how, src) end

-- this state's entries, by key and file name (a loaded function keeps the name it was loaded under); emptied
-- past MEMN entries or MEMB bytes of Lua
local MEMN, MEMB = 1000, 64 << 20
local mem, nmem, bmem = {}, 0, 0
function C.get(key, name)
  local k = key .. "\0" .. tostring(name)
  local e = mem[k] if e then return e end
  if not fingerprint() then return nil end
  local t = vp.ccmem(key)
  e = t and unpackent(key, t)
  if not e then
    local d = ondisk(name)
    t = d and vp.ccread(d .. "/" .. key .. ".dc")
    e = t and unpackent(key, t)
    if e then vp.ccmem(key, t) end
  end
  if e then C.keep(k, e) end
  return e
end
function C.keep(k, e)
  local b = 0 for _, u in ipairs(e.u) do b = b + #(u.c or "") end
  nmem, bmem = nmem + 1, bmem + b
  if nmem > MEMN or bmem > MEMB then mem, nmem, bmem = {}, 1, b end
  mem[k] = e
end
-- e: {done = the text was compiled to its end, u = {{s = stamp, a = aliases, c = Lua, x = text, e = syntax error,
-- f, w = its loaded functions}...}}
function C.put(key, name, e)
  C.keep(key .. "\0" .. tostring(name), e)
  if not fingerprint() then return end
  local ok, t = pcall(pack, key, e)
  if not ok or #t > MAXENT then return end
  vp.ccmem(key, t)
  local d = ondisk(name)
  -- (the directory is looked over for its size now and then, and after a large entry: not on every write)
  if d then vp.ccwrite(d, key .. ".dc", t, (#t > (1 << 20) or math.random(64) == 1) and DISKCAP or 0) end
end
return C
