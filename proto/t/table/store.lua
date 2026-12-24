-- SPDX-License-Identifier: MIT
-- t/table/store.lua: the store test set, part 1: every line of nu-cases.txt run on the store (lib/pure/tstore.lua and
-- the modules over it) and compared with what nu 0.117 printed for it (nu-expected.txt, made by regen.sh). A small
-- reader of the nu pipeline maps each command to the store's operation: table operations (join, sort-by, uniq,
-- where, group-by of a column, first, skip, reverse, rename, select of columns, from/to csv/tsv, table) run on Tables;
-- cell-path operations (select of paths, reject, update, upsert, insert, flatten, transpose) on canonical values through
-- tableops' canonical adapter. Run as dsh --dialect lua store.lua. One "ok NAME" or "BAD NAME: why" a case, NAME the
-- case's line number. A case where nu fails passes when the store fails too (error wording is the adapters'). MIT
local here = debug.getinfo(1, "S").source:match("^[@=](.*)/[^/]*$") or "."
local N = dofile(here .. "/nuon.lua")
local T = R.pure("tstore").all(R.pure)
local S, P, O, C, F = T.store, T.stream, T.ops, T.codec, T.fmt
local A = O.CANON

local function isrecs(v)
  if type(v) ~= "table" or v.t ~= "list" then
    return false
  end
  for i = 1, v.n do
    if not P.isrec(v[i]) then
      return false
    end
  end
  return true
end
local function totable(v)
  if S.istable(v) then return v end
  if P.isstream(v) then return P.collect(v) end
  if isrecs(v) then return P.fromrecords(v) end
  error("not a table: " .. O.nuon(v))
end
-- back to canonical values (a Table's rows as records; groups as a record of tables)
local function canon(v)
  if S.istable(v) or P.isstream(v) then return P.torecords(v) end
  if type(v) == "table" and v.t == "rec" then
    local o = {t = "rec", k = {}, v = {}}
    for i, k in ipairs(v.k) do
      o.k[i] = k o.v[k] = canon(v.v[k])
    end
    return o
  end
  return v
end
local function path(s)
  local p = {}
  for el in s:gmatch("[^.]+") do
    local opt = el:sub(-1) == "?" if opt then el = el:sub(1, -2) end
    p[#p + 1] = {k = math.tointeger(tonumber(el)) or el, opt = opt}
  end
  return p
end
local CL = {
  ["{|r| $r.a * 10}"] = function(row) return (A.get(row, "a")) * 10 end,
  ["{|r| $r.a + 1}"] = function(row) return (A.get(row, "a")) + 1 end,
  ["{|i| {a: $i}}"] = function(i) return {t = "rec", k = {"a"}, v = {a = i}} end,
}
local function lit(s) if s:sub(1, 2) == "{|" then return assert(CL[s], "no closure " .. s) end return (N.parse(s)) end
local function flags(args)
  local f, rest = {}, {}
  for _, a in ipairs(args) do if a:match("^%-%-?%a") and not tonumber(a) then f[a:gsub("^%-+", "")] = true else rest[#rest + 1] = a end end
  return f, rest
end
local function simple(names) for _, n in ipairs(names) do if n:find("[.?]") or tonumber(n) then return false end end return true end
local function icmp(a, b, ty) if type(a) == "string" and type(b) == "string" then a, b = a:lower(), b:lower() end return O.cmp(a, b, ty) end
local OPS = {[">"] = function(a, b) return a > b end, ["<"] = function(a, b) return a < b end, [">="] = function(a, b) return a >= b end,
  ["<="] = function(a, b) return a <= b end, ["=="] = function(a, b) return a == b end, ["!="] = function(a, b) return a ~= b end}

local CMD = {}
function CMD.select(v, args)
  local f, a = flags(args)
  if not f.o and simple(a) and (S.istable(v) or isrecs(v)) then return O.select(totable(v), a) end
  local ps = {} for i, s in ipairs(a) do ps[i] = path(s) if f.o then for _, e in ipairs(ps[i]) do e.opt = true end end end
  return O.C.select(canon(v), ps)
end
function CMD.reject(v, args) local ps = {} for i, s in ipairs(args) do ps[i] = path(s) end return O.C.reject(canon(v), ps) end
local function setter(mode) return function(v, args) return O.C.update(canon(v), path(args[1]), mode, lit(args[2])) end end
CMD.update, CMD.upsert, CMD.insert = setter("update"), setter("upsert"), setter("insert")
function CMD.flatten(v, args)
  local f, a = flags(args)
  if #a > 0 then return O.C.explode(canon(v), a) end
  return O.C.flatten(canon(v))
end
function CMD.transpose(v, args) return O.C.transpose(canon(v), #args > 0 and args or nil) end
function CMD.groupby(v, args)
  if simple(args) and (S.istable(v) or isrecs(v)) then
    local keys, groups = O.group(totable(v), args[1], {dropnull = true})
    local r = {t = "rec", k = keys, v = groups}
    return r
  end
  return O.C.groupby(canon(v), path(args[1]))
end
CMD["group-by"] = CMD.groupby
function CMD.join(v, args)
  local f, a = flags(args)
  local how = f.left and "left" or f.right and "right" or f.outer and "outer" or "inner"
  local st = O.join(totable(v), totable(lit(a[1])), a[2], a[3], how, {order = "nu", nulls = true, clash = "suffix"})
  return P.collect(st)
end
function CMD.sortby(v, args)
  local f, a = flags(args)
  local keys = {} for i, c in ipairs(a) do keys[i] = {c} end
  return O.sort(totable(v), keys, {reverse = f.r or f.reverse, cmp = f.i and icmp or nil})
end
CMD["sort-by"] = CMD.sortby
function CMD.sort(v)
  local idx = {} for i = 1, v.n do idx[i] = i end
  table.sort(idx, function(a, b) local c = O.cmp(v[a], v[b]) if c ~= 0 then return c < 0 end return a < b end)
  local o = {t = "list", n = v.n} for i = 1, v.n do o[i] = v[idx[i]] end return o
end
function CMD.uniq(v) return O.distinct(totable(v)) end
function CMD.where(v, args)
  local t = totable(v)
  local j, op, x = O.colof(t.schema, args[1]), OPS[args[2]], lit(args[3])
  return O.filter(t, function(c, i) local y = c[i][j] return type(y) == type(x) and op(y, x) end)
end
function CMD.reverse(v) return O.reversed(totable(v)) end
function CMD.first(v, args) return O.take(totable(v), tonumber(args[1] or 1)) end
function CMD.skip(v, args) return O.drop(totable(v), tonumber(args[1] or 1)) end
function CMD.rename(v, args)
  local t = totable(v) local pr = {}
  for i, n in ipairs(args) do pr[#pr + 1] = t.schema.cols[i] pr[#pr + 1] = n end
  return O.rename(t, pr)
end
function CMD.each(v, args) local f = lit(args[1]) local o = {t = "list", n = v.n} for i = 1, v.n do o[i] = f(v[i]) end return o end
function CMD.from(v, args) return C.fromtext(args[1], v, {infer = true}) end
function CMD.to(v, args)
  if args[1] == "nuon" then return {text = O.nuon(canon(v))} end
  return {text = (C.text(args[1], totable(v)):gsub("\n$", ""))}
end
function CMD.table(v, args)
  local f, a = flags(args)
  local opts = {}
  if f.i and a[1] == "false" then opts.index = false end
  return {text = (F.render(v, opts))}
end

local function run(line)
  local parts = N.split(line, "|")
  local v = N.parse(parts[1])
  for i = 2, #parts do
    local w = N.split(parts[i], " ")
    local name = table.remove(w, 1)
    local f = CMD[name] or error("no command " .. name)
    v = f(v, w)
  end
  return v
end

-- the expected outputs: case line -> text (an error: false, and the first "x" line of nu's report)
local want, order = {}, {}
do
  local cur
  for l in io.lines(here .. "/nu-expected.txt") do
    local c = l:match("^== (.*)$")
    if c then cur = {lines = {}} want[c] = cur order[#order + 1] = c
    else cur.lines[#cur.lines + 1] = l end
  end
  for _, c in ipairs(order) do
    local w = want[c]
    if w.lines[1] and w.lines[1]:match("^Error:") then
      w.err = true
      for _, l in ipairs(w.lines) do local m = l:match("^%s+x (.*)$") if m then w.msg = m break end end
    else
      while #w.lines > 0 and w.lines[#w.lines] == "" do w.lines[#w.lines] = nil end
      w.text = table.concat(w.lines, "\n")
    end
  end
end

local n, bad, wording = 0, 0, 0
for _, c in ipairs(order) do
  n = n + 1
  local w = want[c]
  local ok, r = pcall(run, c)
  local name = tostring(n)
  if w.err then
    if ok then
      bad = bad + 1 print("BAD " .. name .. ": nu fails ('" .. tostring(w.msg) .. "'), the store gave "
          .. (type(r) == "table" and r.text or O.nuon(canon(r))) .. "   " .. c)
    else
      local m = S.errmsg(r)
      if m == w.msg then wording = wording + 1 end
      print("ok " .. name)
    end
  elseif not ok then bad = bad + 1 print("BAD " .. name .. ": " .. tostring(S.errmsg(r)) .. "   " .. c)
  else
    local got = type(r) == "table" and r.text or ("(no text) " .. O.nuon(canon(r)))
    if got == w.text then print("ok " .. name)
    else bad = bad + 1 print("BAD " .. name .. ": " .. c .. "\n-- want\n" .. w.text .. "\n-- got\n" .. got) end
  end
end
-- a date in a table: nu rounds the difference to the nearest second. What nu 0.117 printed for differences 600 and 400 ms
-- below each step's first whole second (table, 2026: past, and "in ..." for the same in the future), then for exact halves
-- its rule, half a second away from 0; past 2^63 ns the rest of a second is dropped
local EDGES = {
  {11, "now", "11 seconds"}, {46, "45 seconds", "a minute"}, {91, "a minute", "2 minutes"},
  {300, "4 minutes", "5 minutes"}, {2701, "45 minutes", "an hour"}, {5401, "an hour", "2 hours"},
  {79201, "22 hours", "a day"}, {129601, "a day", "2 days"}, {561601, "6 days", "a week"},
  {907201, "a week", "2 weeks"}, {2505601, "4 weeks", "a month"}, {3888001, "a month", "2 months"},
  {29808001, "11 months", "a year"}, {47260801, "a year", "2 years"},
}
local function shown(ms, nowns) -- of a date ms milliseconds after now
  local at = {now = 1700000000, nowns = nowns}
  local ns = at.nowns + ms % 1000 * 1000000
  return (F.cell({t = "date", s = at.now + ms // 1000 + ns // 1000000000, ns = ns % 1000000000}, nil, at))
end
local function edges(name, below, above)
  local wrong = {}
  for _, e in ipairs(EDGES) do
    for _, nowns in ipairs {0, 1000000, 499999999, 500000000, 999999999} do -- (wherever in its second the clock is)
      for _, c in ipairs {{below, e[2]}, {above, e[3]}} do
        local ms, past, future = e[1] * 1000 + c[1], c[2] .. " ago", "in " .. c[2]
        if c[2] == "now" then past, future = "now", "now" end
        local p, f = shown(-ms, nowns), shown(ms, nowns)
        if p ~= past or f ~= future then wrong[#wrong + 1] = ms .. " ms: " .. p .. ", " .. f end
      end
    end
  end
  if #wrong == 0 then print("ok " .. name)
  else bad = bad + 1 print("BAD " .. name .. ": " .. table.concat(wrong, "; ")) end
end
edges("relative-times", -600, -400)
edges("relative-times-half", -501, -500)
-- (292 and 293 years of 365 days, less 400 ms: 2^63 ns are between the two)
local far = {}
for i, years in ipairs {292, 293} do
  far[i] = F.cell({t = "date", s = 0, ns = 0}, nil, {now = years * 31536000 - 1, nowns = 600000000})
end
if far[1] == "292 years ago" and far[2] == "292 years ago" then print("ok relative-times-far")
else bad = bad + 1 print("BAD relative-times-far: " .. far[1] .. ", " .. far[2]) end
print(string.format("store: %d cases, %d bad, %d of the failing ones with nu's wording", n, bad, wording))
