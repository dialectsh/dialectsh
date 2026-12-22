-- SPDX-License-Identifier: MIT
-- rt/expand.lua: word expansion (fragments, fields, IFS splitting, globs), patterns, parameters ${...},
-- assignments and arithmetic dispatch (see sh_arith.lua). lib/runtime.lua loads it at start, where this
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
-- Only source words introduce extended pathname patterns. Text from
-- parameter splitting may still contain ordinary shell wildcards.
function R.shext(S, p)
  return S.dialect == "sh" and p:find("(", 1, true) and p:find("[*@+!?]%(")
end
local function unesc(s) return (s:gsub("\\(.)", "%1")) end
-- In an unquoted Bash alternative with nonempty IFS, join $@ and
-- ${array[@]} with spaces before splitting. Leave $* and quoted lists alone.
function R.join_alt_lists(frags)
  for i, f in ipairs(frags) do
    if f[1] == 6 and not f[3] then
      R.join_alt_lists(f[2])
    elseif f[1] == 5 and not f[3] then
      frags[i] = {2, concat(f[2], " ")}
    end
  end
end
local function flat(fr)
  -- A lone expansion already owns its list. Only siblings need merging.
  while #fr == 1 do
    if fr[1][1] ~= 6 then return fr end
    fr = fr[1][2]
  end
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
-- R.pwstr(S, n, op, colon, w): R.str(S, R.pword(S, n, op, colon, w, q)) for op - or + and a name other than @ and *,
-- without the lists (R.str of the word's list is the same with or without pword's leading empty quoted part)
function R.pwstr(S, n, op, colon, w)
  local v = R.get(S, n)
  local null = v == nil or (colon and v == "")
  if op == "-" then
    if not null then return v end
  elseif null then
    return ""
  end
  return R.str(S, w(S))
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
local function declaration(a)
  if a[1] ~= "command" and a[1] ~= "builtin" then return false end
  local i = 1
  while a[i] == "command" or a[i] == "builtin" do
    i = i + 1
    if a[i] == "--" then i = i + 1 end
  end
  return a[i] == "export" or a[i] == "readonly" or a[i] == "local" or a[i] == "typeset" or a[i] == "integer"
end
-- R.field1(S, out, kind, v): R.fields(S, out, {{kind, v}}) for one expansion of kind 1 or 2, without its tables
-- where the value needs no splitting or globbing (as R.fields's first short cut decides)
function R.field1(S, out, k, v)
  local ifs = S.vars.IFS
  if v ~= "" and not S.bash and (ifs == nil or ifs.v == " \t\n" or ifs.v == nil and not ifs.n)
        and not v:find(k == 1 and "[%*%?%[]" or "[%s%*%?%[]") and not (k == 1 and S.dialect == "sh" and R.shext(S, v)) then
    out[#out + 1] = v
    return out
  end
  return R.fields(S, out, {{k, v}})
end
function R.fields(S, out, frags, assignment)
  -- A computed prefix may resolve to command or builtin. Both pass
  -- declaration semantics through to its arguments. A bare $cmd uses
  -- normal field splitting even when its value is export or readonly.
  if assignment and declaration(out) then
    local text = R.str(S, frags)
    if type(assignment) == "string" then
      text = assignment .. "=" .. (R.get(S, assignment) or "") .. text:sub(#assignment + 3)
    end
    out[#out + 1] = text
    return out
  end
  local f1 = frags[1]
  if f1 and not frags[2] and f1[1] < 3 then
    local v = f1[2]
    local ifs = S.vars.IFS
    if ifs and ifs.n and S.bash then ifs = {v = getv(S, "IFS")} end
    if v ~= "" and (f1[1] == 1 or ifs == nil or ifs.v == " \t\n" or ifs.v == nil)
          and not v:find(f1[1] == 1 and "[%*%?%[]" or "[%s%*%?%[]")
          and not (f1[1] == 1 and S.dialect == "sh" and R.shext(S, v))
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
    local shext
    if S.dialect == "sh" then
      for _, f in ipairs(cur) do
        if f[3] and R.shext(S, f[1]) then shext, ext = true, true break end
      end
    end
    for i = 1, #cur do
      local f = cur[i]
      plain[i] = f[1]
      if f[2] then
        pat[i] = ((S.bash or shext) and besc or esc)(f[1])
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
      local charwild = S.dialect == "sh" and pt:find("[%?%[]") and R.bx.ismb(S)
      -- A wildcard must not turn a hidden-file glob into a traversal of
      -- the parent directory. Walk such components before visiting children.
      local dotwild = S.dialect == "sh" and ("/" .. pt):find("/%.[^/]*[%*%?%[]")
      if shext or charwild or dotwild or sh and R.bx.needwalk(S, pt) then
        g = R.bx.walkglob(S, pt, dot, shext)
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
  local function add(t, q, literal)
    cur[#cur + 1] = {t, q, literal}
    if q or t ~= "" then
      present = true
      wsend = false
      lastsawn = false
    end
  end
  -- lead: a list's words (unquoted $@, ${a[@]}); IFS whitespace that starts the word takes the separator after it
  -- into the same delimiter, where a string's would end an empty field (bash: " " and x with IFS=": " are one
  -- field, x; the string " :x" is two)
  -- Zsh splits command output and SH_WORD_SPLIT parameters independently
  -- of filename generation. A parameter may override GLOB_SUBST with ~.
  local function split(s, lead, glob)
    if S.zsh and glob == nil then glob = R.bx.Z.opt(S, "globsubst") end
    lastsawn = false
    local ifs = getv(S, "IFS")
    if ifs == nil then ifs = " \t\n" end
    if ifs == "" then
      if s ~= "" then add(s, glob == false) end
      return
    end
    local ws, nws = {}, {}
    local mbm = R.ifsmb(S, ifs)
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
      if i > a then add(s:sub(a, i - 1), glob == false) end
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
      add(v, false, true)
    elseif t == 3 then
      add(v, true)
    elseif t == 2 then
      split(v, false, f.glob)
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
        split(concat(v, c1), true, f.glob)
      else
        for j = 1, #v do
          if j > 1 then
            flush()
            wsend = not lastsawn
          end
          split(v[j], j == 1, f.glob)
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
  if #frags == 1 and frags[1][1] < 4 and type(frags[1][2]) == "string" then
    return frags[1][2]
  end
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
  local f1 = frags[1]
  -- (one unquoted part: the text as it is)
  if not frags[2] and f1 and (f1[1] == 1 or f1[1] == 2) then
    local v = f1[2]
    return v, v ~= "" and v:match("^[#%%]") or nil, false
  end
  frags = flat(frags)
  local o = {}
  local e = S.zsh and zesc or (S.bash or S.dialect == "sh") and besc or esc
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
  if #frags == 1 and frags[1][1] < 4 and type(frags[1][2]) == "string" then
    return frags[1][2]
  end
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
  if arg and (S.opts.posix or S.zsh and not R.bx.Z.opt(S, "magicequalsubst")) then return "~" .. u end
  if u == "" then return get(S, "HOME") or (S.bash and vp.homedir()) or "~" end
  -- bash: HOME unset, the user's home from the password database
  if (S.bash or S.dialect == "sh") and (u == "+" or u == "-") then
    return get(S, u == "+" and "PWD" or "OLDPWD") or "~" .. u
  end
  if S.bash and u:match("^[+-]?%d+$") then return R.bx.tildedir(S, u) or "~" .. u end
  -- bash: the directory stack
  if S.zsh and u:sub(1, 1) == "[" then return R.need("zsh_prompt").resolve(S, u) end
  if S.zdirs and S.zdirs[u] then return S.zdirs[u] end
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
local function restore_prefix(S, saved)
  for n, v in pairs(saved) do S.vars[n] = v or nil end
end
function R.assigns(S, l)
  -- A prefix binding only needs to be visible to later expansions.
  -- With a single literal assignment the generated list is already complete.
  if #l == 1 and type(l[1][2]) ~= "function" then return l end
  local sv, o = {}, {}
  for i = 1, #l do
    local n = l[i][1]
    local v = l[i][2]
    if type(v) == "function" then
      if i > 1 and S.dialect == "sh" then
        -- A failed expansion can run an EXIT trap. It must see the
        -- original bindings, even when the command never starts.
        local ok, value = pcall(v, S)
        if not ok then
          restore_prefix(S, sv)
          error(value, 0)
        end
        v = value
      else
        v = v(S)
      end
    end
    o[i] = {n, v}
    if i < #l then
      if sv[n] == nil then sv[n] = S.vars[n] or false end
      S.vars[n] = {v = v, x = true}
    end
  end
  restore_prefix(S, sv)
  return o
end
-- ${n op word}: w is a thunk returning string/pattern. Returns string or nil->use word fragments
function R.param(S, n, op, colon, w, size)
  local v = R.get(S, n)
  if op == "+=" then
    if S.vars[n] and S.vars[n].ibase then
      local old = S.vars[n].ivalue or 0
      return tostring(old + R.arith(S, w))
    end
    return (v or "") .. w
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
  if op == "columns" then return R.need("sh_typeset").columns(S, v) end
  if op == "len" then
    if not v:find("[\128-\255]") or not R.bx.ismb(S) then return tostring(#v) end
    return tostring(utf8.len(v) or #v)
  end
  return R.trimv(v, op, w(S), S)
end
-- In a Korn trim expression an unquoted (a|b) is short for @(a|b).
-- Keep ordinary parentheses and separators such as ${line#*|} literal.
local function trim_groups(p)
  if not p:find("(", 1, true) or not p:find("|", 1, true) then return p end
  local groups, starts, i = {}, {}, 1
  while i <= #p do
    local ch = p:sub(i, i)
    if ch == "\\" then
      i = i+1
    elseif ch == "[" then
      i = p:find("]", i+1, true) or i
    elseif ch == "(" then
      groups[#groups+1] = {start=i}
    elseif ch == "|" and #groups > 0 then
      groups[#groups].alternatives = true
    elseif ch == ")" and #groups > 0 then
      local group = table.remove(groups)
      local j = group.start
      if group.alternatives and not (j > 1 and p:sub(j-1,j-1):find("[+*@!?]")) then
        starts[j] = true
      end
    end
    i = i+1
  end
  return (p:gsub("()%(", function(at) return starts[at] and "@(" or "(" end))
end
-- Both shell frontends can cut at a literal ASCII separator without
-- enumerating candidate prefixes and suffixes, even in UTF-8 text.
local function trimsep(v, op, sep, left)
  local i
  if op == "#" or op == "%%" then
    i = v:find(sep, 1, true)
  else
    local rev = string.reverse(v):find(sep, 1, true)
    if rev then i = #v + 1 - rev end
  end
  if not i then return v end
  if left then return v:sub(i + 1) end
  return v:sub(1, i - 1)
end
R.trimsep = trimsep

function R.trimv(v, op, p, S)
  if S and S.dialect == "sh" then
    if #p == 2 then
      local left = op == "#" or op == "##"
      local sep = left and p:match("^%*(.)$") or not left and p:match("^(.)%*$")
      if sep and not sep:find("[%*%?%[%(\\\128-\255]") then
        return trimsep(v, op, sep, left)
      end
    end
    p = trim_groups(p)
    if S.opts.utf8 or R.shext(S, p) then return R.bx.trim(S, v, op, p) end
  end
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
    for i = 1, #S.pos do l[i] = R.trimv(S.pos[i], op, p, S) end
  end
  if n == "@" then return {q and 4 or 5, l} end
  if q then return {3, concat(l, R.ifs1(S, getv(S, "IFS")))} end
  return {5, l, true}
end
function R.case(S, w, p)
  if R.shext(S, p) then return R.bx.patmatch(S, p, w, true) end
  -- Keep sh's byte-oriented character classes for ASCII patterns.
  local charwild = p:find("?", 1, true) or p:find("%[[^%]]*[\128-\255]")
  if S.dialect == "sh" and charwild and w:find("[\128-\255]") then
    return R.bx.patmatch(S, p, w)
  end
  return vp.fnmatch(p, w)
end

-- arithmetic: text -> closure, cached -------------------------------------
-- Shell literals of the form base#digits. Above base 36, case matters.
function R.basedint(base, digits)
  local alphabet = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ@_"
  if base <= 36 then digits = digits:lower() end
  local value = 0
  for i = 1, #digits do
    local c = digits:sub(i, i)
    if c == "#" then return nil, i == 1 and "invalid integer constant" or "invalid number" end
    local n = alphabet:find(c, 1, true)
    if not n or n > base then return nil, "value too great for base" end
    value = value * base + (n - 1)
  end
  return value
end

-- Integer exponentiation by squaring for nonnegative exponents.
function R.intpow(a, b)
  local result = 1
  while b > 0 do
    if b & 1 == 1 then result = result * a end
    a = a * a
    b = b >> 1
  end
  return result
end
-- Keep a stable ABI entry even when a strand loads arithmetic after startup.
local arith
function R.arith(S, src, d, soft)
  if not arith then arith = R.need("sh_arith").arith end
  return arith(S, src, d, soft)
end
