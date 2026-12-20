-- rt/zsh.lua - zsh script mode: the zsh dialect on the bash runtime (spec/17-zsh.md). SPDX-License-Identifier: MIT
-- Written from zsh's documentation (zshexpn, zshparam, zshoptions, zshbuiltins) and black-box comparison with
-- zsh 5.9. Generated zsh code reaches this module as R.bx.Z; its builtins are R.bx.ZB (looked up before bash's).
-- Values: a scalar is a string; an array a Lua list; an associative array a list of values with .keys
local R, vp = R, vp
local J = R.need("zsh_opts")
local ALL, B, BB, byte, char, concat, find = J.ALL, J.B, J.BB, J.byte, J.char, J.concat, J.find
local gsub, match, opt, optname, refuse, rep = J.gsub, J.match, J.opt, J.optname, J.refuse, J.rep
local restore, say, snapshot, sort = J.restore, J.say, J.snapshot, J.sort
local stickysame, stickyset, sub, tointeger = J.stickysame, J.stickyset, J.sub, J.tointeger
local X, Z = J.X, J.Z

-- values ------------------------------------------------------------------------------------------------------
local function ksh(S) return opt(S, "ksharrays") end
-- an indexed array's elements, dense (a gap is an empty element, as zsh has no gaps)
local function dense(a)
  local m = X.amax(a)
  local o = {}
  for i = 0, m do o[i + 1] = a[i] or "" end
  return o
end
local SPECIALA = {modules = true, commands = true, functions = true, aliases = true, parameters = true,
  builtins = true, options = true, galiases = true, saliases = true, reswords = true, dis_functions = true,
  termcap = false, terminfo = false, history = false, historywords = false, jobtexts = false, jobstates = false,
  widgets = false, keymaps = false}
-- the associative arrays of zsh/parameter: one key looked up
local function specialkey(S, n, k)
  if n == "commands" then
    if k == "" or find(k, "/", 1, true) then return nil end
    return R.which(S, k)
  elseif n == "functions" then return S.funcs[k] and (S.ftext and S.ftext[k] or "") or (S.zauto and S.zauto[k] and "builtin autoload -X") or nil
  elseif n == "aliases" then return S.aliases and S.aliases[k] or nil
  elseif n == "builtins" then return (BB[k] or R.builtin[k] or B[k]) and "defined" or nil
  elseif n == "parameters" then local v = Z.get(S, k) if v == nil then return nil end return Z.ptype(S, k, v)
  elseif n == "options" then local o = optname(k) if not o then return nil end return opt(S, o) and "on" or "off"
  elseif n == "reswords" then return nil
  elseif n == "modules" then return (S.zmods or {})[k] and "loaded" or nil
  end
  return nil
end
local function specialall(S, n)
  local keys = {}
  if n == "functions" then for k in pairs(S.funcs) do keys[#keys + 1] = k end
    -- (an autoloaded function not yet loaded is listed too)
    for k in pairs(S.zauto or {}) do if not S.funcs[k] then keys[#keys + 1] = k end end
  elseif n == "aliases" then for k in pairs(S.aliases or {}) do keys[#keys + 1] = k end
  elseif n == "options" then for k in pairs(ALL) do keys[#keys + 1] = k end
  elseif n == "modules" then for k in pairs(S.zmods or {}) do keys[#keys + 1] = k end
  elseif n == "parameters" then for k in pairs(S.vars) do keys[#keys + 1] = k end
  elseif n == "builtins" then for k in pairs(BB) do keys[#keys + 1] = k end for k in pairs(B) do keys[#keys + 1] = k end
  elseif n == "commands" then
    local seen = {}
    for d in ((R.get(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do
      local l = vp.readdir and vp.readdir(d ~= "" and d or ".")
      if l then for _, f in ipairs(l) do if not seen[f] then seen[f] = true keys[#keys + 1] = f end end end
    end
  end
  sort(keys)
  local vals = {} for i, k in ipairs(keys) do vals[i] = specialkey(S, n, k) or "" end
  vals.keys = keys
  return vals
end
-- the value of a name: nil (unset), a string, or a list (.keys: an associative array)
function Z.get(S, n)
  if n == "" then return nil end
  if n == "pipestatus" and not S.vars.pipestatus then n = "PIPESTATUS" end
  if n == "ZSH_SUBSHELL" and not S.vars.ZSH_SUBSHELL then return tostring(S.subdepth or 0) end
  if n == "@" or n == "*" or n == "argv" then return table.move(S.pos, 1, #S.pos, 1, {}) end
  if n == "#" then return tostring(#S.pos) end
  -- (the directory stack without $PWD, the most recent first)
  if n == "dirstack" and not S.vars.dirstack then local d, o = S.dirstack or {}, {} for k = #d, 1, -1 do o[#o + 1] = d[k] end return o end
  -- (how the code was reached: toplevel, then file for each source and shfunc for each function call; eval,
  -- cmdsubst and the other contexts zsh tells are not told)
  if (n == "ZSH_EVAL_CONTEXT" or n == "zsh_eval_context") and not S.vars[n] then
    local o = {"toplevel"}
    for _, f in ipairs(S.fstack or {}) do if f.fn then o[#o + 1] = "shfunc" elseif f.src then o[#o + 1] = "file" end end
    if n == "zsh_eval_context" then return o end
    return concat(o, ":")
  end
  if n == "0" then
    local s = S.fstack and S.fstack[#S.fstack]
    if S.zarg0 and S.zarg0[1] == (s or S) then return S.zarg0[2] end
    -- (FUNCTION_ARGZERO: a function's name, or the file being sourced)
    if s and opt(S, "functionargzero") then if s.fn then return s.name elseif s.src then return s.src end end
    return S.arg0 or "zsh"
  end
  if SPECIALA[n] ~= nil and not S.vars[n] then
    if SPECIALA[n] == false then refuse(S, "$" .. n) end
    return {special = n}
  end
  if n == "path" or n == "fpath" and not S.vars.fpath or n == "cdpath" or n == "manpath" then
    local up = n == "path" and "PATH" or n == "fpath" and "FPATH" or n == "cdpath" and "CDPATH" or "MANPATH"
    if not S.vars[n] or S.vars[n].tied then
      local v = R.get(S, up) if v == nil then return nil end
      local o = {} for d in (v .. ":"):gmatch("([^:]*):") do o[#o + 1] = d end if v == "" then o = {} end return o
    end
  end
  local r = X.rec(S, n)
  if r and not r.n then
    if r.a then return dense(r.a) end
    if r.A then local keys = X.aorder(r) local o = {keys = {}} for i, k in ipairs(keys) do o[i] = r.A[k] o.keys[i] = k end return o end
    if r.v ~= nil then return r.v end
    if r.decl then return nil end
  end
  if match(n, "^%d+$") then local i = tointeger(tonumber(n)) return S.pos[i] end
  local v = X.scalar(S, n)
  if v == nil and n ~= "" and (n == "?" or n == "$" or n == "!" or n == "-") then v = X.sv(S, n) end
  return v
end
function Z.ptype(S, n, v)
  local r = S.vars[n]
  local t
  if type(v) == "table" then t = v.keys and "association" or "array" else t = r and (r.i and "integer" or (r.F or r.E) and "float") or "scalar" end
  if r then
    local loc = false for _, fr in ipairs(S.frames or {}) do if fr[n] ~= nil then loc = true end end
    if loc then t = t .. "-local" end
    if r.lc then t = t .. "-lower" end
    if r.uc then t = t .. "-upper" end
    if r.ro then t = t .. "-readonly" end
    if r.x then t = t .. "-export" end
    if r.U then t = t .. "-unique" end
  end
  return t
end
local function ifs1(S) local f = X.scalar(S, "IFS") if f == nil then return " " end return R.ifs1(S, f) end

-- characters: UTF-8 sequences when the text is valid UTF-8, else bytes
local function chars(s)
  local o = {}
  if utf8.len(s) then for _, c in utf8.codes(s) do o[#o + 1] = utf8.char(c) end
  else for i = 1, #s do o[i] = sub(s, i, i) end end
  return o
end
local function arith(S, e)
  e = match(e, "^%s*(.-)%s*$")
  if match(e, "^%-?%d+$") then return tointeger(tonumber(e)) end
  local v = X.arith(S, e)
  return tointeger(v) or math.floor(tonumber(v) or 0)
end
-- one index of n items, 1-based (KSH_ARRAYS: 0-based); a negative one counts from the end; nil: none there
local function pos1(S, i, n)
  if ksh(S) and i >= 0 then i = i + 1 end
  if i < 0 then i = n + 1 + i end
  return i
end
-- the subscript flags of [(r)pat] and friends, and the rest of the text
local function subflags(s, S)
  local f, rest = match(s, "^%(([^()]+)%)(.*)$")
  -- (flags start with a letter: [(1+1)] is arithmetic)
  if f and not match(f, "^%a") then f = nil end
  -- (b:n:, n:n:, s:sep: and the rest change the search: refused rather than guessed)
  if f and find(f, "[^rRiIekKw]") then refuse(S, "subscript flag (" .. f .. ")") end
  if f then return f, rest end
  return nil, s
end
-- a pattern as zsh writes it, for the bash matcher (Z.pat)
local zpat
local function pmatch(S, p, s) return X.patmatch(S, p, s, true) end
-- subscript s of value v. Returns the value, and whether it is an array still ([@], ranges, flags on arrays)
local function subscript(S, v, s, name, F)
  local fl, rest = subflags(s, S)
  if type(v) == "table" and v.special then
    if s == "@" or s == "*" then return specialall(S, v.special), true end
    -- (with subscript flags the special array is searched as any associative array)
    local all = fl and specialall(S, v.special)
    if not (type(all) == "table" and all.keys) then return specialkey(S, v.special, s), false end
    v = all
  end
  if type(v) == "table" and v.keys then
    if s == "@" or s == "*" then return v, true end
    if fl then
      local p = zpat(S, rest)
      local o = {}
      -- (r R: values matching, their keys with (k); i I: keys matching)
      local kk = F and F.k
      for i, k in ipairs(v.keys) do
        local hitk = pmatch(S, p, k) local hitv = pmatch(S, p, v[i])
        local rv = kk and k or v[i]
        if find(fl, "r", 1, true) and hitv then if find(fl, "R", 1, true) then o[#o + 1] = rv else return rv, false end
        elseif find(fl, "R", 1, true) and hitv then o[#o + 1] = rv
        elseif find(fl, "i", 1, true) and hitk then return k, false
        elseif find(fl, "I", 1, true) and hitk then o[#o + 1] = k
        elseif find(fl, "k", 1, true) and pmatch(S, k, rest) then return v[i], false
        elseif find(fl, "K", 1, true) and pmatch(S, k, rest) then o[#o + 1] = v[i]
        elseif find(fl, "e", 1, true) and k == rest then return v[i], false end
      end
      if find(fl, "[rik]") and not find(fl, "[RIK]") then return nil, false end
      return o, true
    end
    for i, k in ipairs(v.keys) do if k == s then return v[i], false end end
    return nil, false
  end
  local isarr = type(v) == "table"
  local list = isarr and v or (v and chars(v) or {})
  if s == "@" or s == "*" then if isarr then return v, true end return v, false end
  -- (a range with a search flag on either end, [(r)b,-1]: each end the index it finds, (r) as (i), (R) as (I))
  local ra, rb
  if find(s, ",", 1, true) and find(s, "%([rRiI]+%)") then ra, rb = Z.flagrange(S, v, s) end
  if fl and not ra then
    -- (r) the first element matching, (R) the last, (i) its index, (I) the last index; (e) exact text
    local p = find(fl, "e", 1, true) and nil or zpat(S, rest)
    local function hit(x) if p then return pmatch(S, p, x) end return x == rest end
    local n = #list
    if find(fl, "w", 1, true) and not isarr then
      local ws = {} for w in (v or ""):gmatch("%S+") do ws[#ws + 1] = w end
      local i = pos1(S, arith(S, rest), #ws) return ws[i], false
    end
    if find(fl, "r", 1, true) then for i = 1, n do if hit(list[i]) then return list[i], false end end return nil, false end
    if find(fl, "R", 1, true) then for i = n, 1, -1 do if hit(list[i]) then return list[i], false end end return nil, false end
    if find(fl, "i", 1, true) then
      for i = 1, n do
        if hit(list[i]) then return tostring(ksh(S) and i - 1 or i), false end
      end
      return tostring(ksh(S) and n or n + 1), false
    end
    if find(fl, "I", 1, true) then for i = n, 1, -1 do if hit(list[i]) then return tostring(ksh(S) and i - 1 or i), false end end return "0", false end
    refuse(S, "subscript flag (" .. fl .. ")")
  end
  local a, b = match(s, "^(.-),(.*)$")
  local n = #list
  if ra then a, b = ra, rb end
  if a then
    local i, j = math.type(a) and a or arith(S, a), math.type(b) and b or arith(S, b)
    i = pos1(S, i, n) j = pos1(S, j, n)
    if i < 1 then i = 1 end
    if j > n then j = n end
    local o = {} for k = i, j do o[#o + 1] = list[k] end
    if isarr then return o, true end
    return concat(o), false
  end
  local i = arith(S, s)
  if i == 0 and not ksh(S) then
    if opt(S, "kshzerosubscript") then i = 1
    elseif isarr then return nil, false
    else return "", false end
  end
  i = pos1(S, i, n)
  if isarr then return list[i], false end
  return list[i] or "", false
end

-- [[ -v name[index] ]] tests the element, even when a failed search returns an index.
function Z.elementset(S, n, ix)
  local v = Z.get(S, n)
  if type(v) ~= "table" or ix == "" or find(ix, "][", 1, true) then return false end
  local x = subscript(S, v, ix, n)
  if type(x) == "table" then return #x > 0 end
  local flags = subflags(ix, S)
  if flags and find(flags, "[iI]") and not v.keys then
    local i = pos1(S, tonumber(x), #v)
    return i > 0 and i <= #v
  end
  return x ~= nil
end

-- an assignment's subscript with search flags, a[(r)b]=x, a[(r)b,-1]=(...): the indices they find, as text (nil: none)
function Z.flagix(S, n, ix)
  if type(ix) ~= "string" or not find(ix, "%([rRiI]+%)") then return nil end
  local r = S.vars[n]
  if r and (r.A or r.K) then return nil end
  local v = Z.get(S, n)
  if type(v) ~= "table" and type(v) ~= "string" then v = {} end
  local a, b = Z.flagrange(S, v, ix)
  if a then return a .. "," .. b end
  local f, rest = match(ix, "^%(([rRiI]+)%)(.*)$")
  if not f then return nil end
  f = gsub(gsub(f, "r", "i"), "R", "I")
  return subscript(S, v, "(" .. f .. ")" .. rest)
end
-- the two ends of a range whose ends may have search flags, as numbers; nil when s is no such range
local function topcomma(s)
  local d = 0
  for k = 1, #s do local c = sub(s, k, k)
    if c == "(" or c == "[" then d = d + 1 elseif (c == ")" or c == "]") and d > 0 then d = d - 1
    elseif c == "," and d == 0 then return sub(s, 1, k - 1), sub(s, k + 1) end
  end
end
function Z.flagrange(S, v, s)
  local a, b = topcomma(s)
  if not a or not (match(a, "^%([rRiI]+%)") or match(b, "^%([rRiI]+%)")) then return nil end
  local function ix(t)
    local f, rest = match(t, "^%(([rRiI]+)%)(.*)$")
    if not f then return arith(S, t) end
    f = gsub(gsub(f, "r", "i"), "R", "I")
    return tointeger(tonumber((subscript(S, v, "(" .. f .. ")" .. rest)))) or 0
  end
  return ix(a), ix(b)
end

-- upper (u) or lower (l) case in the locale, non-ASCII letters too; C: each word capitalized, the rest lower case
function Z.case(S, s, how)
  local ct = X.ctypename(S)
  if how ~= "C" then return vp.wcase(s, how, ct) end
  local o, inw = {}, false
  for _, c in ipairs(chars(s)) do
    local w = match(c, "^[%w\128-\255]") ~= nil
    o[#o + 1] = vp.wcase(c, w and not inw and "u" or "l", ct) inw = w
  end
  return concat(o)
end

-- modifiers: :h :t :r :e :a :A :l :u :q :Q :s/l/r/
-- (:h and :t look at the path without its trailing slashes; the slashes inside it stay)
local function dirname(s, n)
  local t = gsub(s, "/+$", "")
  if t == "" and s ~= "" then return "/" end
  s = t
  if n then
    -- Count the root once and keep the original separators between components.
    local root = match(s, "^/+")
    if root then
      if n == 1 then return root end
      n = n - 1
    end
    for stop in s:gmatch("[^/]+()") do
      n = n - 1
      if n == 0 then return sub(s, 1, stop - 1) end
    end
    return s
  end
  if not find(s, "/", 1, true) then return "." end
  local d = match(s, "^(.-)/+[^/]*$")
  if d == "" then return "/" end
  return d
end
local function basename(s, n)
  s = gsub(s, "/+$", "")
  if n then
    local i = #s
    for k = 1, n do
      if i == 0 then return s end
      while i > 0 and sub(s, i, i) ~= "/" do i = i - 1 end
      if k < n then while i > 0 and sub(s, i, i) == "/" do i = i - 1 end end
    end
    return sub(s, i + 1)
  end
  return match(s, "([^/]*)$")
end
local function absolute(S, s)
  if sub(s, 1, 1) ~= "/" then s = (S.cwd or vp.getcwd()) .. "/" .. s end
  local o = {}
  for p in s:gmatch("[^/]+") do if p == ".." then o[#o] = nil elseif p ~= "." then o[#o + 1] = p end end
  return "/" .. concat(o, "/")
end
local function unquote(s)
  local o, i = {}, 1
  while i <= #s do local c = sub(s, i, i)
    if c == "\\" then o[#o + 1] = sub(s, i + 1, i + 1) i = i + 2
    elseif c == "'" then local e = find(s, "'", i + 1, true) or #s + 1 o[#o + 1] = sub(s, i + 1, e - 1) i = e + 1
    elseif c == '"' then
      i = i + 1
      while i <= #s and sub(s, i, i) ~= '"' do
        local d = sub(s, i, i)
        if d == "\\" and find(sub(s, i + 1, i + 1), '[\\"$`]') then
          o[#o + 1] = sub(s, i + 1, i + 1)
          i = i + 2
        else
          o[#o + 1] = d
          i = i + 1
        end
      end
      i = i + 1
    elseif c == "$" and sub(s, i + 1, i + 1) == "'" then
      local e = i + 2
      while e <= #s and sub(s, e, e) ~= "'" do
        if sub(s, e, e) == "\\" then e = e + 1 end
        e = e + 1
      end
      o[#o + 1] = R.frontend("bash").ansidecode(sub(s, i + 2, e - 1))
      i = e + 1
    else o[#o + 1] = c i = i + 1 end end
  return concat(o)
end
-- $(( [#16] x )): the value in that base, 16#FF; [##16] leaves out the base and the #, FF
function X.zabase(S, s)
  local hh, b, rest = match(s, "^%s*%[(##?)(%d+)%](.*)$")
  b = tointeger(tonumber(b))
  if not b then refuse(S, "arithmetic output base " .. (match(s, "^%s*(%b[])") or "[#]")) end
  if b < 2 or b > 36 then say(S, "invalid base: " .. b) error({k = "abort", n = 1}, 0) end
  local v = X.arith(S, rest)
  if math.type(v) == "float" then v = X.aint(v) end
  local neg = v < 0
  if neg then v = -v end
  local o = {}
  repeat local d = v % b o[#o + 1] = sub("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ", d + 1, d + 1) v = v // b until v == 0
  local t = string.reverse(concat(o))
  if #hh == 1 and b ~= 10 then t = b .. "#" .. t end
  return (neg and "-" or "") .. t
end
-- backslash quoting as (q) and :q give it: a control character as $'\n' or $'\033', and so each byte beyond
-- ASCII unless the locale is a multibyte one and the text is UTF-8
local CTL = {["\n"] = "\\n", ["\t"] = "\\t", ["\r"] = "\\r", ["\a"] = "\\a", ["\b"] = "\\b", ["\f"] = "\\f", ["\v"] = "\\v"}
local function bsquote(s, S)
  local hi = find(s, "[\128-\255]") and not (X.mbcur() and utf8.len(s))
  local prefix = S and opt(S, "equals") and sub(s, 1, 1) == "=" and "\\" or ""
  return prefix .. (gsub(s, "[^!%w_%-%./,:@%%+=\128-\255]", function(c)
    local b = byte(c)
    if b < 32 or b == 127 then return "$'" .. (CTL[c] or string.format("\\%03o", b)) .. "'" end
    return "\\" .. c
  end):gsub("[\128-\255]", function(c) if hi then return string.format("$'\\%03o'", byte(c)) end end))
end
local function mod1(S, s, m)
  local c = m[1]
  if c == "h" then return dirname(s, m[2]) end
  if c == "t" then return basename(s, m[2]) end
  if c == "r" then local b = match(s, "^(.*)%.[^./]*$") return b or s end
  if c == "e" then return match(s, "%.([^./]*)$") or "" end
  if c == "a" then return absolute(S, s) end
  if c == "A" or c == "P" then local a = absolute(S, s) local r = vp.realpath and vp.realpath(a) return r or a end
  if c == "l" then return Z.case(S, s, "l") end
  if c == "u" then return Z.case(S, s, "u") end
  if c == "q" then return bsquote(s, S) end
  if c == "Q" then return unquote(s) end
  if c == "x" or c == "c" then refuse(S, ":" .. c .. " modifier") end
  -- (:& the last :s/l/r/ done, in this expansion or an earlier one; :g& everywhere)
  if c == "&" then local p = S.zlasts if not p then return s end return mod1(S, s, {"s", p[1], p[2], g = m.g}) end
  if c == "s" then
    local l, r = m[2], m[3] or ""
    S.zlasts = {l, r}
    if l == "" then return s end
    -- (a backslash quotes the next character on both sides; & in the replacement is the matched text)
    l = gsub(l, "\\(.)", "%1")
    local ro, i = {}, 1
    while i <= #r do local c = sub(r, i, i)
      if c == "\\" and i < #r then local d = sub(r, i + 1, i + 1) ro[#ro + 1] = d == "%" and "%%" or d i = i + 2
      elseif c == "&" then ro[#ro + 1] = "%0" i = i + 1
      else ro[#ro + 1] = c == "%" and "%%" or c i = i + 1 end
    end
    r = concat(ro)
    local lp = gsub(l, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    if m.g then return (gsub(s, lp, r)) end
    return (gsub(s, lp, r, 1))
  end
  return s
end
-- (:f before one: applied again until the value stops changing)
local function modf(S, x, m)
  if not m.f then return mod1(S, x, m) end
  for _ = 1, 10000 do local y = mod1(S, x, m) if y == x then break end x = y end
  return x
end
local function mods(S, v, ms)
  for _, m in ipairs(ms) do
    if type(v) == "table" then local o = {} for i, x in ipairs(v) do o[i] = modf(S, x, m) end v = o
    elseif v ~= nil then v = modf(S, v, m) end
  end
  return v
end

-- print's escapes (also the p flag's): \n \t \e \0NNN \xHH \uHHHH and friends; \c ends the output
local ESC = {n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v", e = "\27", E = "\27", ["\\"] = "\\"}
local function escapes(s, pr)
  if not find(s, "\\", 1, true) then return s, false end
  local o, i = {}, 1
  while i <= #s do
    local c = sub(s, i, i)
    if c ~= "\\" then local e = find(s, "\\", i, true) or #s + 1 o[#o + 1] = sub(s, i, e - 1) i = e
    else
      local d = sub(s, i + 1, i + 1)
      if ESC[d] then o[#o + 1] = ESC[d] i = i + 2
      elseif d == "c" then return concat(o), true
      elseif d == "0" then local h = match(s, "^[0-7]?[0-7]?[0-7]?", i + 2) o[#o + 1] = char(tonumber(h ~= "" and h or "0", 8) & 255) i = i + 2 + #h
      elseif match(d, "^[1-7]$") then local h = match(s, "^[0-7][0-7]?[0-7]?", i + 1) o[#o + 1] = char(tonumber(h, 8) & 255) i = i + 1 + #h
      elseif d == "x" then
        local h = match(s, "^%x%x?", i + 2)
        if h then
          o[#o + 1] = char(tonumber(h, 16))
          i = i + 2 + #h
        else
          o[#o + 1] = pr and "\0" or "\\x"
          i = i + 2
        end
      elseif d == "u" or d == "U" then
        local h = match(s, d == "u" and "^%x%x?%x?%x?" or "^%x%x?%x?%x?%x?%x?%x?%x?", i + 2)
        if h then
          o[#o + 1] = utf8.char(tonumber(h, 16))
          i = i + 2 + #h
        else
          o[#o + 1] = pr and "\0" or "\\" .. d
          i = i + 2
        end
      elseif d == "" then o[#o + 1] = "\\" i = i + 1
      -- (print drops the backslash of an escape it does not know)
      else o[#o + 1] = pr and d or "\\" .. d i = i + 2 end
    end
  end
  return concat(o), false
end
Z.escapes = escapes

-- quoting as (q), (qq), (qqq), (qqqq), (q-), (q+) give it
local function quote(s, lvl, S)
  if lvl == 1 then if s == "" then return "''" end return bsquote(s, S) end
  if lvl == 2 then return "'" .. gsub(s, "'", "'\\''") .. "'" end
  if lvl == 3 then return '"' .. gsub(s, '[\\"$`]', "\\%0") .. '"' end
  if lvl == 4 then local q = X.quote(s) if sub(q, 1, 2) == "$'" then return q end return "$'" .. gsub(gsub(s, "\\", "\\\\"), "'", "\\'") .. "'" end
  if lvl == "-" or lvl == "+" then if s ~= "" and not find(s, "[^%w_%-%./,:@%%+=]") then return s end return "'" .. gsub(s, "'", "'\\''") .. "'" end
  return s
end
-- (z): words as the shell would read them (quotes kept), separators as words of their own
-- ((Z:opts:): n a newline is a blank, not a ; word; c a comment is one word, C it is dropped)
local function zsplit(s, zo)
  zo = zo or ""
  local o, i, n = {}, 1, #s
  while i <= n do
    local c = sub(s, i, i)
    if c == "\n" and not find(zo, "n", 1, true) then o[#o + 1] = ";" i = i + 1
    elseif match(c, "%s") then i = i + 1
    elseif c == "#" and find(zo, "[cC]") then
      local e = find(s, "\n", i, true) or n + 1
      if find(zo, "c", 1, true) then o[#o + 1] = gsub(sub(s, i, e - 1), "%s+$", "") end
      i = e
    elseif find(";&|<>()", c, 1, true) then local op = match(s, "^[;&|<>]+", i) or c o[#o + 1] = op i = i + #op
    else
      local j = i
      while j <= n do local d = sub(s, j, j)
        if match(d, "%s") or find(";&|<>()", d, 1, true) then break end
        local nx = sub(s, j + 1, j + 1)
        if d == "\\" then j = j + 2
        -- ($(...), ${...} and `...` are one word with what is around them)
        elseif d == "$" and (nx == "(" or nx == "{") then
          local cl, dp, k = nx == "(" and ")" or "}", 0, j + 1
          while k <= n do
            local e = sub(s, k, k)
            if e == "\\" then k = k + 1 elseif e == nx then dp = dp + 1 elseif e == cl then dp = dp - 1 if dp == 0 then break end end
            k = k + 1
          end
          j = k + 1
        elseif d == "`" then j = (find(s, "`", j + 1, true) or n) + 1
        elseif d == "'" then j = (find(s, "'", j + 1, true) or n) + 1
        elseif d == '"' then local k = j + 1 while k <= n and sub(s, k, k) ~= '"' do if sub(s, k, k) == "\\" then k = k + 1 end k = k + 1 end j = k + 1
        else j = j + 1 end
      end
      o[#o + 1] = sub(s, i, j - 1) i = j
    end
  end
  return o
end
local function splitby(s, sep)
  local o = {}
  if sep == "" then return chars(s) end
  local i = 1
  while true do local a, b = find(s, sep, i, true)
    if not a then o[#o + 1] = sub(s, i) break end
    o[#o + 1] = sub(s, i, a - 1) i = b + 1 end
  return o
end
-- (after p: print's escapes, or $name alone for that variable's value as it is)
local function flagarg(S, f, p)
  local a = f[2] or ""
  if not p then return a end
  local n = match(a, "^%$([%a_][%w_]*)$")
  if n then local v = X.scalar(S, n) return v or "" end
  return (escapes(a))
end
-- (n): runs of digits anywhere in the words compare as numbers, a6 < a17 < a117
local function numsort(a, b, signed)
  local i, j = 1, 1
  while i <= #a and j <= #b do
    local neg = signed and match(a, "^%-%d", i) and match(b, "^%-%d", j)
    if neg then i, j = i + 1, j + 1 end
    local da, db = match(a, "^%d+", i), match(b, "^%d+", j)
    if da and db then
      local ta, tb = gsub(da, "^0+", ""), gsub(db, "^0+", "")
      if neg then ta, tb = tb, ta end
      if #ta ~= #tb then return #ta < #tb end
      if ta ~= tb then return ta < tb end
      i, j = i + #da, j + #db
    else
      local ca, cb = sub(a, i, i), sub(b, j, j)
      if ca ~= cb then return ca < cb end
      i, j = i + 1, j + 1
    end
  end
  if #a - i ~= #b - j then return #a - i < #b - j end
  return a < b
end

-- the word of ${x-word} and friends: its fragments as a value (a list when it is one)
local function flatten(fr, o)
  o = o or {}
  for _, f in ipairs(fr) do if f[1] == 6 then flatten(f[2], o) else o[#o + 1] = f end end
  return o
end
local function wordval(S, fr)
  fr = flatten(fr)
  if #fr == 1 and (fr[1][1] == 4 or fr[1][1] == 5) then return table.move(fr[1][2], 1, #fr[1][2], 1, {}) end
  local a = {}
  local listy = false
  for _, f in ipairs(fr) do if f[1] == 4 or f[1] == 5 then listy = true end end
  if listy then R.fields(S, a, fr) return a end
  return R.str(S, fr)
end
local function isnull(v, colon)
  if v == nil then return true end
  if not colon then return false end
  if type(v) == "table" then return #v == 0 end
  return v == ""
end
local function perel(v, f)
  if type(v) == "table" then
    local o = {}
    for i, x in ipairs(v) do o[i] = f(x) end
    return o
  end
  if v == nil then return nil end
  return f(v)
end

-- assignment from ${x=word}, ${(A)x=word}
local function assign(S, n, v, arr)
  if type(v) == "table" or arr then
    local l = type(v) == "table" and v or {v}
    X.setarr(S, n, false, function() return l end)
  else X.assign(S, n, nil, false, v) end
end

-- ${...}: the value, after flags, subscripts, operators and modifiers (q: in double quotes)
function Z.val(S, sp, q, inner)
  local F = {}
  local fl = sp.fl
  if fl then for _, f in ipairs(fl) do local c = f[1]
    if c == "q" then F.q = (F.q or 0) + 1
    elseif c == "-" or c == "+" then
      if F.q then F.q = c elseif c == "-" then F.signed, F.sort = true, true end
    elseif c == "o" or c == "O" or c == "i" or c == "n" or c == "a" then F[c] = true F.sort = true
    elseif c == "%" then refuse(S, "parameter flag (%), prompt expansion")
    elseif c == "Z" then
      F.Z = f[2] or ""
      if find(F.Z, "[^cCn]") then
        say(S, "error in flags for ${(Z)}")
        X.exitnow(S, 1, {err = true})
      end
      F.z = F.z or {"z"}
    elseif c == "_" or c == "X" or c == "V" or c == "D" or c == "B" or c == "E" or c == "N"
        or c == "I" or c == "b" or c == "m" or c == "*" or c == "!" or c == "#" or c == "w" or c == "W" or c == "g" then
      if c == "X" or c == "V" or c == "D" or c == "b" or c == "m" or c == "w" or c == "W" or c == "#" then
        F[c] = true
      else
        refuse(S, "parameter flag (" .. c .. ")")
      end
    elseif find("S@AfFkvjsplruUULCcQzPte0M", c, 1, true) then F[c] = f
    else refuse(S, "parameter flag (" .. c .. ")") end
  end end
  local v
  local name = sp.n
  if sp.inner then v = sp.inner(S)
  else v = Z.get(S, name) end
  -- (an unquoted nested $(cmd) is its output split at IFS, an array: ${$(md5sum f)[1]}; quoted it stays one string)
  if sp.csub and not q and type(v) == "string" then
    local w, ng = {}, S.opts.noglob
    S.opts.noglob = true
    local ok, e = pcall(R.fields, S, w, {{2, v}})
    S.opts.noglob = ng
    if not ok then error(e, 0) end
    v = w
  end
  local subs = sp.subs
  if F.P then
    -- (at the outer level the subscript comes first: ${(P)n[2]} is the parameter named by n's second character)
    if subs and not sp.inner then for _, f in ipairs(subs) do v = subscript(S, v, f(S), name, F) end subs = nil end
    if type(v) == "table" then
      if #v ~= 1 then
        say(S, "bad substitution")
        X.exitnow(S, 1, {err = true})
      end
      v = v[1]
    end
    if v ~= nil then
      local base, index = match(v, "^([%a_][%w_]*)(%b[])$")
      name = base or v
      v = Z.get(S, name)
      if index then v = subscript(S, v, sub(index, 2, -2), name, F) end
    end
  end
  if sp.plus then
    if not subs then return v ~= nil and "1" or "0" end
  end
  if v == nil and S.opts.nounset and not sp.op and not sp.plus and name and name ~= "" then
    say(S, name .. ": parameter not set") X.exitnow(S, 1, {err = true})
  end
  -- (KSH_ARRAYS: $a is its first element)
  local at = false
  -- (the positional parameters whole, $@ $* $argv or with [@]: an offset ${@:n} counts $0 as the 0th)
  local posall = not sp.inner and (name == "@" or name == "*" or name == "argv")
  if posall and subs then for _, f in ipairs(subs) do local s = f(S) if s ~= "@" and s ~= "*" then posall = false end end end
  if type(v) == "table" and not v.special and not subs and not sp.inner and ksh(S) and name and name ~= "@"
      and name ~= "*" and name ~= "argv" and not v.keys then
    v = v[1]
  end
  if subs then
    for _, f in ipairs(subs) do
      local s = f(S)
      local isa
      v, isa = subscript(S, v, s, name, F)
      at = isa and s == "@"
      if not isa and type(v) == "table" and not v.keys then end
    end
    if sp.plus then return v ~= nil and "1" or "0" end
  end
  if type(v) == "table" and v.special then v = specialall(S, v.special) end
  if F.t then return v == nil and "" or Z.ptype(S, name, v), false end
  -- (a nested ${(P)n} that names an associative array: the array itself, for the enclosing subscript)
  if inner and type(v) == "table" and v.keys and not sp.op and not sp.len and not sp.mods then
    local only = true for c in pairs(F) do if c ~= "P" then only = false end end
    if only then return v end
  end
  -- associative arrays: values, keys or both
  if type(v) == "table" and v.keys then
    local k = F.k local vv = F.v
    if k and vv then local o = {} for i, key in ipairs(v.keys) do o[#o + 1] = key o[#o + 1] = v[i] end v = o
    elseif k then v = table.move(v.keys, 1, #v.keys, 1, {})
    else local o = {} for i = 1, #v do o[i] = v[i] end v = o end
  end
  if name == "@" then at = true end
  if F["@"] then at = true end
  -- double quotes: an array becomes one word, unless (@) or [@] keep it
  -- (a nested substitution's words are joined by the enclosing level, not here)
  -- (an offset ${a[*]:1:2} takes elements first, then the words are joined)
  local function qjoin()
    if q and not inner and type(v) == "table" and not at and not sp.len then
      v = concat(v, F.j and flagarg(S, F.j, F.p) or F.F and "\n" or ifs1(S))
    end
  end
  if sp.op ~= "sub" then qjoin() end
  -- operators
  local op = sp.op
  if op == "-" then if isnull(v, sp.colon) then v = wordval(S, sp.w(S)) end
  elseif op == "+" then if isnull(v, sp.colon) then v = (type(v) == "table" or q) and {} or nil if q and not at then v = "" end else v = wordval(S, sp.w(S)) end
  elseif op == "=" then
    if (sp.colon == 2 and true) or isnull(v, sp.colon) then
      local w = wordval(S, sp.w(S))
      if F.A then if type(w) ~= "table" then w = {w} end assign(S, name, w, true) else if type(w) == "table" then w = concat(w, " ") end assign(S, name, w) end
      v = w
    end
  elseif op == "?" then
    if isnull(v, sp.colon) then
      local m = R.str(S, sp.w(S))
      say(S, (name or "") .. ": " .. (m ~= "" and m or "parameter null or not set"))
      X.exitnow(S, 1, {err = true})
    end
  elseif op == "#" or op == "##" or op == "%" or op == "%%" then
    local p = sp.w(S)
    if F.S then
      v = perel(v, function(x) return J.zrx.search(S, x, op, p, F.M) end)
    elseif J.zrx.has(p) then
      local zt = J.zrx.trim
      v = perel(v, function(x) local t, m = zt(S, x, op, p) if F.M then return m end return t end)
    elseif F.M then
      v = perel(v, function(x) local t = X.trim(S, x, op, p) if op == "#" or op == "##" then return sub(x, 1, #x - #t) end return sub(x, #t + 1) end)
    else v = perel(v, function(x) return X.trim(S, x, op, p) end) end
  elseif op == ":#" then
    local p = sp.w(S)
    local keep = F.M and true or false
    if type(v) == "table" then local o = {} for _, x in ipairs(v) do if pmatch(S, p, x) == keep then o[#o + 1] = x end end v = o
    elseif v ~= nil then if pmatch(S, p, v) ~= keep then v = "" end end
  elseif op == ":^" or op == ":^^" then
    -- (zip: one element of each in turn; :^^ repeats the shorter one)
    local other = Z.get(S, sp.w2n)
    if S.opts.nounset and (v == nil or other == nil) then
      say(S, (other == nil and sp.w2n or name) .. ": parameter not set")
      X.exitnow(S, 1, {err = true})
    end
    if type(other) ~= "table" then other = other and {other} or {} end
    local mine = type(v) == "table" and v or (v and {v} or {})
    local n = op == ":^" and math.min(#mine, #other) or math.max(#mine, #other)
    local o = {}
    for k = 1, n do
      if #mine > 0 then o[#o + 1] = mine[(k - 1) % #mine + 1] end
      if #other > 0 then o[#o + 1] = other[(k - 1) % #other + 1] end
    end
    v, at = o, true
  elseif op == ":|" or op == ":*" then
    local other = Z.get(S, sp.w2n) if type(other) ~= "table" then other = other and {other} or {} end
    local set = {} for _, x in ipairs(other) do set[x] = true end
    local keep = op == ":*"
    if type(v) == "table" then local o = {} for _, x in ipairs(v) do if (set[x] or false) == keep then o[#o + 1] = x end end v = o
    elseif v ~= nil then if (set[v] or false) ~= keep then v = "" end end
  elseif op and sub(op, 1, 1) == "/" then
    local p = sp.w(S)
    local bop = op == "/" and "/" or op
    -- (with (#b) or (#m) the replacement is made after each match, from $match or $MATCH)
    if F.S and not J.zrx.has(p) then
      local r = sp.w2 and sp.w2(S) or ""
      local function rf() return r end
      v = perel(v, function(x) return J.zrx.replace(S, x, bop, p, rf, true) end)
    elseif J.zrx.has(p) then
      local function rf() return sp.w2 and sp.w2(S) or "" end
      v = perel(v, function(x) return J.zrx.replace(S, x, bop, p, rf, F.S) end)
    else
      local r = sp.w2 and sp.w2(S) or ""
      r = gsub(r, "[\\&]", "\\%0")
      v = perel(v, function(x) return X.replace(S, x, bop, p, r) end)
    end
  elseif op == "sub" then
    local off = arith(S, sp.off(S))
    local length = sp.len2 and sp.len2(S)
    if length == "" then
      say(S, "missing length")
      X.exitnow(S, 1, {err = true})
    end
    local len = length and arith(S, length)
    local function cut(list, n)
      local i = off >= 0 and off + 1 or n + 1 + off
      if i < 1 then i = 1 end
      if len and len < 0 and n + len < i - 1 then
        say(S, "substring expression < 0")
        X.exitnow(S, 1, {err = true})
      end
      local j = len and (len >= 0 and i + len - 1 or n + len) or n
      j = math.min(j, n)
      local o = {} for k = i, j do o[#o + 1] = list[k] end return o
    end
    if type(v) == "table" and posall then v = table.move(v, 1, #v, 2, {Z.get(S, "0")}) end
    if type(v) == "table" then v = cut(v, #v) qjoin()
    elseif v ~= nil then local cs = chars(v) v = concat(cut(cs, #cs)) end
  end
  if sp.mods then v = mods(S, v, sp.mods) end
  -- length
  if sp.len then
    if type(v) == "table" then
      if F.c then local n = 0 for _, x in ipairs(v) do n = n + #chars(x) end v = tostring(n + #v - 1 > 0 and n + #v - 1 or n)
      else v = tostring(#v) end
    elseif F.w or F.W then
      -- (w): words, split at IFS (or the (s) separator); (W) counts the empty ones between separators too
      local x = v or "" local n = 0
      if F.s then n = 0 for _, y in ipairs(splitby(x, flagarg(S, F.s, F.p))) do if y ~= "" or F.W then n = n + 1 end end
      else local ifs = Z.get(S, "IFS") if type(ifs) ~= "string" then ifs = " \t\n\0" end
        local cls = "[^" .. gsub(ifs, "[%]%%%^%-]", "%%%0") .. "]+" for _ in x:gmatch(cls) do n = n + 1 end end
      v = tostring(n)
    else v = tostring(#chars(v or "")) end
  end
  -- joining, then splitting
  -- (#): each value evaluated arithmetically, the character with that code
  if F["#"] then v = perel(v, function(x) local c = math.tointeger(X.arith(S, x)) or 0 return c >= 0 and c < 0x110000 and utf8.char(c) or "" end) end
  if F.j and type(v) == "table" then v = concat(v, flagarg(S, F.j, F.p)) end
  if F.F and type(v) == "table" then v = concat(v, "\n") end
  local split = false
  -- (${=x} splits here too, before the case, ordering and padding flags: ${(o)=x} sorts the words; Z.pe is told)
  local presplit
  if sp.split and type(v) == "string" and not (F.s or F.f or F["0"] or F.z) then
    local ifs = X.scalar(S, "IFS") if ifs == nil then ifs = " \t\n" end
    if ifs ~= "" then
      local o = {} for w in v:gmatch("[^" .. gsub(ifs, "[%%%]%[%^%-]", "%%%0") .. "]+") do o[#o + 1] = w end v = o
      presplit = true
      if q and not at then at = "split" end
    end
  end
  if F.s or F.f or F["0"] or F.z then
    local function sp1(x)
      if F.f then return splitby(x, "\n") elseif F["0"] then return splitby(x, "\0") elseif F.z then return zsplit(x, F.Z) end
      return splitby(x, flagarg(S, F.s, F.p))
    end
    -- (an array is joined with the first IFS character first, unless (@) asks for each element: ${(s:,:)a} of (p,q r,s) is p, q r, s)
    if type(v) == "table" and not F["@"] then v = concat(v, ifs1(S)) end
    if type(v) == "table" then local o = {} for _, x in ipairs(v) do for _, y in ipairs(sp1(x)) do o[#o + 1] = y end end v = o
    elseif v ~= nil then v = sp1(v) end
    split = true
    -- Explicit separator splitting drops empty fields even in quotes unless (@) keeps them.
    if type(v) == "table" and (not q or not at and not F.z) then
      local o = {}
      for _, x in ipairs(v) do
        if x ~= "" then o[#o + 1] = x end
      end
      v = o
    end
    if q and not at then at = "split" end
  end
  -- case
  if F.U then v = perel(v, function(x) return Z.case(S, x, "u") end) elseif F.L then v = perel(v, function(x) return Z.case(S, x, "l") end)
  elseif F.C then v = perel(v, function(x) return Z.case(S, x, "C") end) end
  if F.e then v = perel(v, function(x) return X.wordexp(S, x) end) end
  if F.Q then v = perel(v, unquote) end
  if F.q then if v == nil then v = "" end v = perel(v, function(x) return quote(x, F.q, S) end) end
  -- (b): the characters special in patterns quoted with \; (D): $HOME at the start as ~; (V): control characters
  -- made visible, ^[ \t \n ^?
  if F.b then v = perel(v, function(x) return (gsub(x, "[%*%?%[%]%(%)|<>%^#~\\]", "\\%0")) end) end
  if F.D then
    local home = Z.get(S, "HOME")
    if type(home) == "string" and home ~= "" and home ~= "/" then
      v = perel(v, function(x)
        if x == home then return "~" end
        if sub(x, 1, #home + 1) == home .. "/" then return "~" .. sub(x, #home + 1) end
        return x
      end)
    end
  end
  if F.V then
    v = perel(v, function(x)
      return (gsub(x, "[%z\1-\31\127]", function(c)
        if c == "\t" then return "\\t" elseif c == "\n" then return "\\n" elseif c == "\127" then return "^?" end
        return "^" .. char(byte(c) + 64)
      end))
    end)
  end
  -- type
  if F.t then v = v == nil and "" or Z.ptype(S, name, v) end
  -- ordering and uniqueness
  if (F.sort or F.n) and type(v) == "table" then
    local o = table.move(v, 1, #v, 1, {})
    if F.a then if F.O then local r2 = {} for i = #o, 1, -1 do r2[#r2 + 1] = o[i] end o = r2 end
    else
      local lt = F.n and numsort or function(a, b) return a < b end
      if F.signed then lt = function(a, b) return numsort(a, b, true) end end
      if F.i then local l0 = lt lt = function(a, b) local la, lb = a:lower(), b:lower() if la == lb then return l0(a, b) end return l0(la, lb) end end
      if F.O then local l1 = lt sort(o, function(a, b) return l1(b, a) end) else sort(o, lt) end
    end
    v = o
  end
  if F.u and type(v) == "table" then local seen, o = {}, {} for _, x in ipairs(v) do if not seen[x] then seen[x] = true o[#o + 1] = x end end v = o end
  -- padding (an unset or empty value is padded too)
  if F.l or F.r then
    if v == nil then v = "" end
    local f = F.l or F.r
    -- (the width is arithmetic, after parameter expansion: (l:$1::0:))
    local wd = f[2] or "0"
    if find(wd, "$", 1, true) then wd = X.wordexp(S, wd, true) end
    local n = arith(S, wd)
    local fill1 = f[3] and escapes(f[3]) or " "
    if fill1 == "" then refuse(S, "padding with an empty fill string") end
    local fill2 = f[4] and escapes(f[4]) or ""
    v = perel(v, function(x)
      local cs = chars(x)
      if F.l then
        if #cs >= n then return concat(cs, "", #cs - n + 1, #cs) end
        local need = n - #cs
        local pre = sub(fill2, 1, need) need = need - #chars(pre)
        local pad = need > 0 and rep(fill1, need // #fill1 + 1) or ""
        return sub(pad, 1, need) .. pre .. x
      else
        if #cs >= n then return concat(cs, "", 1, n) end
        local need = n - #cs
        local post = sub(fill2, 1, need) need = need - #chars(post)
        local pad = need > 0 and rep(fill1, need // #fill1 + 1) or ""
        return x .. post .. sub(pad, 1, need)
      end
    end)
  end
  if q and type(v) == "table" and not at then v = concat(v, ifs1(S)) end
  -- (a nested ${=x} gives its words to the enclosing level: ${(u)${=x}})
  if inner and sp.split and type(v) == "string" then
    local o = {} for w in v:gmatch("[^ \t\n]+") do o[#o + 1] = w end v = o
  end
  return v, at, presplit
end

-- ${...} as fragments of a word
function Z.pe(S, sp, q)
  local v, at, presplit = Z.val(S, sp, q)
  if q then
    -- (an explicit ${=x} splits inside double quotes too: "a ${=x}b" is two words)
    if sp.split and v ~= nil and not presplit then
      local ifs = X.scalar(S, "IFS") if ifs == nil then ifs = " \t\n" end
      local cls = "[" .. gsub(ifs, "[%%%]%[%^%-]", "%%%0") .. "]+"
      local o = {}
      for _, x in ipairs(type(v) == "table" and v or {v}) do
        if ifs == "" then o[#o + 1] = x else for w in gsub(x, cls, "\0"):gmatch("[^%z]+") do o[#o + 1] = w end end
      end
      return {{4, o}}
    end
    if type(v) == "table" then return {{4, v}} end
    return {{3, v or ""}}
  end
  local split = sp.split if split == nil then split = opt(S, "shwordsplit") end
  if presplit then split = false end
  local glob = sp.glob if glob == nil then glob = opt(S, "globsubst") end
  -- (${^a}, RC_EXPAND_PARAM: the word is made once per element; Z.fields does it)
  local rc = sp.rc if rc == nil then rc = opt(S, "rcexpandparam") end
  if rc and type(v) == "table" and not split and not glob then
    local o = {} for _, x in ipairs(v) do if x ~= "" then o[#o + 1] = x end end
    return {{4, o, rc = true}}
  end
  if type(v) == "table" then
    if split then return {{5, v}} end
    local o = {} for _, x in ipairs(v) do if x ~= "" then o[#o + 1] = x end end
    if glob then local f = {} for i, x in ipairs(o) do if i > 1 then f[#f + 1] = {4, {"", ""}} end f[#f + 1] = {1, x} end
      return #f > 0 and f or {{4, {}}} end
    return {{4, o}}
  end
  if v == nil or v == "" then return {{4, {}}} end
  if split then return {{2, v}} end
  if glob then return {{1, v}} end
  return {{4, {v}}}
end

-- patterns -------------------------------------------------------------------------------------------------
-- zsh's pattern text for bash's matcher: a bare group (a|b) is @(a|b); with EXTENDED_GLOB, ^x is !(x), x# and x##
-- repeat; (#i) and (#I) turn case-insensitive matching on and off (letters made classes, [aA]); <a-b> is a group of
-- digit patterns; ~ outside globbing and the other glob flags are refused
-- (the digit patterns of the numbers lo..hi, all of n digits: lo and hi strings of that length)
local function samelen(lo, hi, o)
  if lo == hi then o[#o + 1] = lo return end
  local n = #lo
  if find(lo, "^0*$") and find(hi, "^9*$") then o[#o + 1] = rep("[0-9]", n) return end
  local a, b = sub(lo, 1, 1), sub(hi, 1, 1)
  if a == b then local t = {} samelen(sub(lo, 2), sub(hi, 2), t) for _, x in ipairs(t) do o[#o + 1] = a .. x end return end
  local rlo, rhi = sub(lo, 2), sub(hi, 2)
  local function cls(x, y) return x == y and x or "[" .. x .. "-" .. y .. "]" end
  if find(rlo, "^0*$") and find(rhi, "^9*$") then o[#o + 1] = cls(a, b) .. rep("[0-9]", n - 1) return end
  local t = {} samelen(rlo, rep("9", n - 1), t) for _, x in ipairs(t) do o[#o + 1] = a .. x end
  if byte(b) - byte(a) > 1 then o[#o + 1] = cls(char(byte(a) + 1), char(byte(b) - 1)) .. rep("[0-9]", n - 1) end
  t = {} samelen(rep("0", n - 1), rhi, t) for _, x in ipairs(t) do o[#o + 1] = b .. x end
end
-- <lo-hi> (either may be empty): a number in that range, leading zeros allowed, as zsh matches it
local function numrange(lo, hi)
  if lo == "" and hi == "" then return "+([0-9])" end
  local a = tonumber(lo ~= "" and lo or "0") or 0
  local b = hi ~= "" and tonumber(hi) or nil
  local o = {}
  local la = #tostring(a)
  local top = b and #tostring(b) or la
  if not b or a <= b then
    for d = la, top do
      local x = d == la and tostring(a) or "1" .. rep("0", d - 1)
      local y = (b and d == top) and tostring(b) or rep("9", d)
      samelen(x, y, o)
    end
  end
  if not b then o[#o + 1] = "[1-9]" .. rep("[0-9]", la) .. "*([0-9])" end
  if #o == 0 then return "!(*)" end
  return "*(0)@(" .. concat(o, "|") .. ")"
end
-- a bracket expression under (#i): each letter with its other case, a-z with A-Z
local function cibr(t)
  local o, i = {}, 1
  local h = match(t, "^%[[!^]?%]?") o[1] = h i = #h + 1
  while i <= #t do
    local cl = match(t, "^%[:%a+:%]", i)
    local r1, r2 = match(t, "^(%a)%-(%a)", i)
    if cl then o[#o + 1] = cl i = i + #cl
    elseif r1 then o[#o + 1] = r1 .. "-" .. r2
      if r1:lower() == r1 and r2:lower() == r2 then o[#o + 1] = r1:upper() .. "-" .. r2:upper()
      elseif r1:upper() == r1 and r2:upper() == r2 then o[#o + 1] = r1:lower() .. "-" .. r2:lower() end
      i = i + 3
    else local c = sub(t, i, i) o[#o + 1] = c
      if c ~= "]" and match(c, "%a") then o[#o + 1] = c:lower() == c and c:upper() or c:lower() end
      i = i + 1 end
  end
  return concat(o)
end
-- where the bracket expression of s at i (its [) ends: its ], past [:class:] items and \ escapes; nil if none
local function brend(s, i)
  local j, n = i + 1, #s
  if find("!^", sub(s, j, j), 1, true) and j <= n then j = j + 1 end
  if sub(s, j, j) == "]" then j = j + 1 end
  while j <= n do
    local c = sub(s, j, j)
    if c == "]" then return j end
    local cl = match(s, "^%[[:=.][^%]]*[:=.]%]", j)
    if cl then j = j + #cl
    elseif c == "\\" then j = j + 2
    else j = j + 1 end
  end
  return nil
end
local function zp(S, s)
  if not find(s, "[(^#~<]") then return s end
  local eg = opt(S, "extendedglob")
  local o, i, n = {}, 1, #s
  local segstart = true
  local ci, cis = false, {}
  -- ((#b): the groups after it capture, up to the end of the group it is in; marks for rt/zsh_pat.lua)
  local cap, caps, gst, lastg = false, {}, {}, nil
  local fm, fb = false, false
  local function lit(x) if ci and match(x, "^%a$") then return "[" .. x:lower() .. x:upper() .. "]" end return x end
  while i <= n do
    local c = sub(s, i, i)
    if c == "\\" then local d = sub(s, i + 1, i + 1) o[#o + 1] = (ci and match(d, "^%a$")) and lit(d) or sub(s, i, i + 1) i = i + 2 segstart = false
    elseif c == "[" then
      local e = brend(s, i)
      if e then
        o[#o + 1] = ci and cibr(sub(s, i, e)) or sub(s, i, e)
        i = e + 1
      else
        o[#o + 1] = c
        i = i + 1
      end
      segstart = false
    elseif c == "(" and eg and match(s, "^%(#[iIbBmMse]+%)", i) then
      local fl = match(s, "^%(#(%a+)%)", i)
      for f in fl:gmatch(".") do
        if f == "i" or f == "I" then ci = f == "i"
        elseif f == "b" or f == "B" then cap = f == "b" fb = fb or cap
        elseif f == "m" or f == "M" then fm = fm or f == "m"
        elseif f == "s" then o[#o + 1] = "\2" elseif f == "e" then o[#o + 1] = "\3" end
      end
      i = i + #fl + 3
    elseif c == "(" then
      if eg and sub(s, i + 1, i + 1) == "#" then refuse(S, "glob flags " .. (match(s, "^%(#[^)]*%)", i) or "(#...)")) end
      local prev = o[#o]
      gst[#gst + 1] = #o + 1
      if not (prev and match(prev, "[@!%+%?%*]$") and not match(prev, "\\[@!%+%?%*]$")) or prev == "*" or prev == "?" then
        if cap then o[#o + 1] = "\1" end
        o[#o + 1] = "@"
      elseif cap then gst[#gst] = #o o[#o] = "\1" .. prev end
      cis[#cis + 1] = ci
      caps[#caps + 1] = cap
      o[#o + 1] = c i = i + 1 segstart = false
    elseif c == ")" and #cis > 0 then
      ci = table.remove(cis) cap = table.remove(caps)
      o[#o + 1] = c i = i + 1 segstart = false
      lastg = {table.remove(gst), #o}
    elseif c == "^" and eg and segstart then
      local e = find(s, "/", i + 1, true) or n + 1
      local inner = sub(s, i + 1, e - 1)
      if ci then inner = "(#i)" .. inner end
      o[#o + 1] = "!(" .. zp(S, inner) .. ")" i = e
    elseif c == "#" and eg and #o > 0 then
      local prev = table.remove(o)
      -- (a group repeated: the whole group, (ab)#)
      if prev == ")" and lastg and lastg[2] == #o + 1 then
        o[#o + 1] = prev
        prev = concat(o, "", lastg[1], #o)
        for _ = lastg[1], #o do table.remove(o) end
      end
      if sub(s, i + 1, i + 1) == "#" then o[#o + 1] = "+(" .. prev .. ")" i = i + 2 else o[#o + 1] = "*(" .. prev .. ")" i = i + 1 end
    elseif c == "~" and eg and i > 1 then refuse(S, "pattern exclusion (~) outside globbing")
    elseif c == "<" and match(s, "^<%d*%-%d*>", i) then
      local m, lo, hi = match(s, "^(<(%d*)%-(%d*)>)", i)
      o[#o + 1] = numrange(lo, hi) i = i + #m segstart = false
    else o[#o + 1] = lit(c) i = i + 1 segstart = c == "/" end
  end
  return (fm and "\4" or "") .. (fb and "\5" or "") .. concat(o)
end
zpat = zp
Z.zp = zp
-- a pattern word (case arms, [[ == ]], ${x#pat}): R.pat's text, translated
function Z.pat(S, fr, cs)
  local p, anc, hq = R.pat(S, fr, cs)
  return zp(S, p), anc, hq
end

J.arith, J.flatten, J.mods, J.pmatch, J.zp = arith, flatten, mods, pmatch, zp
R.need("zsh_pat")
R.need("zsh_glob")
-- commands of the grammar --------------------------------------------------------------------------------------
-- { try } always { finally }: the second runs however the first ends (an error, return, exit, a signal)
function Z.always(S, body, fin)
  local ok, e = pcall(body, S)
  -- (the always block sees the status the try block left, a return's too; TRY_BLOCK_ERROR says whether it ended in an
  -- error)
  if not ok and type(e) == "table" and (e.k == "ret" or e.k == "exit") and tointeger(e.n) then S.st = e.n end
  local err = not ok and type(e) == "table" and (e.k == "abort" or e.err) and "1" or "0"
  if not (S.vars.TRY_BLOCK_ERROR or {}).ro then S.vars.TRY_BLOCK_ERROR = {v = err} end
  local st = S.st
  local ok2, e2 = pcall(fin, S)
  if not ok2 then error(e2, 0) end
  if not ok then error(e, 0) end
  S.st = st
end
function Z.count(S, w)
  local n = arith(S, w)
  return n
end
-- () { body } args: run at once, as a function of no name
function Z.anon(S, def, args)
  local a = args(S)
  local old = S.funcs["(anon)"]
  def(S)
  table.insert(a, 1, "(anon)")
  local ok, e = pcall(R.exec, S, a)
  S.funcs["(anon)"] = old
  if not ok then error(e, 0) end
end
-- assignment to a subscript: a[i,j]=(list), a[i]=(list), s[i]=x on a scalar, an index off the start.
-- Negative indices count from the end; a range that ends before the start inserts there; past the end pads with ''
local function zrange(i, j, len)
  if i < 0 then i = len + 1 + i end
  if j < 0 then j = len + 1 + j end
  if i < 1 then if j < 1 then return 1, 0 end i = 1 end
  if j > len then j = len end
  return i, j
end
local function splitix(S, ix)
  local d, k = 0, 1
  for p = 1, #ix do local c = sub(ix, p, p)
    if c == "(" or c == "[" then d = d + 1 elseif c == ")" or c == "]" then d = d - 1
    elseif c == "," and d == 0 then return arith(S, sub(ix, 1, p - 1)), arith(S, sub(ix, p + 1)) end end
  local i = arith(S, ix)
  return i, i
end
-- whether X.tassign hands this one here: a range, a scalar's characters, an index before the start
function Z.wantsub(S, n, ix, append)
  if type(ix) ~= "string" or ix == "@" or ix == "*" or match(ix, "^%(") then return false end
  local r = S.vars[n]
  if r and (r.A or r.K) then return false end
  -- (s[i]+=x: inserted after i; a[i]+=x on an array adds to that element)
  if append then return type(Z.get(S, n)) ~= "table" or find(ix, ",", 1, true) ~= nil end
  if find(ix, ",", 1, true) then return true end
  local v = Z.get(S, n)
  if type(v) == "string" and r and r.v ~= nil then return true end
  if type(v) == "table" then local i = arith(S, ix) return i < 0 and -i > #v end
  return false
end
function Z.setsub(S, n, ix, vals, islist, append)
  local cur = Z.get(S, n)
  local i, j = splitix(S, ix)
  local function at(a, b)
    if not append then return a, b end
    local pos = math.max(b, i == j and a - 1 or 0) + 1
    return pos, pos - 1
  end
  local r = S.vars[n]
  if append and r and (r.i or r.F or r.E) and not r.a then
    say(S, "attempt to add to slice of a numeric variable")
    X.exitnow(S, 1, {err = true})
  end
  if type(cur) == "string" and S.vars[n] and S.vars[n].v ~= nil then
    if islist then say(S, n .. ": attempt to assign array value to non-array") error({k = "exit", n = 1, err = true, zerr = true}, 0) end
    local cs = chars(cur)
    local a, b = at(zrange(i, j, #cs))
    -- (past the end: added at the end)
    if a > #cs + 1 then a = #cs + 1 end
    local o = concat(cs, "", 1, a - 1) .. (vals[1] or "") .. concat(cs, "", math.max(b + 1, a), #cs)
    X.assign(S, n, nil, false, o)
    return 0
  end
  local list = type(cur) == "table" and table.move(cur, 1, #cur, 1, {}) or {}
  if i == 0 and j == 0 and not find(ix, ",", 1, true) then
    say(S, n .. ": assignment to invalid subscript range")
    error({k = "exit", n = 1, err = true, zerr = true}, 0)
  end
  -- A scalar extends the final element of the slice. A list inserts after it.
  if append and not islist and type(cur) == "table" then
    return X.assign(S, n, X.aindex(S, n, tostring(j)), true, vals[1] or "")
  end
  local a, b = at(zrange(i, j, #list))
  local o = {}
  for k = 1, a - 1 do o[k] = list[k] or "" end
  for _, x in ipairs(vals) do o[#o + 1] = x end
  for k = math.max(b + 1, a), #list do o[#o + 1] = list[k] end
  X.setarr(S, n, false, function() return o end)
  return 0
end
function Z.slicearr(S, n, ix, append, arrfn)
  if type(ix) == "function" then ix = ix(S) end
  ix = Z.flagix(S, n, ix) or ix
  local r = S.vars[n]
  if r and (r.A or r.K) then say(S, n .. ": attempt to set slice of associative array") error({k = "exit", n = 1, err = true, zerr = true}, 0) end
  local vals = {} for _, x in ipairs(arrfn(S)) do if type(x) ~= "table" then vals[#vals + 1] = x end end
  return Z.setsub(S, n, ix, vals, true, append)
end
function Z.specialarr(S, n, append, e)
  if n == "argv" and not S.vars.argv then
    local o = append and table.move(S.pos, 1, #S.pos, 1, {}) or {}
    for _, x in ipairs(e) do if type(x) ~= "table" then o[#o + 1] = x end end
    S.pos = o
    return true
  end
  if n == "dirstack" and not S.vars.dirstack then
    local o = append and table.move(S.dirstack or {}, 1, #(S.dirstack or {}), 1, {}) or {}
    for _, x in ipairs(e) do if type(x) ~= "table" then table.insert(o, 1, x) end end
    S.dirstack = o
    return true
  end
  -- (zsh: typeset -U keeps the first of equal elements)
  if Z.TIED[n] and Z.istied(S, n) then
    Z.settied(S, n, append, e)
    return true
  end
  return false
end

-- An associative assignment uses either alternating keys and values or [key]=value throughout.
function Z.checkpairs(S, e)
  local odd = type(e[1]) == "string" and #e % 2 ~= 0
  for _, element in ipairs(e) do
    if odd or type(element) ~= type(e[1]) then
      say(S, "bad set of key/value pairs for associative array")
      X.exitnow(S, 1, {err = true})
    end
  end
end

-- path, cdpath, manpath: arrays tied to PATH, CDPATH, MANPATH; what is written to one is the other, joined by colons
Z.TIED = {path = "PATH", cdpath = "CDPATH", manpath = "MANPATH"}
-- (tied unless made a variable of its own: typeset -U path keeps the tie)
function Z.istied(S, n) local r = S.vars[n] return not r or r.tied or (r.a == nil and r.v == nil and not r.A) end
function Z.settied(S, n, append, e)
  local o = append and Z.get(S, n) or {}
  for _, x in ipairs(e) do if type(x) ~= "table" then o[#o + 1] = x end end
  if S.zuniq and S.zuniq[n] then local seen, u = {}, {} for _, x in ipairs(o) do if not seen[x] then u[#u + 1] = x seen[x] = true end end o = u end
  X.assign(S, Z.TIED[n], nil, false, concat(o, ":"))
end
-- path[i]=x, path[i,j]=x, path[i]+=x: the list changed and written back to PATH
function Z.settiedix(S, n, ix, v, append)
  if append and not find(ix, ",", 1, true) then
    local cur = Z.get(S, n) or {}
    local i = pos1(S, arith(S, ix), #cur)
    if i >= 1 then v = (cur[i] or "") .. v append = false end
  end
  return Z.setsub(S, n, ix, {v}, false, append)
end
-- functions[name]=body defines the function
function Z.setfunc(S, name, body)
  X.eval(S, name .. "() {\n" .. body .. "\n}", "functions", 0)
end
-- autoload: the function's file on $fpath is its body (zsh style), or defines it (a file that only defines it)
-- functions of zsh's library that this runtime has built in: there once autoloaded, as in zsh, and not before
Z.LIB = {["is-at-least"] = true}
-- an autoloaded function with no file on $fpath; zsh's completion and prompt systems are interactive
local NOLIB = {compinit = "the completion system", bashcompinit = "the completion system", compdef = "the completion system",
  promptinit = "prompt themes", compaudit = "the completion system"}
function Z.nofile(S, a)
  local name = a[1]
  if NOLIB[name] then refuse(S, name .. " (" .. NOLIB[name] .. ")") end
  vp.write(2, name .. ":1: " .. name .. ": function definition file not found\n")
  return 1
end
local zload
function Z.autoload(S, name)
  if Z.LIB[name] then return end
  -- (marked under a sticky emulation: loaded under it, and the function keeps it)
  local st = S.zfemu and S.zfemu[name]
  if not st or stickysame(st, S.zsticky) then zload(S, name) if st and S.funcs[name] then S.zfemu[name] = st end return end
  local snap, ost = snapshot(S), S.zsticky
  local ok, e = pcall(function() stickyset(S, st) S.zsticky = st zload(S, name) end)
  S.zsticky = ost
  restore(S, snap)
  if not ok then error(e, 0) end
  if S.funcs[name] then S.zfemu[name] = st end
end
function Z.findautoload(S, name, file, fallback)
  if not file then return end
  if file ~= true then
    local st = vp.stat(file)
    if st and st.type == "f" then return absolute(S, file) end
    if not fallback then return end
  end
  local fp = Z.get(S, "fpath")
  if type(fp) ~= "table" then fp = {fp} end
  for _, dir in ipairs(fp) do
    local path = (dir == "" and "." or dir) .. "/" .. name
    local st = vp.stat(path)
    if st and st.type == "f" then return absolute(S, path) end
  end
end
function zload(S, name)
  local file = Z.findautoload(S, name, S.zauto[name])
  if not file then return end
  local src = R.source(S, file)
  if not src then return end
  S.zauto[name] = nil
  -- (a file that holds only a definition of the function is run, which defines it; any other, a definition followed
  -- by a call of it too, is the function's body, run when it is called: loading never runs it, zsh)
  local body = src
  local defonly = (match(src, "^%s*" .. gsub(name, "%p", "%%%0") .. "%s*%(%)%s*{") or match(src, "^%s*function%s+" .. gsub(name, "%p", "%%%0") .. "%s"))
    and select(2, pcall(function()
      local p, n = R.frontend("bash").parse.new(src, {zsh = true}), {}
      while true do local l = p.one() if not l then break end for _, x in ipairs(l) do n[#n + 1] = x end if #n > 1 then return false end end
      return #n == 1 and n[1].t == "func" and n[1].n == name end)) == true
  if defonly then
    X.eval(S, src, file)
    if S.funcs[name] then return end
  end
  X.eval(S, name .. "() {\n" .. body .. "\n}", file, 0)
end

J.escapes, J.pos1, J.quote, J.splitix = escapes, pos1, quote, splitix
R.need("zsh_b")
return Z
