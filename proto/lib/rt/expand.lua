-- SPDX-License-Identifier: MIT
-- rt/expand.lua: word expansion (fragments, fields, IFS splitting, globs), patterns, parameters ${...},
-- assignments, and arithmetic (text compiled to a closure, cached). lib/runtime.lua loads it at start, where this
-- code was, so every state has these R functions.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local getv = R.getv
-- word expansion -----------------------------------------------------------
-- fragments: {1,text} literal unquoted; {2,text} unquoted expansion; {3,text} quoted; {4,list} "$@"; {5,list} unquoted
-- $@/$*
local function esc(s) return (s:gsub("[%*%?%[%]\\%-%^!]", "\\%0")) end
R.esc = esc
-- (zsh: its pattern characters ~ # < > too, so quoted text stays literal under EXTENDED_GLOB and in <->)
local function zesc(s) return (s:gsub("[%*%?%[%]\\%(%)|@!%+%-%^:%.=~#<>]", "\\%0")) end
local function besc(s) return (s:gsub("[%*%?%[%]\\%(%)|@!%+%-%^:%.=]", "\\%0")) end
-- bash: extglob operators too; : . = (no [:class:], [.x.], [=x=] made of quoted text)
local function unesc(s) return (s:gsub("\\(.)", "%1")) end
local function flat(fr)
  local nest
  for i = 1, #fr do
    if fr[i][1] == 6 then nest = true end
  end
  if not nest then return fr end
  local o = {}
  for i = 1, #fr do
    local f = fr[i]
    if f[1] == 6 then
      local g = flat(f[2])
      for j = 1, #g do o[#o + 1] = g[j] end
    else
      o[#o + 1] = f
    end
  end
  return o
end
-- a "..." group ({6,frags,true}) holding "$@" of no words, the rest of it empty, is nothing (bash)
local function atnone(g)
  local none = false
  local h = flat(g)
  for i = 1, #h do
    local x = h[i]
    local t = x[1]
    if t == 4 then
      if #x[2] > 0 then return false end
      none = true
    elseif t == 5 then
      if #x[2] > 0 then return false end
    elseif x[2] ~= "" then
      return false
    end
  end
  return none
end
function R.pword(S, n, op, colon, w, q)
  -- ${n-word} and friends with fragment provenance kept
  local v
  if n == "@" or n == "*" then
    if #S.pos > 0 then v = R.get(S, n) end
  else
    v = R.get(S, n)
  end
  local null = v == nil or (colon and v == "")
  -- (quoted, an empty result is still a field: "${x:+a}" with x empty is one empty argument)
  local function qw()
    local r = w(S)
    if q then table.insert(r, 1, {3, ""}) end
    return r
  end
  if op == "-" then
    if null then return qw() end
  elseif op == "+" then
    if null then return q and {{3, ""}} or {} end
    return qw()
  elseif op == "=" then
    if null then
      if not n:match("^[%a_][%w_]*$") then R.die(S, n .. ": bad variable name", 2) end
      v = R.str(S, w(S))
      R.set(S, n, v)
    end
  elseif null then
    local m = R.str(S, w(S))
    R.die(S, n .. ": " .. (m ~= "" and m or "parameter not set"), 2)
  end
  if n == "@" then return {{q and 4 or 5, S.pos}} end
  return {{q and 3 or 2, v}}
end
-- bash: a word is a pattern when it has * or ?, an extglob group, or a [ with its closing ] (a lone [ is text:
-- no failglob, no nullglob); \ quotes the next character
function R.ispat(p, ext)
  local i, n = 1, #p
  while i <= n do
    local c = p:sub(i, i)
    if c == "\\" then
      i = i + 2
    elseif c == "*" or c == "?" then
      return true
    elseif ext and c:find("[+@!]") and p:sub(i + 1, i + 1) == "(" then
      return true
    elseif c == "[" then
      -- (any ] after it: [] and [!] are patterns too)
      local j = i + 1
      -- (a / before the ] ends it: in a pathname the [ is text, bash)
      while j <= n do
        local d = p:sub(j, j)
        if d == "\\" then
          j = j + 2
        elseif d == "]" then
          return true
        elseif d == "/" then
          break
        elseif d == "[" and p:sub(j + 1, j + 1):find("[:.=]") then
          local e = p:find(p:sub(j + 1, j + 1) .. "]", j + 2, true)
          j = e and e + 2 or j + 1
        else
          j = j + 1
        end
      end
      i = i + 1
    else
      i = i + 1
    end
  end
  return false
end
-- glob(3) can return a bare file for a literal component after a wildcard (*/build/).
function R.shellglob(S, pat, flags)
  local g = vp.glob(pat, flags)
  if pat:sub(-1) ~= "/" or (S.dialect ~= "sh" and S.dialect ~= "bash") then return g end
  local dirs = {}
  for _, p in ipairs(g) do
    if p:sub(-1) == "/" then
      dirs[#dirs + 1] = p
    elseif (vp.stat(p) or {}).type == "d" then
      dirs[#dirs + 1] = p .. "/"
    end
  end
  return dirs
end
function R.fields(S, out, frags)
  local f1 = frags[1]
  if f1 and not frags[2] and f1[1] < 3 then
    local v = f1[2]
    local ifs = S.vars.IFS
    if ifs and ifs.n and S.bash then ifs = {v = getv(S, "IFS")} end
    if v ~= "" and (f1[1] == 1 or ifs == nil or ifs.v == " \t\n" or ifs.v == nil)
          and not v:find(f1[1] == 1 and "[%*%?%[]" or "[%s%*%?%[]")
          and not (S.bash and S.shopt.extglob and v:find("[+@!]%(")) then
      out[#out + 1] = v
      return out
    end
    if v == "[" and not ((getv(S, "IFS") or ""):find("[", 1, true)) then
      out[#out + 1] = v
      return out
    end
  end
  do
    local drop
    for i = 1, #frags do
      local f = frags[i]
      if f[1] == 6 and f[3] == true and atnone(f[2]) then drop = true end
    end
    if drop then
      local o = {}
      for i = 1, #frags do
        local f = frags[i]
        if not (f[1] == 6 and f[3] == true and atnone(f[2])) then o[#o + 1] = f end
      end
      frags = o
    end
  end
  frags = flat(frags)
  -- cur: list of {text,quoted}; present: field exists
  local cur, present = {}, false
  local function flush()
    if not present then return end
    local pat, plain, hasglob = {}, {}, false
    local ext = S.bash and S.shopt.extglob
    for i = 1, #cur do
      local f = cur[i]
      plain[i] = f[1]
      if f[2] then
        pat[i] = (S.bash and besc or esc)(f[1])
      else
        pat[i] = f[1]
        if f[1]:find("[%*%?%[]") or (ext and f[1]:find("[+@!]%(")) then hasglob = true end
      end
    end
    local pl = concat(plain)
    if not hasglob and ext and concat(pat):find("[+@!%*%?]%(") then hasglob = true end
    if hasglob and S.bash and not R.ispat(concat(pat), ext) then hasglob = false end
    if hasglob and not S.opts.noglob then
      local sh = S.bash and S.shopt
      local pt = concat(pat)
      -- (a GLOBIGNORE assignment set dotglob)
      local dot = sh and sh.dotglob and "." or nil
      local g
      if sh and R.bx.needwalk(S, pt) then
        g = R.bx.walkglob(S, pt, dot)
      else
        g = R.shellglob(S, pt, (dot or "") .. ((S.bash and not R.bx.ismb(S)) and "c" or ""))
      end
      if sh then g = R.bx.globpost(S, g, pt) end
      if #g > 0 then
        for i = 1, #g do out[#out + 1] = g[i] end
      elseif sh and sh.failglob then
        R.bx.say(S, "no match: " .. pl)
        error({k = "abort", n = 1}, 0)
      elseif not (sh and sh.nullglob) then
        out[#out + 1] = pl
      end
    else
      out[#out + 1] = pl
    end
    cur, present = {}, false
  end
  -- wsend: a field was just ended by IFS whitespace alone, at the end of an expansion: a non-whitespace IFS character
  -- that starts the next expansion belongs to the same delimiter (bash: "x " then "::y" is x, "", y)
  local wsend = false
  -- (lastsawn: the last list element ended with a non-whitespace IFS character: the boundary after it is no more)
  local lastsawn = false
  local function add(t, q)
    cur[#cur + 1] = {t, q}
    if q or t ~= "" then
      present = true
      wsend = false
      lastsawn = false
    end
  end
  -- lead: a list's words (unquoted $@, ${a[@]}); IFS whitespace that starts the word takes the separator after it
  -- into the same delimiter, where a string's would end an empty field (bash: " " and x with IFS=": " are one
  -- field, x; the string " :x" is two)
  local function split(s, lead)
    lastsawn = false
    local ifs = getv(S, "IFS")
    if ifs == nil then ifs = " \t\n" end
    if ifs == "" then
      if s ~= "" then add(s, false) end
      return
    end
    local ws, nws = {}, {}
    local mbm = S.bash and R.bx.ismb(S)
    -- (bash: IFS whitespace is any space character, carriage return, vertical tab and form feed too)
    do
      local k = 1
      while k <= #ifs do
        local c = R.chat(mbm, ifs, k)
        if c == " " or c == "\t" or c == "\n" or S.bash and (c == "\r" or c == "\v" or c == "\f") then
          ws[c] = true
        else
          nws[c] = true
        end
        k = k + #c
      end
    end
    local i, n = 1, #s
    local function isws(i) return ws[s:sub(i, i)] end
    -- (whitespace is one byte)
    local st = i
    while i <= n and isws(i) do
      i = i + 1
    end
    if i > st then
      local had = present or #cur > 0 or wsend
      flush()
      wsend = had or lead and not had
    end
    if wsend and i <= n then
      local c = R.chat(mbm, s, i)
      if nws[c] then
        i = i + #c
        while i <= n and isws(i) do
          i = i + 1
        end
        lastsawn = i > n
      end
      wsend = false
    end
    while i <= n do
      local a = i
      while i <= n do
        local c = R.chat(mbm, s, i)
        if ws[c] or nws[c] then break end
        i = i + #c
      end
      if i > a then add(s:sub(a, i - 1), false) end
      if i <= n then
        local sawn = false
        while i <= n and isws(i) do
          i = i + 1
        end
        if i <= n then
          local c = R.chat(mbm, s, i)
          if nws[c] then
            sawn = true
            i = i + #c
            while i <= n and isws(i) do
              i = i + 1
            end
          end
        end
        if sawn then present = true end
        flush()
        wsend = not sawn
        lastsawn = sawn
      end
    end
  end
  for i = 1, #frags do
    local f = frags[i]
    local t, v = f[1], f[2]
    if t == 1 then
      add(v, false)
    elseif t == 3 then
      add(v, true)
    elseif t == 2 then
      split(v)
    elseif t == 4 then
      for j = 1, #v do
        if j > 1 then
          present = true
          flush()
        end
        add(v[j], true)
      end
      if #v == 0 and f[3] == nil then
      end
    else
      local c1 = (S.bash or S.dialect == "sh") and #v > 1 and getv(S, "IFS")
      c1 = c1 and R.ifs1(S, c1)
      -- Keep the separators across empty elements, including when IFS starts with whitespace: with " :",
      -- the list ":", "", ":" splits like ":  :" and yields two empty fields.
      if c1 and c1 ~= "" then
        split(concat(v, c1), true)
      else
        for j = 1, #v do
          if j > 1 then
            flush()
            wsend = not lastsawn
          end
          split(v[j], j == 1)
        end
      end
    end
  end
  flush()
  return out
end
-- a list where one string is wanted: joined with spaces; bash joins an unquoted $* or ${a[*]} with IFS's first
-- character
-- (f[3]: $*, joined with IFS's first character where it is not split: an assignment, a case word, a pattern; sh and
-- bash)
local function jl(S, f)
  if f[3] and (S.bash or S.dialect == "sh") then
    local ifs = R.get(S, "IFS")
    return concat(f[2], R.ifs1(S, ifs))
  end
  return concat(f[2], " ")
end
function R.str(S, frags)
  frags = flat(frags)
  local o = {}
  for i = 1, #frags do
    local f = frags[i]
    if f[1] >= 4 then
      o[i] = jl(S, f)
    else
      o[i] = f[2]
    end
  end
  return concat(o)
end
-- the replacement of ${x/p/r}: quoted text has \ and & escaped, so an unquoted & alone stands for the match
-- (bash without patsub_replacement: the text as it is)
function R.rep(S, frags)
  frags = flat(frags)
  if S.bash and S.shopt and S.shopt.patsub_replacement == false then return R.str(S, frags) end
  local o = {}
  for i = 1, #frags do
    local f = frags[i]
    local v = f[1] >= 4 and jl(S, f) or f[2]
    if f[1] == 3 or f[1] == 4 then
      o[i] = (v:gsub("[\\&]", "\\%0"))
    else
      o[i] = v
    end
  end
  return concat(o)
end
-- (third result: whether any of it was quoted)
function R.pat(S, frags, cs)
  frags = flat(frags)
  local o = {}
  local e = S.zsh and zesc or S.bash and besc or esc
  local anc
  local hq = false
  for i = 1, #frags do
    local f = frags[i]
    if f[1] == 3 or f[1] == 4 then hq = true end
    -- (case's "$@": its first word; with IFS empty or unset, the words joined by spaces, bash)
    if cs and f[1] == 4 and not f[3] and type(f[2]) == "table" and #f[2] >= 2 and (getv(S, "IFS") or "") ~= "" then
      o[i] = e(f[2][1])
      break
    end
    local v = f[1] >= 4 and jl(S, f) or f[2]
    if f[1] == 3 or f[1] == 4 then
      o[i] = e(v)
    else
      o[i] = v
    end
    if anc == nil and v ~= "" then
      anc = (f[1] == 1 or f[1] == 2 or f[1] == 5) and v:match("^[#%%]") or false
    end
  end
  return concat(o), anc or nil, hq
end
-- an assignment's value: a list an operator made (${a[@]#p}, ${!x@}) is joined with IFS's first character, as bash does
-- (IFS empty: a [@] list is joined with spaces all the same)
local function opsep(S, f)
  local c = R.ifs1(S, R.get(S, "IFS"))
  if c == "" and not f[3] then return " " end
  return c
end
function R.astr(S, frags)
  frags = flat(frags)
  local o = {}
  for i = 1, #frags do
    local f = frags[i]
    if f[1] >= 4 then
      o[i] = (f.op and S.bash) and concat(f[2], opsep(S, f)) or jl(S, f)
    else
      o[i] = f[2]
    end
  end
  return concat(o)
end
function R.pos(S) return S.pos end
function R.tilde(S, u, arg)
  local get = S.bash and R.bx.scalar or R.get
  if arg and S.opts.posix then return "~" .. u end
  if u == "" then return get(S, "HOME") or (S.bash and vp.homedir()) or "~" end
  -- bash: HOME unset, the user's home from the password database
  if S.bash and (u == "+" or u == "-") then return get(S, u == "+" and "PWD" or "OLDPWD") or "~" .. u end
  -- bash: ~+ $PWD, ~- $OLDPWD
  if S.bash and u:match("^[+-]?%d+$") then return R.bx.tildedir(S, u) or "~" .. u end
  -- bash: the directory stack
  return vp.homedir(u) or "~" .. u
end
-- (bash, with no command left: each assignment traced as it is made)
function R.setall(S, l)
  for i = 1, #l do
    local v = l[i][2]
    if type(v) == "function" then v = v(S) end
    if S.bash and S.opts.xtrace and type(v) == "string" then R.bx.xtasg(S, l[i][1], v) end
    R.set(S, l[i][1], v)
  end
end
function R.assigns(S, l)
  local sv, o = {}, {}
  for i = 1, #l do
    local n = l[i][1]
    local v = l[i][2]
    if type(v) == "function" then v = v(S) end
    o[i] = {n, v}
    if sv[n] == nil then sv[n] = S.vars[n] or false end
    S.vars[n] = {v = v, x = true}
  end
  for n, v in pairs(sv) do S.vars[n] = v or nil end
  return o
end
-- ${n op word}: w is a thunk returning string/pattern. Returns string or nil->use word fragments
function R.param(S, n, op, colon, w, size)
  local v
  if n == "@" or n == "*" then
    v = R.get(S, n)
  else
    v = R.get(S, n)
  end
  local null = v == nil or (colon and v == "")
  if op == "-" then
    if null then return w(S) end
    return v
  elseif op == "=" then
    if null then
      if not n:match("^[%a_][%w_]*$") then R.die(S, n .. ": bad variable name", 2) end
      v = w(S)
      R.set(S, n, v)
    end
    return v
  elseif op == "?" then
    if null then
      local m = w(S)
      R.die(S, n .. ": " .. (m ~= "" and m or "parameter not set"), 2)
    end
    return v
  elseif op == "+" then
    if null then return "" end
    return w(S)
  end
  if v == nil then
    if S.opts.nounset then R.die(S, n .. ": parameter not set", 2) end
    if op == "slice" or op == "replace" then return "" end
    v = ""
  end
  if op == "replace" then return w(S, v) end
  if op == "slice" then return R.bx.slice(S, v, w(S), size) end
  if op == "len" then
    local loc = getv(S, "LC_ALL")
    if not loc or loc == "" then loc = getv(S, "LC_CTYPE") end
    if not loc or loc == "" then loc = getv(S, "LANG") end
    if not loc or loc == "" or loc == "C" or loc == "POSIX" then return tostring(#v) end
    return tostring(utf8.len(v) or #v)
  end
  return R.trimv(v, op, w(S))
end
function R.trimv(v, op, p)
  if op == "#" then
    for i = 0, #v do
      if vp.fnmatch(p, v:sub(1, i)) then return v:sub(i + 1) end
    end
  elseif op == "##" then
    for i = #v, 0, -1 do
      if vp.fnmatch(p, v:sub(1, i)) then return v:sub(i + 1) end
    end
  elseif op == "%" then
    for i = #v, 0, -1 do
      if vp.fnmatch(p, v:sub(i + 1)) then return v:sub(1, i) end
    end
  elseif op == "%%" then
    for i = 0, #v do
      if vp.fnmatch(p, v:sub(i + 1)) then return v:sub(1, i) end
    end
  end
  return v
end
-- ${@#pat} and ${*#pat}: the operator applies to each positional parameter; the fields stay apart
-- "$@" style (tag 4), unquoted (tag 5), "${*#pat}" joined by the first IFS character (tag 3)
function R.ptrim(S, n, op, w, q)
  local l = {}
  if #S.pos > 0 then
    local p = w(S)
    for i = 1, #S.pos do l[i] = R.trimv(S.pos[i], op, p) end
  end
  if n == "@" then return {q and 4 or 5, l} end
  if q then return {3, concat(l, R.ifs1(S, getv(S, "IFS")))} end
  return {5, l, true}
end
function R.case(S, w, p) return vp.fnmatch(p, w) end

-- arithmetic: text -> closure, cached -------------------------------------
local acache, acount = {}, 0
local evaluate
local function acompile(src)
  local i = 1
  local function ws() i = src:find("[^ \t\n]", i) or #src + 1 end
  local function peek(s)
    ws()
    return src:sub(i, i + #s - 1) == s
  end
  local expr
  local function fail(m) error({k = "arith", m = m}, 0) end
  local function num(S, v, d)
    if v == nil or v == "" then return 0 end
    local x = tostring(v):match("^%s*(.-)%s*$")
    local sg = 1
    local y = x:match("^%-(.*)")
    if y then
      sg = -1
      x = y
    else
      y = x:match("^%+(.*)")
      if y then x = y end
    end
    if x:match("^0%d+$") and x:find("[89]") then fail("invalid number: " .. v) end
    if x:match("^0[xX]%x+$") then
      return sg * math.tointeger(tonumber(x))
    elseif x:match("^0[0-7]*$") then
      return sg * (tonumber(x, 8) or 0)
    elseif x:match("^%d+$") then
      -- An explicit base keeps conversion in integer arithmetic even beyond INT64_MAX.
      return sg * tonumber(x, 10)
    end
    if d > 20 then fail("variable recursion too deep: " .. v) end
    return evaluate(S, tostring(v), d + 1)
  end
  local function update(name, op, post)
    local step = op == "++" and 1 or -1
    return function(S, d)
      local v = R.get(S, name)
      if v == nil and S.opts.nounset then R.die(S, name .. ": parameter not set", 2) end
      local old = num(S, v, d)
      R.set(S, name, tostring(old + step))
      return post and old or old + step
    end
  end
  local function prim()
    ws()
    local c = src:sub(i, i)
    if c == "(" then
      i = i + 1
      local e = expr(0)
      ws()
      if src:sub(i, i) ~= ")" then fail() end
      i = i + 1
      return e
    end
    local sign = src:sub(i, i + 1)
    if sign == "++" or sign == "--" then
      local name, after = src:match("^%s*([%a_][%w_]*)()", i + 2)
      if name then
        i = after
        return update(name, sign, false)
      end
    end
    if c == "-" or c == "+" or c == "!" or c == "~" then
      i = i + 1
      local e = prim()
      if c == "-" then
        return function(S, d) return -e(S, d) end
      elseif c == "+" then
        return e
      elseif c == "!" then
        return function(S, d) return e(S, d) == 0 and 1 or 0 end
      else
        return function(S, d) return ~e(S, d) end
      end
    end
    local base, digits, after = src:match("^([1-9]%d*)#(%w+)()", i)
    if base then
      base = tonumber(base)
      if base < 2 or base > 36 then fail() end
      local n = tonumber(digits, base)
      if not n then fail() end
      i = after
      return function() return n end
    end
    local t = src:match("^%d%w*", i)
    if t then
      i = i + #t
      if not (t:match("^0[xX]%x+$") or t:match("^%d+$")) then fail() end
      local n = num(nil, t)
      return function() return n end
    end
    t = src:match("^[%a_][%w_]*", i)
    if not t then fail() end
    i = i + #t
    ws()
    local a3, a2 = src:sub(i, i + 2), src:sub(i, i + 1)
    local op
    if a2 == "++" or a2 == "--" then
      i = i + 2
      return update(t, a2, true)
    end
    if a3 == "<<=" or a3 == ">>=" then
      op = a3
    elseif a2:match("^[%+%-%*/%%&|%^]=$") then
      op = a2
    elseif src:sub(i, i) == "=" and a2 ~= "==" then
      op = "="
    end
    if op then
      i = i + #op
      local e = expr(1)
      local o = op:sub(1, -2)
      local f = o ~= "" and R.aop[o]
      return function(S, d)
        local r = e(S, d)
        if f then r = f(num(S, R.get(S, t), d), r) end
        R.set(S, t, tostring(r))
        return r
      end
    end
    return function(S, d)
      local v = R.get(S, t)
      if v == nil and S.opts.nounset then R.die(S, t .. ": parameter not set", 2) end
      return num(S, v, d)
    end
  end
  local prec = {
    ["||"] = 2, ["&&"] = 3, ["|"] = 4, ["^"] = 5, ["&"] = 6, ["=="] = 7, ["!="] = 7, ["<"] = 8, [">"] = 8, ["<="] = 8,
    [">="] = 8, ["<<"] = 9, [">>"] = 9, ["+"] = 10, ["-"] = 10, ["*"] = 11, ["/"] = 11, ["%"] = 11
  }
  local function op()
    ws()
    local a = src:sub(i, i + 1)
    if prec[a] then return a end
    a = src:sub(i, i)
    if prec[a] then return a end
  end
  function expr(min)
    local l = prim()
    while true do
      local o = op()
      if o and prec[o] >= math.max(min, 2) then
        i = i + #o
        local r = expr(prec[o] + 1)
        local a = l
        local f = R.aop[o]
        if o == "&&" then
          l = function(S, d) return a(S, d) ~= 0 and r(S, d) ~= 0 and 1 or 0 end
        elseif o == "||" then
          l = function(S, d) return (a(S, d) ~= 0 or r(S, d) ~= 0) and 1 or 0 end
        else
          l = function(S, d)
            local x = a(S, d)
            return f(x, r(S, d))
          end
        end
      elseif min == 0 and peek(",") then
        i = i + 1
        local first, nextval = l, expr(1)
        l = function(S, d)
          first(S, d)
          return nextval(S, d)
        end
      elseif peek("?") and min <= 1 then
        i = i + 1
        local a = l
        local y = expr(0)
        ws()
        if src:sub(i, i) ~= ":" then fail() end
        i = i + 1
        local z = expr(1)
        l = function(S, d)
          if a(S, d) ~= 0 then
            return y(S, d)
          else
            return z(S, d)
          end
        end
      else
        return l
      end
    end
  end
  ws()
  if i > #src then return function() return 0 end end
  local e = expr(0)
  ws()
  if i <= #src then fail() end
  return e
end
local function tdiv(a, b)
  if b == 0 then error({k = "arith", m = "division by zero"}, 0) end
  if b == -1 then return -a end
  local q = a // b
  if q < 0 and q * b ~= a then q = q + 1 end
  return q
end
local function b(x) return x and 1 or 0 end
R.aop = {
  ["+"] = function(a, c) return a + c end,
  ["-"] = function(a, c) return a - c end,
  ["*"] = function(a, c) return a * c end,
  ["/"] = tdiv,
  ["%"] = function(a, c) return a - tdiv(a, c) * c end,
  ["<<"] = function(a, c) return a << (c & 63) end,
  [">>"] = function(a, c)
    c = c & 63
    local r = a >> c
    if a < 0 and c > 0 then r = r | ~(-1 >> c) end
    return r
  end,
  ["&"] = function(a, c) return a & c end,
  ["|"] = function(a, c) return a | c end,
  ["^"] = function(a, c) return a ~ c end,
  ["=="] = function(a, c) return b(a == c) end,
  ["!="] = function(a, c) return b(a ~= c) end,
  ["<"] = function(a, c) return b(a < c) end,
  [">"] = function(a, c) return b(a > c) end,
  ["<="] = function(a, c) return b(a <= c) end,
  [">="] = function(a, c) return b(a >= c) end
}
function evaluate(S, src, d)
  local f = acache[src]
  if not f then
    local ok
    ok, f = pcall(acompile, src)
    if not ok then error({k = "arith", syntax = src}, 0) end
    if acount >= 4096 then acache, acount = {}, 0 end
    acount = acount + 1
    acache[src] = f
  end
  return f(S, d)
end
function R.arith(S, src, d, soft)
  local ok, r = pcall(evaluate, S, src, d or 0)
  if ok then return r end
  if type(r) == "table" and r.k ~= "arith" then error(r, 0) end
  local msg = type(r) == "table" and r.m or "invalid expression: " .. src
  if type(r) == "table" and r.syntax then
    msg = "arithmetic syntax error: " .. r.syntax
  else
    msg = "arithmetic: " .. msg
  end
  if soft then return nil, msg end
  R.die(S, msg, 2)
end
