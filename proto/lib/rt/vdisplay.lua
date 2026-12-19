-- SPDX-License-Identifier: MIT
-- rt/vdisplay.lua: nu column order, terminal output and formatting. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, NULL, throw, fail, list, rec = H.N, H.NULL, H.throw, H.fail, H.list, H.rec
local rset, concat, C, def, isrec, islist = H.rset, H.concat, H.C, H.def, H.isrec, H.islist
local val, topath, mapover = H.val, H.topath, H.mapover
local mapconvert = R.need("vconvert").mapconvert

def("move", {ins="any", rest="cellpath", flags={after={val="cellpath"}, before={val="cellpath"}, first={}, last={}}, out="any"}, function(S, inp, a, f)
  local v = val(inp)
  local cols = {}
  for _, p in ipairs(a) do
    local pp = topath(p)
    cols[#cols + 1] = tostring(pp[1].k)
  end
  local function mv(r)
    if not isrec(r) then
      throw("move: expected a record or table")
    end
    local moving, rest = {}, {}
    for _, c in ipairs(cols) do
      moving[c] = true
      if r.v[c] == nil then
        fail("nu::shell::error", "Cannot move columns", "column does not exist")
      end
    end
    for _, k in ipairs(r.k) do
      if not moving[k] then
        rest[#rest + 1] = k
      end
    end
    local order = {}
    if f.first then
      for _, c in ipairs(cols) do
        order[#order + 1] = c
      end
      for _, k in ipairs(rest) do
        order[#order + 1] = k
      end
    elseif f.last then
      for _, k in ipairs(rest) do
        order[#order + 1] = k
      end
      for _, c in ipairs(cols) do
        order[#order + 1] = c
      end
    else
      local anchor = f.after or f.before
      if anchor == nil then
        throw("move: needs --after, --before, --first or --last")
      end
      anchor = tostring(topath(anchor)[1].k)
      local found = false
      for _, k in ipairs(rest) do
        if k == anchor then
          found = true
          if f.before then
            for _, c in ipairs(cols) do
              order[#order + 1] = c
            end
          end
          order[#order + 1] = k
          if f.after then
            for _, c in ipairs(cols) do
              order[#order + 1] = c
            end
          end
        else
          order[#order + 1] = k
        end
      end
      if not found then
        fail("nu::shell::error", "Cannot move columns", "column does not exist")
      end
    end
    local o = rec()
    for _, k in ipairs(order) do
      rset(o, k, r.v[k])
    end
    return o
  end
  if islist(v) then
    local o = list()
    for i = 1, #v do
      o[i] = mv(v[i])
    end
    return o
  end
  return mv(v)
end)
-- ansi: the named SGR colours and attributes, and a few terminal controls
local ANSI_COL = {black=30, red=31, green=32, yellow=33, blue=34, purple=35, magenta=35, cyan=36, white=37, default=39, dark_gray=90, light_gray=97}
local ANSI_MOD = {bold=1, dimmed=2, italic=3, underline=4, reverse=7}
local ANSI_ATTR = {attr_normal=0, attr_bold=1, attr_dimmed=2, attr_italic=3, attr_underline=4, attr_blink=5, attr_blink_fast=6, attr_reverse=7,
  attr_hidden=8, attr_strike=9, attr_double_underline=21, reset=0, reset_bold=22, reset_dimmed=22, reset_italic=23, reset_underline=24,
  reset_blink=25, reset_reverse=27, reset_hidden=28, reset_strike=29}
local ANSI_SHORT = {g="green", gb="green_bold", r="red", rb="red_bold", u="blue", ub="blue_bold", y="yellow", yb="yellow_bold", c="cyan", cb="cyan_bold",
  p="purple", pb="purple_bold", w="white", wb="white_bold", k="black", rst="reset", bo="attr_bold", n="attr_normal"}
local ANSI_CTL = {clear_screen="\27[J", clear_entire_screen="\27[2J", cls="\27[2J", erase_line="\27[K", erase_entire_line="\27[2K",
  cursor_off="\27[?25l", cursor_on="\27[?25h", cursor_home="\27[H", home="\27[H", escape="\27", esc="\27", csi="\27[", escape_left="\27[", osc="\27]", escape_right="\27]"}
local function ansicode(name)
  name = ANSI_SHORT[name] or name
  if ANSI_ATTR[name] then
    return "\27["..ANSI_ATTR[name].."m"
  end
  if ANSI_CTL[name] then
    return ANSI_CTL[name]
  end
  local bg = name:match("^bg_(.*)$")
  local base, mod = (bg or name), nil
  if not bg then
    local b, m = name:match("^(.-)_(%a+)$")
    if b and ANSI_MOD[m] then
      base, mod = b, m
    end
  end
  local code = ANSI_COL[base]
  if not code then
    local l = base:match("^light_(%a+)$")
    if l and ANSI_COL[l] and ANSI_COL[l] < 38 then
      code = ANSI_COL[l] + 60
    end
  end
  if not code then
    return nil
  end
  if bg then
    return "\27["..(code + 10).."m"
  end
  if mod then
    return "\27["..ANSI_MOD[mod]..";"..code.."m"
  end
  return "\27["..code.."m"
end
def("ansi", {ins="none", pos={"any"}, flags={escape={short="e"}, osc={short="o"}}, out="value"}, function(S, inp, a, f)
  local x = a[1]
  if f.escape then
    return "\27["..N.to_str(x)
  end
  if f.osc then
    return "\27]"..N.to_str(x)
  end
  if isrec(x) then
    throw("unsupported: ansi with a record")
  end
  local name = N.to_str(x)
  local c = ansicode(name)
  if not c then
    throw("unsupported: ansi "..name)
  end
  return c
end)
-- the escapes ansi strip takes out: OSC (ended by BEL or ESC \\, or the text's end), DCS/SOS/PM/APC (ended by ESC \\),
-- CSI (parameters, intermediates, a final byte) and ESC with intermediates and a final byte (ESC ( B, ESC 7)
local function stripansi(x)
  if not x:find("\27", 1, true) then
    return x
  end
  local o, i, n = {}, 1, #x
  while i <= n do
    local e = x:find("\27", i, true)
    if not e then
      o[#o + 1] = x:sub(i)
      break
    end
    o[#o + 1] = x:sub(i, e - 1)
    local c = x:sub(e + 1, e + 1)
    if c == "]" or c == "P" or c == "X" or c == "^" or c == "_" then
      local j = e + 2
      while j <= n do
        local b = x:byte(j)
        if b == 7 and c == "]" then
          j = j + 1
          break
        end
        if b == 27 and x:sub(j + 1, j + 1) == "\\" then
          j = j + 2
          break
        end
        j = j + 1
      end
      i = j
    elseif c == "[" then
      local _, z = x:find("^[0-?]*[ -/]*[@-~]", e + 2)
      i = z and z + 1 or n + 1
    else
      local _, z = x:find("^[ -/]*[0-~]", e + 1)
      i = z and z + 1 or e + 1
    end
  end
  return concat(o)
end
def("ansi strip", {ins="stream", out="value"}, function(S, inp)
  return mapover(inp, function(x)
    if type(x) ~= "string" then
      return x
    end
    return stripansi(x)
  end)
end)
def("format pattern", {ins="value", pos={"any"}, out="value"}, function(S, inp, a)
  local pat = N.to_str(a[1])
  return mapover(inp, function(r)
    if not isrec(r) then
      throw("format pattern: expected a record or table, got "..N.typeof(r))
    end
    -- {{ and }} are braces; {path} is a column (a.b goes in); a brace left alone is nu's delimiter_error
    local o, i, n = {}, 1, #pat
    while i <= n do
      local j = pat:find("[{}]", i)
      if not j then
        o[#o + 1] = pat:sub(i)
        break
      end
      o[#o + 1] = pat:sub(i, j - 1)
      local c = pat:sub(j, j)
      if pat:sub(j + 1, j + 1) == c then
        o[#o + 1] = c
        i = j + 2
      elseif c == "}" then
        fail("nu::shell::delimiter_error", "Delimiter error", "there are unmatched curly braces")
      else
        local e = pat:find("}", j + 1, true)
        if not e then
          fail("nu::shell::delimiter_error", "Delimiter error", "there are unmatched curly braces")
        end
        local k = pat:sub(j + 1, e - 1)
        local p = {}
        for part in (k.."."):gmatch("([^.]*)%.") do
          p[#p + 1] = {k=part:match("^%d+$") and math.tointeger(tonumber(part)) or part}
        end
        o[#o + 1] = N.to_str(N.getp(r, p))
        i = e + 1
      end
    end
    return concat(o)
  end)
end)
def("hide-env", {ins="none", rest="any", flags={["ignore-errors"]={short="i"}}, out="none"}, function(S, inp, a, f)
  for _, x in ipairs(a) do
    local k = N.to_str(x)
    if S.vars[k] and (S.vars[k].x or S.vars[k].e) then
      N.envdel(S, k)
    elseif not f["ignore-errors"] then
      fail("nu::shell::env_variable_not_found", "Environment variable '"..k.."' not found", "environment variable not found")
    end
  end
  return NULL
end)
def("decode utf8", {ins="value", out="value"}, function(S, inp)
  local v = val(inp)
  if type(v) == "table" and v.t == "bin" then
    return N.utf8lossy(v.s)
  end
  return v
end)
for name, c in pairs(C) do
  if (name:match("^into ") and name ~= "into record") or (name:match("^str ") and #c.pos == 0 and not c.rest) then
    local orig = c.fn
    c.rest = "cellpath"
    c.cellupdate = true
    c.fn = function(S, inp, a, f, o)
      if #a == 0 then
        return orig(S, inp, a, f, o)
      end
      local function update(r)
        for _, p in ipairs(a) do
          r = N.setp(r, topath(p), "update", function(old)
            return orig(S, old, {}, f, o)
          end)
        end
        return r
      end
      return mapconvert(S, inp, update)
    end
  end
end
def("describe-type", {ins="any", out="value"}, function(S, inp)
  return N.describe(val(inp))
end)
C["describe-type"] = nil
-- to md: a table (a list of records, or one record) as a Markdown table, a list or a scalar as list items.
-- Cells escape \ and | and turn newlines into <br>; --pretty pads each column to its widest cell in bytes (at least 3).
def("to md", {ins="any", flags={
    pretty={short="p"},
    list={short="l", val="any"},
    ["per-element"]={short="e"},
    center={short="c", val="any"},
    ["escape-md"]={short="m"},
    ["escape-html"]={short="t"},
    ["escape-all"]={short="a"}
  }, out="value"}, function(S, inp, a, f)
  for _, k in ipairs{"per-element", "center", "escape-md", "escape-html", "escape-all"} do
    if f[k] then
      throw("unsupported: to md --"..k)
    end
  end
  local v = val(inp)
  if type(v) == "table" and v.t == "range" then
    v = N.collect(v)
  end
  local function cell(x)
    if x == nil or N.isnull(x) then
      return ""
    end
    if N.typeof(x) == "datetime" then
      throw("unsupported: to md of a date (nu writes it humanized)")
    end
    return (N.to_str(x):gsub("[\\|]", "\\%0"):gsub("\n", "<br>"))
  end
  if N.isnull(v) then
    return ""
  end
  if not islist(v) then
    v = {v}
  end
  if #v == 0 then
    return ""
  end
  local nrec = 0
  for i = 1, #v do
    if isrec(v[i]) then
      nrec = nrec + 1
    elseif islist(v[i]) then
      throw("unsupported: to md of nested lists")
    end
  end
  if nrec == 0 then
    local style = f.list ~= nil and f.list ~= NULL and N.to_str(val(f.list)) or "unordered"
    local o = {}
    for i = 1, #v do
      if N.typeof(v[i]) == "datetime" then
        throw("unsupported: to md of a date (nu writes it humanized)")
      end
      local s = N.to_str(v[i])
      if style == "ordered" then
        o[i] = i..". "..s
      elseif style == "unordered" then
        o[i] = "* "..s
      elseif style == "none" then
        o[i] = s
      else
        throw("unsupported: to md --list "..style)
      end
    end
    return concat(o, "\n")
  end
  if nrec < #v then
    throw("unsupported: to md of a list mixing records and other values")
  end
  local cols, seen = {}, {}
  for i = 1, #v do
    for _, k in ipairs(v[i].k) do
      if not seen[k] then
        seen[k] = true
        cols[#cols + 1] = k
      end
    end
  end
  if #cols == 0 then
    return ""
  end
  local rows = {{}}
  for j, k in ipairs(cols) do
    rows[1][j] = cell(k)
  end
  for i = 1, #v do
    local r = {}
    for j, k in ipairs(cols) do
      r[j] = cell(v[i].v[k])
    end
    rows[i + 1] = r
  end
  local w = {}
  for j = 1, #cols do
    w[j] = 3
    if f.pretty then
      for i = 1, #rows do
        if #rows[i][j] > w[j] then
          w[j] = #rows[i][j]
        end
      end
    end
  end
  local function line(r)
    local o = {}
    for j = 1, #cols do
      o[j] = f.pretty and r[j]..(" "):rep(w[j] - #r[j]) or r[j]
    end
    return "| "..concat(o, " | ").." |"
  end
  local o = {line(rows[1])}
  local d = {}
  for j = 1, #cols do
    d[j] = ("-"):rep(w[j])
  end
  o[2] = "| "..concat(d, " | ").." |"
  for i = 2, #rows do
    o[#o + 1] = line(rows[i])
  end
  return concat(o, "\n")
end)

return C
