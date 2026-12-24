-- rt/zsh.lua - zsh script mode: the zsh dialect on the bash runtime (spec/17-zsh.md). SPDX-License-Identifier: MIT
-- Written from zsh's documentation (zshexpn, zshparam, zshoptions, zshbuiltins) and black-box comparison with
-- zsh 5.9. Generated zsh code reaches this module as R.bx.Z; its builtins are R.bx.ZB (looked up before bash's).
-- Values: a scalar is a string; an array a Lua list; an associative array a list of values with .keys
local R, vp = R, vp
local J = R.need("zsh_opts")
local ALL, B, BB, byte, char, concat, find = J.ALL, J.B, J.BB, J.byte, J.char, J.concat, J.find
local gsub, match, opt, optname, refuse, rep = J.gsub, J.match, J.opt, J.optname, J.refuse, J.rep
local say, sort = J.say, J.sort
local sub, tointeger = J.sub, J.tointeger
local X, Z = J.X, J.Z

-- A lexical guard restores the surrounding prompt context on return, break or error.
local contextGuard = {__close = function(self) table.remove(self.stack) end}
function Z.promptContext(S, name)
  local stack = S.zpromptstack or {}
  S.zpromptstack = stack
  stack[#stack + 1] = name
  return setmetatable({stack = stack}, contextGuard)
end

-- A function can run in a different locale from the one in which it was parsed.
function Z.ansi(S, text, unicode)
  if unicode and not X.ismb(S, true) then
    say(S, "character not in range")
    X.exitnow(S, 1, {err = true})
  end
  if opt(S, "posixstrings") then return (match(text, "^[^%z]*")) end
  return text
end

-- values ------------------------------------------------------------------------------------------------------
local function ksh(S) return opt(S, "ksharrays") end
-- an indexed array's elements, dense (a gap is an empty element, as zsh has no gaps)
local function dense(a)
  local m = X.amax(a)
  local o = {}
  for i = 0, m do o[i + 1] = a[i] or "" end
  return o
end
local SPECIALA = {modules = true, commands = true, functions = true, functions_source = true, aliases = true, parameters = true,
  builtins = true, options = true, galiases = true, saliases = true, reswords = true, dis_functions = true,
  termcap = false, terminfo = false, history = false, historywords = false, jobtexts = false, jobstates = false,
  widgets = false, keymaps = false}
-- the associative arrays of zsh/parameter: one key looked up
local function specialkey(S, n, k)
  if n == "commands" then
    if k == "" or find(k, "/", 1, true) then return nil end
    return R.which(S, k)
  elseif n == "functions_source" then
    local mark = S.zauto and S.zauto[k]
    if mark then return type(mark.path) == "string" and mark.path or "" end
    local source = S.funcs[k] and S.fsrc and S.fsrc[k]
    if source == "main" then return "zsh" end
    return source or ""
  elseif n == "functions" then return Z.functiontext(S, k, nil, true)
  elseif n == "saliases" then return S.zsuffix and S.zsuffix[k]
  elseif n == "aliases" or n == "galiases" then
    if (n == "galiases") == (S.zglobal and S.zglobal[k] or false) then return S.aliases and S.aliases[k] end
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
  if n == "functions" or n == "functions_source" then for k in pairs(S.funcs) do keys[#keys + 1] = k end
    -- (an autoloaded function not yet loaded is listed too)
    for k in pairs(S.zauto or {}) do if not S.funcs[k] then keys[#keys + 1] = k end end
  elseif n == "saliases" then
    for k in pairs(S.zsuffix or {}) do keys[#keys + 1] = k end
  elseif n == "aliases" or n == "galiases" then
    for k in pairs(S.aliases or {}) do
      if (n == "galiases") == (S.zglobal and S.zglobal[k] or false) then keys[#keys + 1] = k end
    end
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
-- Each substitution starts in its own child. Record its position among functions and sourced files.
function Z.subcontext(S, kind)
  S.zcontexts = S.zcontexts or {}
  local depth = #(S.fstack or {})
  local list = S.zcontexts[depth] or {}
  list[#list + 1] = kind
  S.zcontexts[depth] = list
end
-- Walk a zsh associative array in bucket order, keeping the value and key views
-- aligned. Each insertion goes to the front, including when a growing table
-- reinserts its old chains. Replay live keys as r.K can also contain deleted keys.
local function association(r)
  local buckets, link, hashes = {}, {}, {}
  local size, count = 17, 0
  local function insert(k)
    local slot = hashes[k] % size
    link[k], buckets[slot] = buckets[slot], k
  end
  local last = {}
  for i, k in ipairs(r.K) do last[k] = i end
  for i, k in ipairs(r.K) do
    if last[k] == i and r.A[k] ~= nil then
      local h = 0
      for j = 1, #k do h = (h * 33 + byte(k, j)) & 0xffffffff end
      hashes[k] = h
      insert(k)
      count = count + 1
      if count == size * 2 then
        local old, previous = buckets, size
        buckets, size = {}, size * 4
        for slot = 0, previous - 1 do
          local key = old[slot]
          while key do
            local nextkey = link[key]
            insert(key)
            key = nextkey
          end
        end
      end
    end
  end
  local o = {keys = {}}
  for i = 0, size - 1 do
    local k = buckets[i]
    while k do
      o.keys[#o + 1], o[#o + 1] = k, r.A[k]
      k = link[k]
    end
  end
  return o
end

-- the value of a name: nil (unset), a string, or a list (.keys: an associative array)
function Z.get(S, n)
  if n == "funcstack" or n == "functrace" or n == "funcfiletrace" or n == "funcsourcetrace" then
    return R.need("zsh_trace").trace(S, n)
  end
  if n == "ZSH_DEBUG_CMD" and S.indebug and Z.opt(S, "debugbeforecmd") then return S.bashcmd or "" end
  if n == "" then return nil end
  if n == "pipestatus" and not S.vars.pipestatus then n = "PIPESTATUS" end
  if n == "ZSH_SUBSHELL" and not S.vars.ZSH_SUBSHELL then return tostring(S.subdepth or 0) end
  -- ($0 as the shell started, whatever FUNCTION_ARGZERO makes of $0 later)
  if n == "ZSH_ARGZERO" and not S.vars.ZSH_ARGZERO then return S.arg0 or "zsh" end
  if n == "@" or n == "*" or n == "argv" then return table.move(S.pos, 1, #S.pos, 1, {}) end
  if n == "#" then return tostring(#S.pos) end
  -- (the directory stack without $PWD, the most recent first)
  if n == "dirstack" and not S.vars.dirstack then local d, o = S.dirstack or {}, {} for k = #d, 1, -1 do o[#o + 1] = d[k] end return o end
  if (n == "ZSH_EVAL_CONTEXT" or n == "zsh_eval_context") and not S.vars[n] then
    local o = {"toplevel"}
    local stack = S.fstack or {}
    for i = 0, #stack do
      local f = stack[i]
      if f and f.fn then o[#o + 1] = "shfunc" elseif f and f.src then o[#o + 1] = "file" end
      for _, kind in ipairs(S.zcontexts and S.zcontexts[i] or {}) do o[#o + 1] = kind end
    end
    if n == "zsh_eval_context" then return o end
    return concat(o, ":")
  end
  if n == "0" then
    local s = S.fstack and S.fstack[#S.fstack]
    if S.zarg0 and S.zarg0[1] == (s or S) then return S.zarg0[2] end
    -- (FUNCTION_ARGZERO: a function's name, or the file being sourced)
    if s and not s.fn and s.src and opt(S, "functionargzero") then return s.src end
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
    if r.decl then return nil end
    if r.a then return dense(r.a) end
    if r.A then return association(r) end
    if r.v ~= nil then return (r.zwidth or r.zbase) and Z.render(S, r) or r.v end
  end
  if match(n, "^%d+$") then local i = tointeger(tonumber(n)) return S.pos[i] end
  local v = X.scalar(S, n)
  if v == nil and n ~= "" and (n == "?" or n == "$" or n == "!" or n == "-") then v = X.sv(S, n) end
  return v
end
function Z.ptype(S, n, v)
  local r = S.vars[n]
  local t
  if type(v) == "table" then t = v.keys and "association" or "array"
  elseif v == nil and r and (r.a or r.A) then t = r.a and "array" or "association"
  else t = r and (r.i and "integer" or (r.F or r.E) and "float") or "scalar" end
  if r then
    local loc = false for _, fr in ipairs(S.frames or {}) do if fr[n] ~= nil then loc = true end end
    if loc then t = t .. "-local" end
    if r.zleft then t = t .. "-left" end
    if r.zzero then t = t .. "-right_zeros"
    elseif r.zwidth and not r.zleft then t = t .. "-right_blanks" end
    if r.lc then t = t .. "-lower" end
    if r.uc then t = t .. "-upper" end
    if r.ro then t = t .. "-readonly" end
    if r.t then t = t .. "-tag" end
    if r.zhide then t = t .. "-hide" end
    if r.zhideval then t = t .. "-hideval" end
    if r.zpeer then t = t .. "-tied" end
    if r.x then t = t .. "-export" end
    if r.U then t = t .. "-unique" end
  end
  return t
end
local function ifs1(S) local f = X.scalar(S, "IFS") if f == nil then return " " end return R.ifs1(S, f) end

local function arith(S, e)
  e = R.need("trim").both(e)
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
  if f then
    local start, nth, sep
    local flags = gsub(f, "([bns])(%p)(.-)%2", function(kind, _, expr)
      if kind == "b" then start = expr elseif kind == "n" then nth = expr else sep = expr end
      return ""
    end)
    if find(flags, "[^rRiIekKw]") or ((start or nth) and not find(flags, "[rRiI]"))
        or (sep and (sep == "" or not find(flags, "w", 1, true))) then
      refuse(S, "subscript flag (" .. f .. ")")
    end
    return flags, rest, start, nth, sep
  end
  return nil, s
end
-- a pattern as zsh writes it, for the bash matcher (Z.pat)
local zpat
local function pmatch(S, p, s) return X.patmatch(S, p, s, true) end
-- In a plain associative key, backslashes before glob characters are part of the key.
-- Expansion results are data, even when they start with something resembling a subscript flag.
local function assockey(raw, value)
  if raw:match("^%(e%)") then return sub(value, 4) end
  if find(raw, "\\", 1, true) and not find(raw, "['\"$`]") then
    return (gsub(raw, "\\([%[%]%(%){}\\])", "%1"))
  end
  return value
end

function Z.assignmentkey(S, name, raw, value)
  local r = S.vars[name]
  if not (r and r.A) then return value end
  if raw == "*" or raw == "@" or match(raw, "^%([erRiIkK]*[rRiIkK][erRiIkK]*%)") then
    say(S, name .. ": attempt to set slice of associative array")
    X.exitnow(S, 1, {err = true})
  end
  return assockey(raw, value)
end

-- subscript s of value v. Returns the value, and whether it is an array still ([@], ranges, flags on arrays)
local function subscript(S, v, s, name, F, ending, raw)
  local key, fl, rest, begin, nth, wsep
  if raw and type(v) == "table" and (v.keys or v.special) and raw ~= "@" and raw ~= "*"
      and (sub(raw, 1, 1) ~= "(" or match(raw, "^%(e%)")) then
    key = assockey(raw, s)
  else
    fl, rest, begin, nth, wsep = subflags(s, S)
  end
  if type(v) == "table" and v.special then
    if key then return specialkey(S, v.special, key), false end
    if s == "@" or s == "*" then return specialall(S, v.special), true end
    -- (with subscript flags the special array is searched as any associative array)
    local all = fl and specialall(S, v.special)
    if not (type(all) == "table" and all.keys) then return specialkey(S, v.special, s), false end
    v = all
  end
  if type(v) == "table" and v.keys then
    if not key and (s == "@" or s == "*") then return v, true end
    if begin or nth then refuse(S, "search offsets on associative arrays") end
    if fl then
      local exact = find(fl, "e", 1, true)
      local patterns = find(fl, "[kK]")
      local p = (exact or patterns) and rest or zpat(S, rest)
      local function hit(x)
        if exact then return x == rest end
        return pmatch(S, p, x)
      end
      local o = {}
      -- (i) searches the keys and returns keys by default. (k) treats
      -- the keys as patterns. Explicit (k), (v), (kv) control the output.
      local values = find(fl, "[rR]")
      local keys = find(fl, "[iI]")
      local single = not find(fl, "[RIK]")
      local wantkeys = F and F.k or keys and not (F and F.v)
      local both = wantkeys and F and F.v
      for i, k in ipairs(v.keys) do
        if values and hit(v[i]) or keys and hit(k) or patterns and pmatch(S, zpat(S, k), rest) then
          if both then o[#o + 1] = k end
          local result = wantkeys and not both and k or v[i]
          if single and not both then return result, false end
          o[#o + 1] = result
          if single then break end
        elseif fl == "e" and k == rest then return v[i], false end
      end
      if single and #o == 0 then return nil, false end
      return o, true
    end
    for i, k in ipairs(v.keys) do if k == (key or s) then
      if F and F.k and not F.v then return k, false, key end
      return v[i], false, key
    end end
    return nil, false, key
  end
  local isarr = type(v) == "table"
  local list = isarr and v or (v and X.chars(S, v) or {})
  if s == "@" or s == "*" then if isarr then return v, true end return v, false end
  -- (a range with a search flag on either end, [(r)b,-1]: each end the index it finds, (r) as (i), (R) as (I))
  local ra, rb
  if ending == nil and find(s, ",", 1, true) and find(s, "%([erRiI]+%)") then ra, rb = Z.flagrange(S, v, s) end
  if fl and not ra then
    -- (r) the first element matching, (R) the last, (i) its index, (I) the last index; (e) exact text
    local exact = find(fl, "e", 1, true) or not find(rest, "[^%w%s_-]")
    local p = exact and rest or zpat(S, rest)
    local n = #list
    local wpos
    if find(fl, "w", 1, true) and not isarr then
      local ws = {}
      wpos = {}
      if wsep then
        local text, at = v or "", 1
        while at <= #text + 1 do
          local i, j = find(text, wsep, at, true)
          local w = sub(text, at, (i or #text + 1) - 1)
          if w ~= "" then ws[#ws + 1] = w wpos[#ws] = at end
          if not i then break end
          at = j + 1
        end
      else
        for at, w in (v or ""):gmatch("()(%S+)") do ws[#ws + 1] = w wpos[#ws] = at end
      end
      -- ((wr)pat and the other searches look through the words, as through an array's elements)
      if not find(fl, "[rRiI]") then return ws[pos1(S, arith(S, rest), #ws)], false end
      v, list, isarr, n = ws, ws, true, #ws
    end
    local reverse = find(fl, "[RI]")
    local index = find(fl, "[iI]")
    if reverse or index or find(fl, "r") then
      if v == nil then return nil, false end
      if index and v == "" then return "0", false end
      local count = nth and arith(S, nth) or 1
      if count < 0 then reverse, count = not reverse, -count end
      local first, last, step = 1, n, 1
      if reverse then first, last, step = n, 1, -1 end
      -- A scalar search matches from the candidate character, or up to it
      -- for the second end of a range. A single (r) returns just that character.
      local offset = reverse and #(v or "") or 0
      if begin then
        local pos = pos1(S, arith(S, begin), n)
        first = reverse and math.min(pos, n) or math.max(pos, 1)
        if not isarr and first >= 1 and first <= n then
          offset = #concat(list, "", 1, reverse and first or first - 1)
        end
      end
      if not isarr and not exact then
        if ending then p = "*" .. p else p = p .. "*" end
      end
      for i = first, last, step do
        local x = list[i]
        if not isarr then
          local start = reverse and offset - #x or offset
          local stop = start + #x
          offset = reverse and start or stop
          if ending then x = sub(v, exact and math.max(1, stop - #p + 1) or 1, stop)
          else x = sub(v, start + 1, exact and start + #p or -1) end
        end
        if (exact and x == p) or (not exact and pmatch(S, p, x)) then
          count = count - 1
          if count <= 0 then
            -- (a word's index is where it starts in the text)
            if index and wpos then return tostring(wpos[i]), false end
            if index then return tostring(ksh(S) and i - 1 or i), false end
            return list[i], false
          end
        end
      end
      if index then return (reverse or wpos) and "0" or tostring(ksh(S) and n or n + 1), false end
      return nil, false
    end
    -- ((w) on an array: an element, as without it)
    if not (isarr and find(fl, "w", 1, true)) then refuse(S, "subscript flag (" .. fl .. ")") end
    s = rest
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
  if type(ix) ~= "string" or not find(ix, "%([erRiI]+%)") then return nil end
  local r = S.vars[n]
  if r and (r.A or r.K) then return nil end
  local v = Z.get(S, n)
  if type(v) ~= "table" and type(v) ~= "string" then v = {} end
  local a, b = Z.flagrange(S, v, ix)
  if a then return a .. "," .. b end
  local f, rest = match(ix, "^%(([erRiI]+)%)(.*)$")
  if not f then return nil end
  f = gsub(gsub(f, "r", "i"), "R", "I")
  return subscript(S, v, "(" .. f .. ")" .. rest)
end
-- the two ends of a range whose ends may have search flags, as numbers; nil when s is no such range
local function topcomma(s)
  local d, first = 0
  for k = 1, #s do
    local c = sub(s, k, k)
    if c == "(" or c == "[" then d = d + 1
    elseif (c == ")" or c == "]") and d > 0 then d = d - 1
    elseif c == "," and d == 0 then
      -- Prefer a flagged endpoint when the search text itself contains commas.
      if match(s, "^%([erRiI]+%)", k + 1) then first = k break end
      first = first or k
    end
  end
  if first then return sub(s, 1, first - 1), sub(s, first + 1) end
end
function Z.flagrange(S, v, s)
  local a, b = topcomma(s)
  if not a or not (match(a, "^%([erRiI]+%)") or match(b, "^%([erRiI]+%)")) then return nil end
  local function ix(t, ending)
    local f, rest = match(t, "^%(([erRiI]+)%)(.*)$")
    if not f then return arith(S, t) end
    f = gsub(gsub(f, "r", "i"), "R", "I")
    return tointeger(tonumber((subscript(S, v, "(" .. f .. ")" .. rest, nil, nil, ending)))) or 0
  end
  return ix(a, false), ix(b, true)
end

-- upper (u) or lower (l) case in the locale, non-ASCII letters too; C: each word capitalized, the rest lower case
function Z.case(S, s, how)
  local ct = X.ctypename(S)
  if how ~= "C" then return vp.wcase(s, how, ct) end
  local o, inw = {}, false
  for _, c in ipairs(X.chars(S, s)) do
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
R.need("zsh_arith")
-- backslash quoting as (q) and :q give it: a control character as $'\n' or $'\033', and so each byte beyond
-- ASCII unless the locale is a multibyte one and the text is UTF-8
local CTL = {["\n"] = "\\n", ["\t"] = "\\t", ["\r"] = "\\r", ["\a"] = "\\a", ["\b"] = "\\b", ["\f"] = "\\f", ["\v"] = "\\v"}
-- (~ and = are quoted where the shell expands them: at the start, and after = or : with magicequalsubst,
-- whatever equals says; ~ everywhere with extendedglob)
local function bsquote(s, S)
  local hi = find(s, "[\128-\255]") and not (X.mbcur() and utf8.len(s))
  local magic, extended = S and opt(S, "magicequalsubst"), S and opt(S, "extendedglob")
  return (gsub(s, "()([^!%w_%-%./,:@%%+\128-\255])", function(i, c)
    local b = byte(c)
    if c == "~" or c == "=" then
      local first = i == 1 or magic and find(sub(s, i - 1, i - 1), "[=:]")
      return (first or c == "~" and extended) and "\\" .. c or c
    end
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
  if c == "P" then return vp.realpath(s) or vp.lexreal(s) or absolute(S, s) end
  if c == "A" then local a = absolute(S, s) local r = vp.realpath and vp.realpath(a) return r or a end
  if c == "l" then return Z.case(S, s, "l") end
  if c == "u" then return Z.case(S, s, "u") end
  if c == "q" then return bsquote(s, S) end
  if c == "Q" then return R.need("zsh_escape").unquote(S, s) end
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
  local count = m.f == true and 10000 or m.f
  for _ = 1, count do local y = mod1(S, x, m) if y == x then break end x = y end
  return x
end
local function mods(S, v, ms)
  for _, m in ipairs(ms) do
    if type(m.f) == "string" then
      local count = arith(S, X.wordexp(S, m.f))
      m = {m[1], m[2], m[3], g = m.g, f = count}
    end
    if m[1] == "s" and find(m[3], "${", 1, true) then
      m = {"s", m[2], X.wordexp(S, m[3]), g = m.g, f = m.f}
    end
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

-- (zsh writes ESC as \033 where bash's quoting writes \E)
local function zescape(c) return c == "E" and "\\033" or "\\" .. c end
-- quoting as (q), (qq), (qqq), (qqqq), (q-), (q+) give it
local function quote(s, lvl, S)
  if lvl == 1 then if s == "" then return "''" end return bsquote(s, S) end
  if lvl == 2 then return "'" .. gsub(s, "'", S and opt(S, "rcquotes") and "''" or "'\\''") .. "'" end
  if lvl == 3 then return '"' .. gsub(s, '[\\"$`]', "\\%0") .. '"' end
  if lvl == 4 then local q = X.quote(s) if sub(q, 1, 2) == "$'" then return (gsub(q, "\\(.)", zescape)) end return "$'" .. gsub(gsub(s, "\\", "\\\\"), "'", "\\'") .. "'" end
  if lvl == "-" or lvl == "+" then
    local rc, extended, magic = S and opt(S, "rcquotes"), S and opt(S, "extendedglob"), S and opt(S, "magicequalsubst")
    return R.need("zsh_escape").minimal(s, lvl == "+", rc, false, extended, magic)
  end
  return s
end
-- (z): words as the shell would read them (quotes kept), separators as words of their own
-- ((Z:opts:): n a newline is a blank, not a ; word; c a comment is one word, C it is dropped)
local function zsplit(s, zo)
  zo = zo or ""
  local parser = R.frontend("bash").parse.new(s, {zsh = true})
  local o, i, n = {}, 1, #s
  local command, array, redirect = true, false, false
  while i <= n do
    local c = sub(s, i, i)
    if c == "\n" and not find(zo, "n", 1, true) then
      o[#o + 1] = ";"
      i, command = i + 1, true
    elseif match(c, "%s") then i = i + 1
    elseif c == "#" and find(zo, "[cC]") then
      local e = find(s, "\n", i, true) or n + 1
      if find(zo, "c", 1, true) then o[#o + 1] = gsub(sub(s, i, e - 1), "%s+$", "") end
      i = e
    else
      -- Reuse the frontend's word scanner for quotes, substitutions and glob groups.
      -- Keep the rest of an incomplete command together for callers editing a line.
      parser.i, parser.zword = i, c == "(" and (not command or sub(s, i + 1, i + 1) == "(")
      local okw, ew = pcall(parser.word)
      if not okw then
        R.nomem(ew)
        o[#o + 1] = sub(s, i)
        break
      end
      local w = sub(s, i, parser.i - 1)
      if w == "" then
        w = match(s, "^[;&|<>]+", i) or match(s, "^%(%)", i) or c
        if find(w, "^[<>]") then
          redirect = true
        elseif w == ")" and array then
          array, command = false, true
        else
          command = find(w, "^[;&|(]") ~= nil
        end
      elseif redirect then
        redirect = false
      elseif command and match(w, "^[%a_][%w_]*%+?=$") and sub(s, parser.i, parser.i) == "(" then
        w, array, command = w .. "(", true, false
      else
        command = command and match(w, "^[%a_][%w_]*%+?=") ~= nil
      end
      o[#o + 1] = w
      i = i + #w
    end
  end
  return o
end
local function splitby(S, s, sep)
  local o = {}
  if sep == "" then return X.chars(S, s) end
  local i = 1
  while true do local a, b = find(s, sep, i, true)
    if not a then o[#o + 1] = sub(s, i) break end
    o[#o + 1] = sub(s, i, a - 1) i = b + 1 end
  return o
end
-- (after p: print's escapes, or $name alone for that variable's value as it is)
local function flagarg(S, f, p, index)
  local a = f[index or 2] or ""
  if not p then return a end
  local n = match(a, "^%$([%a_][%w_]*)$")
  if n then local v = X.scalar(S, n) return v or "" end
  return (escapes(a))
end
-- A left pad takes the end of the repeated fill and of the optional inner fill.
-- A right pad takes their beginning. Index character lists so neither can cut a UTF-8 character.
local function padside(S, f, left, p)
  if not f then return end
  local wd = f[2] or "0"
  if find(wd, "$", 1, true) then wd = X.wordexp(S, wd, true) end
  local width = math.abs(arith(S, wd))
  local function fill(index, default)
    return X.chars(S, f[index] and flagarg(S, f, p, index) or default)
  end
  local outer = fill(3, " ")
  if #outer == 0 then refuse(S, "padding with an empty fill string") end
  local inner = fill(4, "")
  local function take(cs, n)
    if left then return concat(cs, "", #cs - n + 1) end
    return concat(cs, "", 1, n)
  end
  local function pad(cs)
    local need = width - #cs
    if need <= 0 then return take(cs, width) end
    local edge = take(inner, math.min(need, #inner))
    need = math.max(0, need - #inner)
    local full = rep(concat(outer), need // #outer)
    local extra = take(outer, need % #outer)
    if left then return extra .. full .. edge .. concat(cs) end
    return concat(cs) .. edge .. full .. extra
  end
  return pad, width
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
local function wordval(S, fr, literal)
  if literal then
    for i, f in ipairs(fr) do
      if f[1] == 2 then fr[i] = {3, f[2]} end
    end
  end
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

-- Unquoted command substitutions split on IFS, without expanding filename patterns yet.
local function fields(S, fr)
  local w, ng = {}, S.opts.noglob
  S.opts.noglob = true
  local ok, e = pcall(R.fields, S, w, fr)
  S.opts.noglob = ng
  if not ok then error(e, 0) end
  return w
end

-- Select keys and values both on lookup and after an (AA) assignment.
local function assocfields(v, F)
  local out = {}
  for i, key in ipairs(v.keys) do
    if F.k then out[#out + 1] = key end
    if not F.k or F.v then out[#out + 1] = v[i] end
  end
  return out
end

-- ${...}: the value, after flags, subscripts, operators and modifiers (q: in double quotes)
function Z.val(S, sp, q, inner)
  if sp.op == "bad" then
    say(S, "bad substitution")
    error({k = "exit", n = 1, err = true}, 0)
  end
  local F = {}
  local fl = sp.fl
  if fl then for _, f in ipairs(fl) do local c = f[1]
    if c == "~" then F.globarg = not F.globarg
    elseif c == "j" then F.j, F.globjoin = f, F.globarg
    elseif c == "A" then F.AA, F.A = F.A, true
    elseif c == "q" then F.q = (F.q or 0) + 1
    elseif c == "-" or c == "+" then
      if F.q then F.q = c elseif c == "-" then F.signed, F.sort = true, true end
    elseif c == "o" or c == "O" or c == "i" or c == "n" or c == "a" then F[c] = true F.sort = true
    elseif c == "g" then F.g = f[2] or ""
    elseif c == "%" then F.prompt = (F.prompt or 0) + 1
    elseif c == "Z" then
      F.Z = f[2] or ""
      if find(F.Z, "[^cCn]") then
        say(S, "error in flags for ${(Z)}")
        X.exitnow(S, 1, {err = true})
      end
      F.z = F.z or {"z"}
    elseif c == "I" then
      local n = f[2]
      if find(n, "$", 1, true) then n = X.wordexp(S, n, true) end
      F.I = math.max(1, arith(S, n))
    elseif c == "_" or c == "X" or c == "V" or c == "D"
        or c == "b" or c == "m" or c == "!" or c == "#" or c == "w" or c == "W" then
      if c == "X" or c == "V" or c == "D" or c == "b" or c == "m" or c == "w" or c == "W" or c == "#" then
        F[c] = true
      else
        refuse(S, "parameter flag (" .. c .. ")")
      end
    elseif find("*S@AfFkvsplruUULCcQzPte0MRBEN", c, 1, true) then F[c] = f
    else refuse(S, "parameter flag (" .. c .. ")") end
  end end
  local v
  local name = sp.n
  if sp.inner then v = sp.inner(S)
  else v = Z.get(S, name) end
  -- (an unquoted nested $(cmd) is its output split at IFS, an array: ${$(md5sum f)[1]}; quoted it stays one string)
  if sp.csub and not q and type(v) == "string" then
    v = fields(S, {{2, v}})
  end
  local subs = sp.subs
  if F.P then
    -- (at the outer level the subscript comes first: ${(P)n[2]} is the parameter named by n's second character)
    if subs and not sp.inner then
      for _, f in ipairs(subs) do
        local s, raw = f(S)
        v = subscript(S, v, s, name, F, nil, raw)
      end
      subs = nil
    end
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
  -- Indirection reads the original name. Case attributes apply to the value expanded.
  local rec = name and S.vars[name]
  if rec and (rec.uc or rec.lc) and type(v) == "string" then v = X.casefold(S, rec, v) end
  if sp.plus then
    if not subs or v == nil then return v ~= nil and "1" or "0" end
  end
  if F.t and not subs and v == nil and S.vars[name] and S.vars[name].decl then
    return Z.ptype(S, name, v), false
  end
  if v == nil and S.opts.nounset and not sp.plus and name and name ~= "" then
    if not sp.op or find(sp.op, "^[#%%/]") then
      say(S, name .. ": parameter not set")
      error({k = "exit", n = 1, err = true, zunset = true}, 0)
    end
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
  local assignkey, lastsub
  if subs then
    for _, f in ipairs(subs) do
      local s, raw = f(S)
      local isa
      v, isa, assignkey = subscript(S, v, s, name, F, nil, raw)
      lastsub = #subs == 1 and s or nil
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
  if type(v) == "table" and v.keys then v = assocfields(v, F) end
  if name == "@" then at = true end
  if F["@"] then at = true end
  -- double quotes: an array becomes one word, unless (@) or [@] keep it
  -- (a nested substitution's words are joined by the enclosing level, not here)
  -- (an offset ${a[*]:1:2} takes elements first, then the words are joined)
  -- (~j:...:) makes only the separator a pattern. Keep its boundaries
  -- until field generation unless another operation transforms the result.
  local joined
  local function join()
    local sep = F.j and flagarg(S, F.j, F.p) or F.F and "\n" or ifs1(S)
    local text = concat(v, sep)
    if F.globjoin and #v > 1 and sep ~= "" then joined = {words = v, sep = sep, text = text} end
    v = text
  end
  local function qjoin()
    if q and not inner and type(v) == "table" and not at and not sp.len then
      join()
    end
  end
  if sp.op ~= "sub" then qjoin() end
  -- operators
  local op = sp.op
  if sp.w2n and find(sp.w2n, "[^%w_]") then
    say(S, "not an identifier: " .. sp.w2n)
    X.exitnow(S, 1, {err = true})
  end
  local presplit, quoted
  local function operand()
    local fr = flatten(sp.w(S))
    quoted = true
    for _, f in ipairs(fr) do
      if f[1] ~= 3 and f[1] ~= 4 then quoted = false break end
    end
    if not q and (sp.split or sp.split == nil and opt(S, "shwordsplit")) and (op ~= "=" or F.A) then
      for _, f in ipairs(fr) do
        if F.A or f[1] == 3 or f[1] == 4 then
          presplit = true
          return fields(S, fr)
        end
      end
    end
    return wordval(S, fr, sp.split == false or sp.split == nil and not opt(S, "shwordsplit"))
  end
  if op == "-" then if isnull(v, sp.colon) then v = operand() end
  elseif op == "+" then if isnull(v, sp.colon) then v = (type(v) == "table" or q) and {} or nil if q and not at then v = "" end else v = operand() end
  elseif op == "=" then
    if (sp.colon == 2 and true) or isnull(v, sp.colon) then
      -- (${:=word} names nothing to assign: fatal, as zsh; it was a Lua error)
      if not name or name == "" then say(S, "not an identifier: ") X.exitnow(S, 1, {err = true}) end
      local w = operand()
      if F.A then
        if type(w) ~= "table" then w = {w} end
        X.setarr(S, name, false, function() return w end, F.AA and "A" or nil)
        if F.AA then
          local assigned = Z.get(S, name)
          if type(assigned) == "table" and assigned.keys then w = assocfields(assigned, F) end
        end
      else
        if type(w) == "table" then w = concat(w, " ") end
        -- (${a[i]:=w} on an array or a scalar assigns the element, as a[i]=w does)
        if lastsub and not assignkey then X.tassign(S, name, function() return lastsub end, false, w)
        else X.assign(S, name, assignkey, false, w) end
      end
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
    if F.S or F.R or F.B or F.E or F.N or J.zrx.has(p) then
      v = perel(v, function(x) return J.zrx.trim(S, x, op, p, F) end)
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
    -- An unset operand skips zipping. A declared empty array participates.
    if other ~= nil and v ~= nil then
      if type(other) ~= "table" then other = {other} end
      local mine = type(v) == "table" and v or {v}
      local n = op == ":^" and math.min(#mine, #other) or math.max(#mine, #other)
      local o = {}
      for k = 1, n do
        if #mine > 0 then o[#o + 1] = mine[(k - 1) % #mine + 1] end
        if #other > 0 then o[#o + 1] = other[(k - 1) % #other + 1] end
      end
      v, at = o, true
    end
  elseif op == ":|" or op == ":*" then
    local other = Z.get(S, sp.w2n) if type(other) ~= "table" then other = other and {other} or {} end
    local set = {} for _, x in ipairs(other) do set[x] = true end
    local keep = op == ":*"
    if type(v) == "table" then local o = {} for _, x in ipairs(v) do if (set[x] or false) == keep then o[#o + 1] = x end end v = o
    elseif v ~= nil then if (set[v] or false) ~= keep then v = "" end end
  elseif op and sub(op, 1, 1) == "/" then
    local p = sp.w(S)
    local bop = op
    -- (with (#b) or (#m) the replacement is made after each match, from $match or $MATCH)
    if sp.colon or op == "/#%" then
      v = perel(v, function(x)
        if J.zrx.test(S, p, x) then return sp.w2 and sp.w2(S) or "" end
        return x
      end)
    elseif (F.S or F.I) and not J.zrx.has(p) then
      local r = sp.w2 and sp.w2(S) or ""
      local function rf() return r end
      v = perel(v, function(x) return J.zrx.replace(S, x, bop, p, rf, F.S, F.I) end)
    elseif J.zrx.has(p) then
      local function rf() return sp.w2 and sp.w2(S) or "" end
      v = perel(v, function(x) return J.zrx.replace(S, x, bop, p, rf, F.S, F.I) end)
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
    elseif v ~= nil then local cs = X.chars(S, v) v = concat(cut(cs, #cs)) end
  end
  if sp.mods then v = mods(S, v, sp.mods) end
  -- length
  if sp.len then
    if type(v) == "table" then
      if F.c then local n = 0 for _, x in ipairs(v) do n = n + #X.chars(S, x) end v = tostring(n + #v - 1 > 0 and n + #v - 1 or n)
      else v = tostring(#v) end
    elseif F.w or F.W then
      -- (w): words, split at IFS (or the (s) separator); (W) counts the empty ones between separators too
      local x = v or "" local n = 0
      if F.s then n = 0 for _, y in ipairs(splitby(S, x, flagarg(S, F.s, F.p))) do if y ~= "" or F.W then n = n + 1 end end
      else local ifs = Z.get(S, "IFS") if type(ifs) ~= "string" then ifs = " \t\n\0" end
        local cls = "[^" .. gsub(ifs, "[%]%%%^%-]", "%%%0") .. "]+" for _ in x:gmatch(cls) do n = n + 1 end end
      v = tostring(n)
    else v = tostring(#X.chars(S, v or "")) end
  end
  -- joining, then splitting
  -- (#): each value evaluated arithmetically, the character with that code
  if F["#"] then
    v = perel(v, function(x)
      local c = math.tointeger(X.arith(S, x)) or 0
      if not X.ismb(S) then return char(c % 256) end
      return c >= 0 and c < 0x110000 and utf8.char(c) or ""
    end)
  end
  if F.j and type(v) == "table" then join() end
  if F.F and type(v) == "table" then v = concat(v, "\n") end
  local split = false
  -- (${=x} splits here too, before the case, ordering and padding flags: ${(o)=x} sorts the words; Z.pe is told)
  local splitinner = inner and not q and sp.split == nil and opt(S, "shwordsplit")
  if not presplit and (sp.split or splitinner) and type(v) == "string" and not (F.s or F.f or F["0"] or F.z) then
    local ifs = X.scalar(S, "IFS") if ifs == nil then ifs = " \t\n" end
    if ifs ~= "" then
      local o = {} for w in v:gmatch("[^" .. gsub(ifs, "[%%%]%[%^%-]", "%%%0") .. "]+") do o[#o + 1] = w end v = o
      presplit = true
      if q and not at then at = "split" end
    end
  end
  if F.s or F.f or F["0"] or F.z then
    local function sp1(x)
      if F.f then return splitby(S, x, "\n") elseif F["0"] then return splitby(S, x, "\0") elseif F.z then return zsplit(x, F.Z) end
      return splitby(S, x, flagarg(S, F.s, F.p))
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
  if F.e then
    local function eval(x)
      local split = not q and type(v) ~= "table"
      local source = R.frontend("bash").word(x, {zsh = true, zfields = split, aliases = X.aliasfn(S)})
      local run = load(source, "=word", "t", R.genv)()
      if not split then return run(S) end
      local words = fields(S, run(S))
      return #words == 1 and words[1] or words
    end
    local ok, result = pcall(perel, v, eval)
    if not ok then
      if type(result) ~= "table" or result.k ~= "syntax" then error(result, 0) end
      say(S, "bad substitution")
      X.exitnow(S, 1, {err = true})
    end
    v = result
  end
  if F.prompt then
    local expand = R.need("zsh_prompt").expand
    v = perel(v, function(x) return expand(S, x, F.prompt > 1) end)
  end
  if F.g then
    if find(F.g, "[^oce]") then refuse(S, "parameter flag (g) options " .. F.g) end
    local decode = R.need("zsh_escape").decode
    v = perel(v, function(x) return decode(x, F.g, escapes) end)
  end
  if F.Q then
    local unquote = R.need("zsh_escape").unquote
    v = perel(v, function(x) return unquote(S, x, F.X) end)
  end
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
    local left, l = padside(S, F.l, true, F.p)
    local right, r = padside(S, F.r, false, F.p)
    v = perel(v, function(x)
      local cs = X.chars(S, x)
      if not left then return right(cs) end
      if not right then return left(cs) end
      if #cs == l + r then return x end
      local mid = #cs // 2
      return left(table.move(cs, 1, mid, 1, {})) .. right(table.move(cs, mid + 1, #cs, 1, {}))
    end)
  end
  if q and type(v) == "table" and not at then v = concat(v, ifs1(S)) end
  -- (a nested ${=x} gives its words to the enclosing level: ${(u)${=x}})
  if inner and sp.split and type(v) == "string" then
    local o = {} for w in v:gmatch("[^ \t\n]+") do o[#o + 1] = w end v = o
  end
  return v, at, presplit, quoted, joined
end

-- ${...} as fragments of a word
function Z.pe(S, sp, q)
  local v, at, presplit, quoted, joined = Z.val(S, sp, q)
  if joined and v == joined.text and not sp.split and not sp.glob and not opt(S, "globsubst") then
    local out = {}
    for i, word in ipairs(joined.words) do
      if i > 1 then out[#out + 1] = {1, joined.sep} end
      out[#out + 1] = {3, word}
    end
    return out
  end
  if sp.assign and type(v) == "table" then return {{3, concat(v, ifs1(S))}} end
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
    -- ("p${^a[@]}": the word once per element in double quotes too)
    if type(v) == "table" then
      local rc = sp.rc if rc == nil then rc = opt(S, "rcexpandparam") end
      return {{4, v, rc = rc or nil}}
    end
    return {{3, v or ""}}
  end
  local split = sp.split if split == nil then split = opt(S, "shwordsplit") end
  if presplit then split = false end
  local glob = sp.glob if glob == nil then glob = not quoted and opt(S, "globsubst") end
  if glob and S.zdirs then
    v = perel(v, function(x)
      return (gsub(x, "^~([^/]+)", function(name) return S.zdirs[name] end))
    end)
  end
  -- (${^a}, RC_EXPAND_PARAM: the word is made once per element; Z.fields does it)
  local rc = sp.rc if rc == nil then rc = opt(S, "rcexpandparam") end
  if rc and type(v) == "table" and not split and not glob then
    return {{4, v, rc = true}}
  end
  if type(v) == "table" then
    if split then return {{5, v, glob = glob}} end
    local o = {} for _, x in ipairs(v) do if x ~= "" then o[#o + 1] = x end end
    if glob then local f = {} for i, x in ipairs(o) do if i > 1 then f[#f + 1] = {4, {"", ""}} end f[#f + 1] = {1, x} end
      return #f > 0 and f or {{4, {}}} end
    return {{4, o}}
  end
  if v == nil or v == "" then return {{4, {}}} end
  if split then return {{2, v, glob = glob}} end
  if glob then return {{1, v}} end
  return {{4, {v}}}
end

J.arith, J.flatten, J.mods, J.pmatch = arith, flatten, mods, pmatch
R.need("zsh_pat")
zpat = J.zp
R.need("zsh_glob")
-- commands of the grammar --------------------------------------------------------------------------------------
function Z.unknowncondition(S, name)
  say(S, "unknown condition: " .. name)
  X.exitnow(S, 2, {err = true})
end

-- { try } always { finally }: the second runs however the first ends (an error, return, exit, a signal)
function Z.always(S, body, fin)
  local ok, e = pcall(body, S)
  -- (the always block sees the status the try block left, a return's too; TRY_BLOCK_ERROR says whether it ended in an
  -- error)
  if not ok and type(e) == "table" and (e.k == "ret" or e.k == "exit") and tointeger(e.n) then S.st = e.n end
  local err = not ok and type(e) == "table" and (e.k == "abort" or e.err) and "1" or "0"
  local saved = S.vars.TRY_BLOCK_ERROR
  local writable = not (saved and saved.ro)
  if writable then S.vars.TRY_BLOCK_ERROR = {v = err} end
  local st = S.st
  local ok2, e2 = pcall(fin, S)
  local cleared = writable and err == "1" and X.scalar(S, "TRY_BLOCK_ERROR") == "0"
  S.vars.TRY_BLOCK_ERROR = saved
  if not ok2 then error(e2, 0) end
  if not ok and not cleared then error(e, 0) end
  S.st = st
end
function Z.count(S, w)
  local n = arith(S, w)
  return n
end
-- () { body } args: run at once, as a function of no name
function Z.anon(S, def, args)
  local a = args(S)
  local old = Z.definition(S, "(anon)")
  local last = a[#a] or ""
  def(S)
  table.insert(a, 1, "(anon)")
  local ok, e = pcall(X.simple, S, a, nil, nil, S.line)
  Z.install(S, "(anon)", old)
  S.lastarg = last
  if not ok then error(e, 0) end
end
-- autoload: the function's file on $fpath is its body (zsh style), or defines it (a file that only defines it)
-- an autoloaded function with no file on $fpath; zsh's completion and prompt systems are interactive
local NOLIB = {compinit = "the completion system", bashcompinit = "the completion system", compdef = "the completion system",
  promptinit = "prompt themes", compaudit = "the completion system"}
function Z.nofile(S, a)
  local name = a[1]
  if NOLIB[name] then refuse(S, name .. " (" .. NOLIB[name] .. ")") end
  Z.callerror(S, name .. ": function definition file not found", name)
  return 1
end
J.absolute = absolute
R.need("zsh_autoload")

J.escapes, J.pos1, J.quote, J.zarith = escapes, pos1, quote, arith
R.need("zsh_assign")
R.need("zsh_b")
return Z
