-- SPDX-License-Identifier: MIT
-- rt/yaml.lua: YAML <-> nu values (from yaml, to yaml, open x.yaml; Taskfiles). Our own code. MIT
-- The reader and writer are lib/pure/yamltext.lua (shared with dsh's parseYaml and toYaml); this file gives them nu's
-- values. Several documents read as a list of them. Written as nu 0.117 writes.
local N = R.need("value")
local NULL, throw, list, rec, rset = N.NULL, N.throw, N.list, N.rec, N.rset
local mtype = math.type
local YT = R.pure("yamltext")
local Y = {}

local B = {null = NULL, list = function() return list() end, push = function(l, v) l[#l + 1] = v end, len = function(l) return #l end, at = function(l, i) return l[i] end,
  map = rec, put = rset, has = function(m, k) return m.v[k] ~= nil end, get = function(m, k) return m.v[k] end, each = function(m) return m.k end,
  ismap = function(x) return type(x) == "table" and x.t == "rec" end, islist = function(x) return type(x) == "table" and x.t == "list" end,
  key = function(v) return v == NULL and "" or N.to_str(v) end,
  num = function(t, x, big) if big then local b = t:find("^0x") and 16 or t:find("^0o") and 8 or 10
    N.fail("shell::yaml::parse::int::base"..b, "Parsing Int Base "..b.." failed", "number too large to fit in target type") end return x end,
  bad = function(m, line) throw("Error while parsing YAML: " .. m .. " at line " .. line) end,
  unsup = function(what) throw("unsupported: YAML " .. what .. " (from yaml reads a common subset)") end}

-- An alias gives the anchor's value itself, no copy, but whoever writes or walks the values meets it each time: a few
-- lines of aliases of aliases are more than any memory holds. So the nodes that aliases stand for are counted, with the
-- limit of dsh's parseYaml (lib/pure/ddoc.lua).
local NODES = 1000000
local function counter()
  local sizes, total = {}, 0
  local function size(v)
    if type(v) ~= "table" or v.t ~= "rec" and v.t ~= "list" then return 1 end
    if sizes[v] then return sizes[v] end
    local n = 1
    if v.t == "list" then for i = 1, #v do n = n + size(v[i]) end
    else for _, k in ipairs(v.k) do n = n + size(v.v[k]) end end
    sizes[v] = n
    return n
  end
  return function(v)
    total = total + size(v)
    if total > NODES then
      throw("Error while parsing YAML: aliases expand to more than " .. NODES .. " nodes (an alias bomb?)")
    end
    return v
  end
end

function Y.parse(src)
  B.alias = counter()
  local docs = YT.parseall(src, B)
  if docs.n == 0 then return NULL end
  if docs.n == 1 then return docs[1] end
  local l = list() for k = 1, docs.n do l[k] = docs[k] end return l
end

-- the shortest digits that read back, fixed between 1e-5 and 1e16, else d.ddde+N (as nu)
local function float(x)
  if x ~= x then return ".nan" elseif x == math.huge then return ".inf" elseif x == -math.huge then return "-.inf" end
  local p = 0
  while p < 17 and tonumber(string.format("%." .. p .. "e", x)) ~= x do p = p + 1 end
  local ax = math.abs(x)
  if ax ~= 0 and (ax >= 1e16 or ax < 1e-5) then
    local m, e = string.match(string.format("%." .. p .. "e", x), "^(-?[%d%.]+)e([-+]%d+)$")
    if m:find("%.") then m = m:gsub("0+$", ""):gsub("%.$", ".0") else m = m .. ".0" end
    local en = tonumber(e) return m .. "e" .. (en < 0 and "-" or "+") .. math.abs(en) end
  local e10 = ax == 0 and 0 or tonumber(string.match(string.format("%e", x), "e([-+]%d+)$"))
  local g = string.format("%." .. math.max(1, p - e10) .. "f", x)
  if g:find("%.") then g = g:gsub("0+$", ""):gsub("%.$", ".0") end
  if tonumber(g) ~= x then g = string.format("%.17g", x) end
  return g end
local A = {
  strict = true,
  padblank = true,
  kind = function(v) if type(v) == "string" then return "string" end
    if type(v) == "table" then if v.t == "rec" then return "map" elseif v.t == "list" then return "list" end end return "scalar" end,
  keys = function(m) return m.k end, get = function(m, k) return m.v[k] end, len = function(l) return #l end, at = function(l, i) return l[i] end,
  scalar = function(v)
    if v == NULL or v == nil then return "null" end
    local ty = type(v)
    if ty == "boolean" then return v and "true" or "false" end
    if ty == "number" then if mtype(v) == "integer" then return tostring(v) end return float(v) end
    if v.t == "fs" then return "!filesize " .. v.n end
    if v.t == "dur" then return "!duration " .. v.n end
    if v.t == "toml-local" then return YT.dq(v.s) end
    if v.t == "date" and v.toml then return YT.dq(v.toml) end
    throw("unsupported: to yaml of a " .. N.typeof(v)) end,
  fail = function(m) throw(m) end}
function Y.write(v) return YT.write(v, A) end

return Y
