-- SPDX-License-Identifier: MIT
-- rt/toml.lua: TOML 1.0 <-> nu values (from toml, to toml, open x.toml). Our own code. MIT
-- The reader and writer are lib/pure/tomltext.lua (shared with dsh's parseToml and toToml); this file gives them nu's values.
local N = R.need("value")
local NULL, throw, list, rec, rset = N.NULL, N.throw, N.list, N.rec, N.rset
local mtype = math.type
local TT = R.pure("tomltext")
local T = {}

function T.parse(s, S)
  local B = {list = function() return list() end, push = function(l, v) l[#l + 1] = v end, len = function(l) return #l end, at = function(l, i) return l[i] end,
    map = rec, put = rset, has = function(m, k) return m.v[k] ~= nil end, get = function(m, k) return m.v[k] end,
    ismap = function(x) return type(x) == "table" and x.t == "rec" end, islist = function(x) return type(x) == "table" and x.t == "list" end,
    num = function(_, x) return x end, time = function(t) return t end,
    date = function(d)
      local v = N.parsedate(d, S)
      if not d:sub(11):match("[Zz+-]") then v.toml = d end
      return v end,
    bad = function(m, line) throw("Error while parsing TOML: "..m.." at line "..line) end}
  return (TT.parse(s, B))
end

-- a local time is a plain string in Nu, as in Nushell; a string that is exactly one is written back as the TOML time it came from
local function islocaltime(v) local h, m, s = v:match("^(%d%d):(%d%d):(%d%d)$")
  if not h then h, m, s = v:match("^(%d%d):(%d%d):(%d%d)%.%d+$") end
  return h ~= nil and tonumber(h) < 24 and tonumber(m) < 60 and tonumber(s) < 60 end
local A = {
  kind = function(v) if type(v) == "string" then return islocaltime(v) and "scalar" or "string" end
    if type(v) == "table" then if v.t == "rec" then return "map" elseif v.t == "list" then return "list" end end return "scalar" end,
  keys = function(m) return m.k end, get = function(m, k) return m.v[k] end, len = function(l) return #l end, at = function(l, i) return l[i] end,
  typeof = function(v) return N.typeof(v) end, fail = function(m) throw("to toml: " .. m) end,
  scalar = function(v)
    if v == NULL or v == nil then return '"<Nothing>"' end
    local ty = type(v)
    if ty == "boolean" then return tostring(v) end
    if ty == "string" then return v end
    if mtype(v) == "integer" then return tostring(v) end
    if mtype(v) == "float" then
      if v ~= v then return "nan" elseif v == math.huge then return "inf" elseif v == -math.huge then return "-inf" end
      if v == math.floor(v) and math.abs(v) < 1e300 then return string.format("%.0f", v)..".0" end
      return N.to_str(v)
    end
    if v.t == "date" then
      if v.toml then return v.toml end
      local secs, frac = v.s, v.ns or 0
      local wall = secs + (v.off or 0)
      local year = string.format("%04d", os.date("!*t", wall).year)
      return year..os.date("!-%m-%dT%H:%M:%S", wall)..(frac == 0 and ".0" or string.format(".%09d", frac):gsub("0+$", ""))..N.fmtoff(v.off, true)
    end
    if v.t == "dur" or v.t == "fs" then return tostring(v.n) end
    throw("to toml: cannot write "..N.typeof(v)) end}
function T.write(r) return TT.write(r, A) end
return T
