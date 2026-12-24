-- SPDX-License-Identifier: MIT
-- rt/bash_declare.lua: variable declarations and unset.
local R, vp = R, vp
local X = R.need("bash")
local BB = X.BB
local sort = table.sort
local sub, find, match = string.sub, string.find, string.match
local say, isname = X.say, X.isname
local Options = R.need("bash_options")
local pf = Options.pf
local toomany = Options.toomany
local out = Options.out
local opton = Options.opton
local setopt = Options.setopt

-- Compound assignments are checked while expanding words. A readonly global
-- that a local would shadow is diagnosed again by the declaration builtin.
function X.arrayreadonly(S, n, args, localvar, caller)
  local prefix = ""
  if localvar then
    if not S.frames or not S.frames[#S.frames] then return end
    for _, frame in ipairs(S.frames) do
      if frame[n] ~= nil then return end
    end
    if args[1] == "local" then prefix = tostring(caller) .. ": " end
  elseif args[1] == "readonly" and caller then
    for i = 2, #args - 1 do
      if match(args[i], "^%-%a*[aA]") then prefix = caller .. ": " end
    end
  end
  say(S, prefix .. n .. ": readonly variable")
  if not localvar then error({k = "abort", n = 1}, 0) end
end

-- declarations -------------------------------------------------------------------------------------
local function curframe(S)
  return S.frames[#S.frames]
end
-- make n local to the current function (dynamic scope: the old record comes back at return)
local function mklocal(S, n)
  local fr = curframe(S)
  if fr[n] == nil then
    -- (a local PATH empties the command hash, as an assignment to it does)
    if n == "PATH" then
      S.hashed = nil
    end
    local o = S.vars[n]
    local t = o and o.tmp
    if t and t.fn and t.depth + 1 == S.depth and t.sv[n] ~= nil then
      fr[n] = t.sv[n]
      t.sv[n] = nil
      o.tmp = nil
      -- The first unset keeps the export flag of a function prefix assignment.
      o.fromtemp = true
      return true
    end
    -- a temporary assignment of a command around this one (eval, source, a calling function): the local starts
    -- with its value. One made in this function (v=t eval 'local v') is undone with it: the function's return
    -- gives back what was there before it, never the temporary value
    -- (posix mode: one that stays is the variable itself)
    if t and t.keep and t.depth == S.depth then
      return false
    end
    -- (one given to this declaration itself: the local takes it over, exported as it is; its end gives back nothing
    -- then, bash)
    if t and t.sv[n] ~= nil and t.depth == S.depth and (t.cmd == "local" or t.cmd == "declare" or t.cmd == "typeset") then
      fr[n] = t.sv[n] or false
      t.sv[n] = nil
      S.vars[n] = {v = o.v, x = o.x}
      return true
    end
    -- (exported as the temporary one is, bash)
    if t and t.sv[n] ~= nil then
      fr[n] = t.depth == S.depth and (t.sv[n] or false) or o
      S.vars[n] = {v = o.v, x = o.x}
      return true
    end
    fr[n] = S.vars[n] or false
    -- a fresh unset variable; an exported one stays exported (its local value goes to children)
    S.vars[n] = {decl = true}
    if o and o.x then
      S.vars[n].x = true
    end
    -- (an unset POSIXLY_CORRECT: posix mode off while it lasts, bash)
    if n == "POSIXLY_CORRECT" then
      X.posixsync(S)
    end
    return true
  end
  -- local again under a temporary assignment made in this function: a local of its own then (unset leaves it
  -- unset; the temporary assignment's end gives back the one before)
  local o = S.vars[n]
  local t = o and o.tmp
  if t and t.depth == S.depth and t.sv[n] ~= nil then
    S.vars[n] = {v = o.v}
  end
  return false
end
-- kind: export or readonly listing: in posix mode an export or readonly command
local function printvar(S, n, r, kind)
  if kind and S.opts.posix then
    -- (only an array's -a or -A is kept)
    local f = X.declform(S, n, r)
    local fl, rest = match(f, "^declare (%S+) (.*)$")
    local ar = fl and match(fl, "[aA]")
    out(kind .. " " .. (ar and "-" .. ar .. " " or "") .. (rest or f) .. "\n")
    return
  end
  out(X.declform(S, n, r) .. "\n")
end
local DECLF = {
  c = true,
  a = true,
  A = true,
  i = true,
  l = true,
  u = true,
  r = true,
  x = true,
  t = true,
  n = true,
  g = true,
  f = true,
  F = true,
  p = true,
  I = true
}
local function declare(S, a, kind)
  local name = a[1]
  local on, off = {}, {}
  if kind == "local" and not curframe(S) then
    say(S, "local: can only be used in a function")
    return 1
  end
  local i = 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      i = i + 1
      break
    end
    local s, fl = match(x, "^([-+])(.+)$")
    if not s then
      break
    end
    for c in fl:gmatch(".") do
      if not DECLF[c] then
        say(S, name .. ": " .. s .. c .. ": invalid option")
        vp.write(2, name .. ": usage: "
          .. (kind == "local" and "local [option] name[=value] ...\n" or name .. " [-aAfFgiIlnrtux] "
          .. (kind == "typeset" and "name[=value] ..." or "[name[=value] ...]")
          .. " or " .. name .. " -p [-aAfFilnrtux] [name ...]\n"))
        return 2
      end
      if s == "-" then
        on[c] = true
      else
        off[c] = true
      end
    end
    i = i + 1
  end
  if kind == "export" then
    on.x = true
  end
  if kind == "readonly" then
    on.r = true
  end
  if off.p then
    on.p = true
    off.p = nil
  end
  local lon = {}
  -- (what a listing is filtered by: the - ones, whatever + says)
  for c in pairs(on) do
    lon[c] = true
  end
  -- (-x +x: bash leaves it off)
  for c in pairs(off) do
    on[c] = nil
  end
  if on.n and (on.a or on.A) then
    on.n = nil
  end
  local args = table.move(a, i, #a, 1, {})
  -- (alone: nothing listed)
  if lon.a and lon.A then
    if #args > 0 then
      say(S, name .. ": -a: invalid option")
      return 2
    end
    return 0
  end
  -- functions
  if on.f or on.F then
    local function attrs(n)
      return ((S.fro or {})[n] and "r" or "") .. ((S.ftrace or {})[n] and "t" or "") .. ((S.fexp or {})[n] and "x" or "")
    end
    local bad = lon.n and "n" or lon.i and "i" or lon.a and "a" or lon.A and "A"
    if not S.zsh and bad and not on.p then
      if #args == 0 then return 0 end
      say(S, name .. ": -" .. bad .. ": invalid option")
      return 1
    end
    if #args == 0 then
      -- -x/-r/-t pick the functions with that attribute; each is followed by its attributes
      local k = {}
      for n in pairs(S.funcs) do
        local at = attrs(n)
        if not ((on.x and not at:find("x")) or (on.r and not at:find("r")) or (on.t and not at:find("t"))) then
          k[#k + 1] = n
        end
      end
      sort(k)
      for _, n in ipairs(k) do
        local at = attrs(n)
        if on.F then
          out("declare -f" .. at .. " " .. n .. "\n")
        else
          out(X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n" .. (at ~= "" and "declare -f" .. at .. " " .. n .. "\n" or ""))
        end
      end
      return 0
    end
    local st = 0
    -- named: printed unless an attribute is being set (-t/-x/-r without -p); -p adds the attributes, as they are after
    local setting = on.t or on.x or on.r or off.t or off.x or not S.zsh and off.r
    for _, n in ipairs(args) do
      -- (one asked for by -p is told missing, bash; export says so its own way, elsewhere)
      if not S.funcs[n] then
        st = 1
        if on.p and kind ~= "export" then
          say(S, name .. ": " .. n .. ": not found")
        elseif not S.zsh and not on.p and (match(n, "^[%a_][%w_]*%+?=") or match(n, "^[%a_][%w_]*%b[]%+?=")) then
          say(S, name .. ": cannot use `-f' to make functions")
          return 1
        end
      elseif not S.zsh and off.r and not on.p and S.fro and S.fro[n] then
        say(S, name .. ": " .. n .. ": readonly function")
        st = 1
      else
        if on.t then
          S.ftrace = S.ftrace or {}
          S.ftrace[n] = true
        elseif off.t and S.ftrace then
          S.ftrace[n] = nil
        end
        if on.r then
          S.fro = S.fro or {}
          S.fro[n] = true
        end
        if on.x then
          S.fexp = S.fexp or {}
          S.fexp[n] = true
        elseif off.x and S.fexp then
          S.fexp[n] = nil
        end
        if on.p or not setting then
          local at = on.p and attrs(n) or ""
          if on.F and S.shopt.extdebug and not on.p then
            -- (the line and the file it was defined in; under -c or stdin, $0)
            local src = (S.fsrc or {})[n]
            if src == nil or src == "main" or src == "" then
              src = S.arg0
            end
            out(n .. " " .. tostring((S.fline or {})[n] or 0) .. " " .. tostring(src) .. "\n")
          elseif on.F and on.p then
            out("declare -f" .. at .. " " .. n .. "\n")
          elseif on.F then
            out(n .. "\n")
          else
            out(X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n" .. (at ~= "" and "declare -f" .. at .. " " .. n .. "\n" or ""))
          end
        end
      end
    end
    return st
  end
  -- printing
  -- declare and typeset alone list what set does
  if #args == 0 and not next(lon) and (kind == "declare" or kind == "typeset") then
    return BB.set(S, {"set"})
  end
  if on.p or (#args == 0 and (kind == "declare" or kind == "typeset" or kind == "local"))
    or (#args == 0 and on.p) or (#args == 0 and (kind == "export" or kind == "readonly")) then
    if #args == 0 then
      local k = {}
      local fr = curframe(S)
      -- (not a name of the shell's own, \0 first: X.upref)
      local all = {}
      for n, r in pairs(S.vars) do
        if sub(n, 1, 1) ~= "\0" then
          all[n] = r
        end
      end
      if kind ~= "local" and kind ~= "export" and kind ~= "readonly" then
        for n, r in pairs(X.dynlisted(S)) do
          all[n] = r
        end
      end
      for n in pairs(S.rodyn or X.RODYN) do
        if not all[n] then
          all[n] = X.dynrec(S, n) or X.rec(S, n)
        end
      end
      for n, r in pairs(all) do
        local okv = true
        if kind == "local" then
          okv = fr and fr[n] ~= nil
        end
        if kind == "export" and not r.x then
          okv = false
        end
        if kind == "readonly" and not r.ro then
          okv = false
        end
        local FIELD = {a = "a", A = "A", i = "i", x = "x", r = "ro", n = "n", l = "lc", u = "uc", t = "t", c = "cap"}
        local want, any = false, false
        for c in pairs(lon) do
          local f = FIELD[c]
          if f and not (c == "x" and kind == "export") and not (c == "r" and kind == "readonly") then
            want = true
            if r[f] then
              any = true
            end
          end
        end
        if want and not any then
          okv = false
        end
        if okv then
          k[#k + 1] = n
        end
      end
      sort(k)
      -- (local -p: a local - of the function's shows first, bash)
      if kind == "local" and fr and fr["-"] ~= nil and not (function()
        for c in pairs(lon) do
          if c ~= "p" then
            return true
          end
        end
      end)() then
        out("local -\n")
      end
      for _, n in ipairs(k) do
        local r = all[n]
        printvar(S, n, r, (kind == "export" or kind == "readonly") and kind or nil)
      end
      return 0
    end
    local st = 0
    for _, n in ipairs(args) do
      local nn = match(n, "^([^=]*)")
      -- (name=value: no such variable)
      if nn ~= n then
        nn = n
      end
      -- a name reference itself, not its target
      local r = S.vars[nn] or X.rec(S, nn) or X.dynrec(S, nn)
      if kind == "local" then
        local fr = curframe(S)
        if not (fr and fr[nn] ~= nil) then
          r = nil
        end
      end
      -- (outside a function: no value)
      if nn == "FUNCNAME" and r and r.a and not next(r.a) and not S.vars[nn] then
        r = {a = {}, decl = true}
      end
      -- (none until a command has completed)
      if nn == "PIPESTATUS" and S.nost and not S.vars[nn] then
        r = nil
      end
      if r then
        printvar(S, nn, r)
      else
        say(S, name .. ": " .. nn .. ": not found")
        st = 1
      end
    end
    return st
  end
  local st = 0
  local global = on.g or (kind ~= "local" and kind ~= "declare" and kind ~= "typeset")
  -- -g with a local of that name in scope: the global is worked on (it is saved in the outermost frame that shadows it)
  local gs
  local function unswap()
    if gs then
      if gs.lay then
        gs.lay.sv[gs.n] = S.vars[gs.n] or false
      else
        S.frames[gs.k][gs.n] = S.vars[gs.n] or false
      end
      S.vars[gs.n] = gs.cur
      gs = nil
    end
  end
  for pos, arg in ipairs(args) do
    unswap()
    if arg == "-" and kind == "local" and curframe(S) then
      local fr = curframe(S)
      if not fr["-"] then
        local o, off = {}, nil
        for k, v in pairs(S.opts) do
          o[k] = v
        end
        if S.optoff then
          off = {}
          for k, v in pairs(S.optoff) do
            off[k] = v
          end
        end
        -- (bash keeps inherit_errexit with them, and the set -o ones without a letter)
        fr["-"] = {
          o = o,
          off = off,
          ie = S.shopt.inherit_errexit,
          ic = S.shopt.interactive_comments,
          ign = opton(S, "ignoreeof"),
          ea = S.shopt.expand_aliases
        }
      end
      goto nextarg
    end
    local n, rest = X.declname(S, arg)
    local ix, append, value, arr
    local literal = a.literalKeys and a.literalKeys[i + pos - 1] and n and (on.A or (S.vars[X.deref(S, n)] or {}).A)
    if n then
      if sub(rest, 1, 1) == "[" then
        -- For a parsed associative assignment the key has already been expanded.
        local close
        if literal then
          close = find(rest, "]", 1, true)
        else
          local _, last = find(rest, "^%b[]")
          close = last
        end
        if close then
          ix = sub(rest, 2, close - 1)
          rest = sub(rest, close + 1)
        end
      end
      if sub(rest, 1, 2) == "+=" then
        append = true
        value = sub(rest, 3)
      elseif sub(rest, 1, 1) == "=" then
        value = sub(rest, 2)
      elseif rest ~= "" then
        n = nil
      end
    end
    if on.n and ix and ix ~= "" then
      say(S, name .. ": " .. n .. "[" .. ix .. "]: reference variable cannot be an array")
      st = 1
      goto nextarg
    end
    if n and ix == "" then
      -- (no subscript written)
      if value or append then
        say(S, n .. "[]: bad array subscript")
      else
        say(S, name .. ": `" .. n .. "[]': not a valid identifier")
      end
      st = 1
      goto nextarg
    end
    if value then
      -- only the marker X.darr made (a NUL cannot come from a word)
      local id = match(value, "^%zarr(%d+)$")
      if id and S.darr and S.darr[tonumber(id)] then
        arr = S.darr[tonumber(id)]
        value = nil
      end
      -- (assigned already, as the words were expanded: its status kept)
      if arr and arr.done then
        if (arr.st or 0) ~= 0 then
          st = arr.st
        end
        goto nextarg
      end
    end
    if not n then
      say(S, name .. ": `" .. arg .. "': not a valid identifier")
      st = pf(S, 1)
    elseif (kind == "local" or curframe(S) and not on.g) and X.IGNASG[n] and not S.vars[n] and not (S.undyn and S.undyn[n]) then
      say(S, name .. ": " .. n .. ": variable may not be assigned value")
      st = 1
    elseif X.IGNASG[n] and not S.vars[n] and not (S.undyn and S.undyn[n]) then
      -- (global: nothing made, the shell keeps its own, bash)
    else
      local inf = curframe(S)
      local newlocal = inf and not global and inf[n] == nil
      if on.g and inf then
        -- (-gi: the value is evaluated where declare runs, before the global is taken: n=n+1 sees the local n)
        -- (an error there told under the builtin's name)
        if on.i and value and not append and not ix then
          local p = S.errpfx
          S.errpfx = name .. ": "
          local sl = S.inlet
          S.inlet = true
          local ok, v = pcall(X.arith, S, value)
          S.inlet = sl
          S.errpfx = p
          if not ok then
            error(v, 0)
          end
          value = tostring(v)
        end
        for k = 1, #S.frames do
          if S.frames[k][n] ~= nil then
            local g = S.frames[k][n]
            gs = {k = k, n = n, cur = S.vars[n]}
            S.vars[n] = g or nil
            break
          end
        end
        -- (no local: a value assigned before the function's name, x=tmp f, is the one -g passes; the global beneath)
        if not gs and S.vars[n] and S.vars[n].tmp and S.vars[n].tmp.fn then
          local L = S.vars[n].tmp
          gs = {lay = L, n = n, cur = S.vars[n]}
          S.vars[n] = L.sv[n] or nil
        end
        -- (bash: an element given a value goes to the local; the global is only made an array)
        if gs and ix and (value or arr) then
          local r = S.vars[n]
          if not r then
            S.vars[n] = {a = {}}
          elseif not (r.a or r.A or r.n) and not r.ro then
            local t = {}
            if r.v ~= nil then
              t[0] = r.v
            end
            r.a = t
            r.v = nil
            r.decl = nil
          end
          unswap()
        end
      end
      if not global and inf and not (S.frames[#S.frames][n] ~= nil) then
        -- a readonly global cannot be shadowed; a caller's readonly local can
        local shadow = false
        for k = 1, #S.frames do
          if S.frames[k][n] ~= nil then
            shadow = true
            break
          end
        end
        -- (bash's own readonly dynamic ones too)
        if (S.vars[n] and S.vars[n].ro or not S.vars[n] and not ix and (S.rodyn or X.RODYN)[n] and not (S.undyn and S.undyn[n])) and not shadow then
          say(S, name .. ": " .. n .. ": readonly variable")
          st = 1
          goto nextarg
        end
        -- local -I (shopt localvar_inherit): the new local starts with the value and attributes of the variable it
        -- hides (a dynamic one's contents as read); a name reference's name as text
        local prev = (on.I or S.shopt.localvar_inherit) and (S.vars[n] or X.rec(S, n))
        local made = mklocal(S, n)
        -- (an array local does not start with the value of a temporary assignment, a=x f: local -a a is empty, bash)
        if made and not prev and (on.a or on.A) then
          local r = S.vars[n]
          if r and r.v ~= nil and not r.a and not r.A then
            r.v = nil
            r.decl = true
          end
        end
        if made and prev then
          local r = S.vars[n]
          for k, x in pairs(X.reccopy(prev)) do
            if k ~= "n" and k ~= "tmp" and k ~= "fromtemp" and k ~= "decl" then
              r[k] = x
            end
          end
          r.decl = prev.decl or nil
          if r.v == nil and not r.a and not r.A then
            r.decl = true
          end
          -- (one declared and never set stays so)
        end
      elseif not global and inf then
        mklocal(S, n)
        -- (local again: under a temporary assignment it is made over)
      end
      local noattr
      -- attributes and values given to a name reference go to the variable it names
      if ix and not on.n and S.vars[n] and S.vars[n].n and (value or arr or not S.vars[X.deref(S, n)]) then
        -- (an element of it given a value, or of nothing: it is a reference no longer)
        if value or arr then
          say(S, "warning: " .. n .. ": removing nameref attribute")
        end
        S.vars[n].n = nil
        S.vars[n].v = nil
      elseif off.n and value and not arr and not ix and S.vars[n] and S.vars[n].n then
        -- (+n with a value: the value goes to the variable it names, then it is a reference no longer, bash)
        local d, dix = X.deref(S, n)
        if not S.zsh and (S.vars[n].ro or X.isro(S, d)) then
          say(S, name .. ": " .. n .. ": readonly variable")
          st = 1
          goto nextarg
        elseif d ~= "\0" and not dix and d ~= n then
          X.assign(S, d, nil, append, value)
          value = nil
        end
      elseif not on.n and not off.n and S.vars[n] and S.vars[n].n then
        local d, dix = X.deref(S, n)
        -- (one naming an element: attributes go to its array, a value to the element)
        if d ~= "\0" and not dix and d ~= n then
          n = d
          -- (-g: the variable it names is the global one, a local of that name set aside)
          if on.g and inf and not gs then
            for k = 1, #S.frames do
              if S.frames[k][n] ~= nil then
                gs = {k = k, n = n, cur = S.vars[n]}
                S.vars[n] = S.frames[k][n] or nil
                break
              end
            end
          end
          if not global and inf and S.frames[#S.frames][n] == nil and not (S.vars[n] and S.vars[n].ro) then
            mklocal(S, n)
          end
        elseif d ~= "\0" and dix and not ix then
          n, ix = d, dix
          -- (readonly and export: an element is no name; told, the status kept, a value still assigned, no attribute)
          if kind == "readonly" or kind == "export" then
            say(S, name .. ": `" .. d .. "[" .. dix .. "]': not a valid identifier")
            if not S.zsh and not value and not arr then goto nextarg end
            noattr = true
          end
        end
      end
      local r = S.vars[n]
      -- A readonly timer or random generator keeps producing values.
      -- Assign through the dynamic setter before locking it. Copy the
      -- shell's readonly set so declarations in subshells stay there.
      if on.r and not r and not ix and not (arr or on.a or on.A or on.n)
        and (n == "SECONDS" or n == "RANDOM") and not X.isro(S, n)
        and not (S.undyn and S.undyn[n]) then
        if value then X.assign(S, n, nil, append, value) end
        -- readonly looks up the value after assignment. This also
        -- advances RANDOM and initializes the last value for listings.
        if kind == "readonly" then X.dynv(S, n) end
        local locked = {[n] = true}
        for k in pairs(S.rodyn or X.RODYN) do locked[k] = true end
        S.rodyn = locked
        value = nil
      end
      -- (bash's own readonly dynamic ones: no local of them; else they stay dynamic, -x exporting the value)
      -- (any dynamic one given -x with no value, as export does: RANDOM, LINENO, BASH_SUBSHELL)
      if not r and not ix and not (S.undyn and S.undyn[n]) and ((S.rodyn or X.RODYN)[n] or on.x and not value and not arr and X.dynv(S, n) ~= nil) then
        if not value and not arr and not off.r then
          S.dynx = S.dynx or {}
          if on.x then
            S.dynx[n] = true
          elseif off.x then
            S.dynx[n] = nil
          end
          goto nextarg
        end
      end
      -- (readonly: no value, and no attribute given or taken that shapes one: -aAilucn, +aAiluc, +n of a reference; the shell's own readonly ones too)
      if (r and r.ro or not r and (S.rodyn or X.RODYN)[n] and not (S.undyn and S.undyn[n])
        and (value or arr or off.r)) and (value or arr or off.r or off.n and r and r.n
        or on.a or on.A or on.i or on.u or on.l or on.c or on.n or off.i or off.u or off.l or off.c or off.a or off.A) then
        if name == "readonly" and not (on.a or on.A) then
          X.rosay(S, n)
        else
          say(S, name .. ": " .. n .. ": readonly variable")
        end
        st = pf(S, 1, name == "readonly")
        goto nextarg
      end
      -- (BASH_ALIASES and BASH_CMDS are associative arrays before they are made)
      local dynA = not r and X.DYNAA[n] and not (S.undyn and S.undyn[n])
      local made = not r
      if not r and not (dynA and on.a and not on.A) then
        r = {decl = true}
        S.vars[n] = r
      end
      if on.A and r and r.a then
        if arr and inf then
          local caller = global or newlocal
          local prefix = caller and tostring(X.sv(S, "FUNCNAME")) .. ": " or ""
          say(S, prefix .. n .. ": cannot convert indexed to associative array")
        elseif arr then
          say(S, n .. ": cannot convert indexed to associative array")
          if S.script then
            error({k = "exit", n = 1, err = true}, 0)
          end
          error({k = "abort", n = 1, soft = true}, 0)
        end
        say(S, name .. ": " .. n .. ": cannot convert indexed to associative array")
        st = 1
        goto nextarg
      end
      if on.n and (r.a or r.A) then
        say(S, name .. ": " .. n .. ": reference variable cannot be an array")
        st = 1
        goto nextarg
      end
      -- (a reference's name must be a variable's: the value it has, or the one given)
      if on.n and not r.n and ((value and not X.refname(value)) or (not value and not arr and r.v ~= nil and not X.refname(r.v))) then
        say(S, name .. ": `" .. (value or r.v) .. "': invalid variable name for name reference")
        st = 1
        if made then
          S.vars[n] = nil
        end
        goto nextarg
      end
      -- (-a or -A on a reference that refers to nothing: no longer a reference)
      if (on.a or on.A) and r and r.n and (r.v or "") == "" then
        r.n = nil
      end
      if on.a and not on.A and (dynA or r.A) then
        -- (a compound value given: bash takes it as an assignment error, which ends a script)
        -- (in a function: told twice, the second time by the builtin, and it goes on; a global's under the function's name)
        if arr and curframe(S) then
          say(S, (global and tostring(X.sv(S, "FUNCNAME")) .. ": " or "") .. n .. ": cannot convert associative to indexed array")
        elseif arr then
          say(S, n .. ": cannot convert associative to indexed array")
          if S.script then
            error({k = "exit", n = 1, err = true}, 0)
          end
          error({k = "abort", n = 1, soft = true}, 0)
        end
        say(S, name .. ": " .. n .. ": cannot convert associative to indexed array")
        st = 1
        goto nextarg
      end
      if off.a and r.a or off.A and r.A then
        say(S, name .. ": " .. n .. ": cannot destroy array variables in this way")
        st = 1
        goto nextarg
      end
      -- (name[sub] without a value declares an indexed array)
      if (on.a or ix and not value and not arr and not on.A) and not r.a and not r.A then
        local t = {}
        if r.v ~= nil then
          t[0] = r.v
        end
        r.a = t
        r.v = nil
      end
      if on.A and not r.A then
        r.A, r.K, r.H = {}, {}, nil
        if r.v ~= nil then
          r.A["0"] = r.v
          r.K[1] = "0"
        end
        r.v = nil
      end
      -- a compound value given as text, to an array (an element given one with -a/-A: the whole array): parsed and
      -- expanded as an array value (export and readonly take it as text)
      if value and (kind == "declare" or kind == "typeset" or kind == "local"
        or (kind == "export" or kind == "readonly") and (on.a or on.A))
        and (r.a or r.A) and match(value, "^%(.*%)$")
        and (not ix or on.a or on.A) then
        local ok, code = pcall(X.compoundfn, S, value)
        if ok and code then
          arr = {f = code, append = append}
          value = nil
          ix = nil
        end
      end
      if on.i then
        r.i = true
      elseif off.i then
        r.i = nil
      end
      local ncase = (on.l and 1 or 0) + (on.u and 1 or 0) + (on.c and 1 or 0)
      if ncase > 1 then
        r.lc, r.uc, r.cap = nil, nil, nil
        -- (more than one at once: bash keeps none)
      else
        if on.l then
          r.lc = true
          r.uc, r.cap = nil, nil
        elseif off.l then
          r.lc = nil
        end
        if on.u then
          r.uc = true
          r.lc, r.cap = nil, nil
        elseif off.u then
          r.uc = nil
        end
        if on.c then
          r.cap = true
          r.lc, r.uc = nil, nil
        elseif off.c then
          r.cap = nil
        end
      end
      if noattr then
      elseif on.x then
        r.x = true
      elseif off.x then
        r.x = nil
      end
      if on.n and value and not arr then
        if append and r.n and r.v then
          value = r.v .. value
        end
        if ncase > 0 then
          value = X.casefold(S, r, value)
        end
        -- (with -i: bash makes no reference to a name, and says nothing)
        if on.i and (isname(value) or match(value, "^[%a_][%w_]*%[.*%]$")) then
          st = 1
          if r.decl and r.v == nil and not r.a and not r.A then
            S.vars[n] = nil
          end
          goto nextarg
        end
        -- (a function's local naming itself, local -n x=$1 with x: the variable it hides, told, bash; see X.upref)
        local up = value == n and X.upref(S, n)
        if up then
          say(S, name .. ": warning: " .. n .. ": circular name reference")
        elseif value == n then
          say(S, name .. ": " .. n .. ": nameref variable self references not allowed")
          st = 1
          if r.decl and r.v == nil and not r.a and not r.A then
            S.vars[n] = nil
          end
          goto nextarg
        end
        if not X.refname(value) then
          say(S, name .. ": `" .. value .. "': invalid variable name for name reference")
          st = 1
          if r.decl and r.v == nil and not r.a and not r.A then
            S.vars[n] = nil
          end
          goto nextarg
        end
        r.n = true
        r.v = value
        r.up = up or nil
        r.a, r.A, r.K, r.H = nil, nil, nil, nil
        value = nil
        if S.opts.allexport then
          r.x = true
        end
      elseif on.n then
        r.n = true
      elseif off.n then
        r.n = nil
      end
      -- The target name inherits no value conversions from the old scalar.
      if on.n then
        r.i = on.i
        if ncase == 0 then
          r.lc, r.uc, r.cap = nil, nil, nil
        end
      end
      if on.t then
        r.t = true
      elseif off.t then
        r.t = nil
      end
      if arr and ix then
        X.listmember(S, n .. "[" .. ix .. "]")
      end
      if arr then
        X.setarr(S, n, arr.append, arr.f, on.A and "A" or nil)
      elseif value then
        -- (its subscript is expanded here once more; a bad one fails this operand, the others go on)
        if ix then
          -- (the name is an indexed array first, a scalar's value its element 0, even when the subscript is bad, bash)
          if r and not r.n and not r.a and not r.A then
            r.a = {}
            if r.v ~= nil then
              r.a[0] = r.v
              r.v = nil
            end
          end
          local ok, e = pcall(function()
            -- (an indexed one's written @ or *: a bad subscript)
            if (ix == "@" or ix == "*") and not (r and r.A) then
              say(S, n .. "[" .. ix .. "]: bad array subscript")
              error({k = "abort", n = 1, badix = true}, 0)
            end
            local key = literal and ix or X.aindex(S, n, ix, false, true)
            X.assignel(S, n, n .. "[" .. ix .. "]", key, append, value)
          end)
          -- (a global one made here is then an empty array; a local one stays as declared, bash)
          if not ok then
            if type(e) == "table" and e.badix then
              if not (not global and inf) and r and r.a then
                r.decl = nil
              end
              st = 1
              goto nextarg
            end
            error(e, 0)
          end
        else
          X.assign(S, n, nil, append, value)
        end
      end
      r = S.vars[n]
      -- (set -a: a variable a declare makes, with or without a value, is exported, an array not)
      if r and made and S.opts.allexport and not r.a and not r.A and not off.x then
        r.x = true
      end
      if r and on.r and not noattr then
        r.ro = true
      end
      -- (an array declared without a value stays unset, as in bash)
      if r and (value or arr) then
        r.decl = nil
      end
      if r and r.v == nil and not r.a and not r.A then
        r.decl = true
      end
    end
    ::nextarg::
  end
  unswap()
  return st
end
BB.declare = function(S, a)
  return declare(S, a, "declare")
end
BB.typeset = function(S, a)
  return declare(S, a, "typeset")
end
BB["local"] = function(S, a)
  return (X.fastlocal or R.need("bash_local"))(S, a) or declare(S, a, "local")
end
BB.export = function(S, a)
  X.xtlater(S)
  local i = 2
  local unexp, fn, prn, arr, arrs = false, false, false, nil, nil
  while a[i] and a[i] ~= "--" and match(a[i], "^%-.") do
    for c in sub(a[i], 2):gmatch(".") do
      if c == "n" then
        unexp = true
      elseif c == "f" then
        fn = true
      elseif c == "p" then
        prn = true
      elseif c == "a" or c == "A" then
        arr = c
        arrs = arrs or {}
        arrs[c] = true
        -- (bash takes these too: for a name given a value)
      else
        say(S, "export: -" .. c .. ": invalid option")
        vp.write(2, "export: usage: export [-fn] [name[=value] ...] or export -p [-f]\n")
        return pf(S, 2)
      end
    end
    i = i + 1
  end
  if a[i] == "--" then
    i = i + 1
  end
  -- (export -af: nothing)
  if fn and arr and not a[i] then
    return 0
  end
  -- export -f / -pf: the exported functions (with names: those exported, bash)
  if fn and not a[i] then
    return declare(S, {"export", "-fx"}, "declare")
  end
  -- (export -p NAME...: -p is passed over, the names are exported, bash)
  if not a[i] then
    -- (-a, -A: the exported arrays of that kind, the shell's own among them)
    local all = {}
    for n, r in pairs(S.vars) do
      if sub(n, 1, 1) ~= "\0" then
        all[n] = r
      end
    end
    -- (an exported dynamic one: SHELLOPTS)
    if arr then
      for n, r in pairs(X.dynlisted(S)) do
        if not all[n] then
          all[n] = r
        end
      end
    else
      for n, on in pairs(S.dynx or {}) do
        if on and not all[n] then
          all[n] = X.dynrec(S, n)
        end
      end
    end
    local k = {}
    for n, r in pairs(all) do
      if r.x and not (arrs and (arrs.a and not r.a or arrs.A and not r.A)) then
        k[#k + 1] = n
      end
    end
    sort(k)
    for _, n in ipairs(k) do
      printvar(S, n, all[n], "export")
    end
    return 0
  end
  local st = 0
  for j = i, #a do
    local n, op, v = match(a[j], "^([%a_][%w_]*)(%+?=)(.*)$")
    -- (-f: the word is the function's name, = and all)
    if not n or fn then
      n = a[j]
    end
    -- (An equals sign would split the environment entry inside the function name.)
    if fn and S.funcs[n] and find(n, "[/=]") and not unexp then
      say(S, "export: " .. n .. ": cannot export")
      st = 1
    elseif fn then
      if S.funcs[n] then
        S.fexp = S.fexp or {}
        S.fexp[n] = not unexp or nil
      else
        say(S, "export: " .. n .. ": not a function")
        st = 1
      end
    elseif not isname(n) then
      -- (name[sub]=value: the name and subscript are told)
      say(S, "export: `" .. (match(a[j], "^([%a_][%w_]*%[.-%])=") or a[j]) .. "': not a valid identifier")
      st = pf(S, 1)
    elseif arr and v then
      local da = {"export", "-" .. arr}
      if unexp then
        da[#da + 1] = "+x"
      end
      da[#da + 1] = a[j]
      local s2 = declare(S, da, "export")
      if s2 ~= 0 then
        st = s2
      end
      if not unexp and S.vars[n] then
        S.vars[n].x = true
      end
      -- (marked even when the value was refused)
    else
      if v then
        local id = match(v, "^%zarr(%d+)$")
        local dd = id and S.darr and S.darr[tonumber(id)]
        -- a readonly variable is told and marked; the other operands go on (a list made as the words were expanded: done)
        local ok, e = true, nil
        if dd and dd.done then
          if (dd.st or 0) ~= 0 then
            st = dd.st
          end
        else
          ok, e = pcall(function()
            if dd then
              local d = S.darr[tonumber(id)]
              X.setarr(S, n, d.append, d.f)
            else
              X.assign(S, n, nil, op == "+=", v)
            end
          end)
        end
        -- (posix, or a list for a readonly variable: fatal, bash)
        if not ok then
          if type(e) == "table" and (e.ro and not id or e.badix) and not S.opts.posix then
            st = 1
          elseif type(e) == "table" and e.ro and id then
            e.ro = nil
            error(e, 0)
          else
            error(e, 0)
          end
        end
      end
      local d, dix = X.deref(S, n)
      -- (export -n too: the variable referred to)
      if d ~= "\0" and not dix then
        n = d
      end
      -- (one referring to an element: told, the status kept, nothing marked)
      if d ~= "\0" and dix then
        if not unexp then
          say(S, "export: `" .. d .. "[" .. dix .. "]': not a valid identifier")
        end
        goto nextx
      end
      local r = S.vars[n]
      -- (a dynamic one stays so)
      if not r and X.dynv(S, n) ~= nil then
        S.dynx = S.dynx or {}
        S.dynx[n] = not unexp or nil
        goto nextx
      end
      -- (export -n of nothing makes nothing)
      if not r and not unexp then
        r = {decl = true}
        S.vars[n] = r
      end
      if r then
        r.x = (not unexp) or nil
      end
    end
    ::nextx::
  end
  return st
end
BB.readonly = function(S, a)
  X.xtlater(S)
  local i = 2
  local fl = {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in sub(a[i], 2):gmatch(".") do
      if not find("aAfp", c, 1, true) then
        say(S, "readonly: -" .. c .. ": invalid option")
        vp.write(2, "readonly: usage: readonly [-aAf] [name[=value] ...] or readonly -p\n")
        return pf(S, 2)
      end
      fl[c] = true
    end
    i = i + 1
  end
  if a[i] == "--" then
    i = i + 1
  end
  -- the readonly functions (named: -p is passed over, those are made readonly)
  if fl.f and not a[i] then
    return declare(S, {"readonly", "-fr"}, "declare")
  end
  -- (readonly -p NAME...: -p is passed over)
  if fl.p and a[i] then
    fl.p = nil
  end
  if fl.f then
    local st, keep = 0, {"readonly", "-fr"}
    for j = i, #a do
      if S.funcs[a[j]] then
        keep[#keep + 1] = a[j]
      else
        say(S, "readonly: " .. a[j] .. ": not a function")
        st = 1
      end
    end
    if #keep > 2 then
      local s2 = declare(S, keep, "declare")
      if s2 ~= 0 then
        st = s2
      end
    end
    return st
  end
  if not a[i] or fl.p then
    local k, all = {}, {}
    for n, r in pairs(S.vars) do
      if r.ro and sub(n, 1, 1) ~= "\0" and not (fl.a and not r.a or fl.A and not r.A) then
        k[#k + 1] = n
        all[n] = r
      end
    end
    for n in pairs(S.rodyn or X.RODYN) do
      if not all[n] then
        all[n] = X.dynrec(S, n) or X.rec(S, n)
        if all[n] then
          k[#k + 1] = n
        end
      end
    end
    sort(k)
    for _, n in ipairs(k) do
      printvar(S, n, all[n], "readonly")
    end
    return 0
  end
  -- (an array element is no name readonly takes, with a value or not)
  local bad = 0
  do
    local keep = {}
    for j = i, #a do
      local nm = match(a[j], "^([^=]*)")
      if find(nm, "[", 1, true) and match(nm, "^[%a_][%w_]*%[") then
        say(S, "readonly: `" .. nm .. "': not a valid identifier")
        bad = 1
      else
        keep[#keep + 1] = a[j]
      end
    end
    a = {table.unpack(a, 1, i - 1)}
    for _, x in ipairs(keep) do
      a[#a + 1] = x
    end
    if #keep == 0 then
      return pf(S, bad)
    end
  end
  -- -a and -A act on the names given a value (bash: a name alone is made readonly as it is)
  local b, b0 = {"readonly"}, {"readonly"}
  for c in pairs(fl) do
    if c ~= "p" then
      b[#b + 1] = "-" .. c
      if c ~= "a" and c ~= "A" then
        b0[#b0 + 1] = "-" .. c
      end
    end
  end
  b[#b + 1] = "--"
  -- (what follows is operands, as given)
  b0[#b0 + 1] = "--"
  if not (fl.a or fl.A) then
    for j = i, #a do
      b[#b + 1] = a[j]
    end
    local s2 = declare(S, b, "readonly")
    return s2 ~= 0 and s2 or bad
  end
  local st = bad
  for j = i, #a do
    local c = find(a[j], "=", 1, true) and b or b0
    local x = {table.unpack(c)}
    x[#x + 1] = a[j]
    local s2 = declare(S, x, "readonly")
    if s2 ~= 0 then
      st = s2
    end
  end
  return st
end
-- the call stack's own arrays: bash refuses to unset them
local NOUNSET = {BASH_SOURCE = true, BASH_LINENO = true, BASH_ARGV = true, BASH_ARGC = true}
BB.unset = function(S, a)
  local i, mode = 2, nil
  local seen = {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in sub(a[i], 2):gmatch(".") do
      if c == "f" then
        mode = "f"
      elseif c == "v" then
        mode = "v"
      elseif c == "n" then
        mode = "n"
      else
        say(S, "unset: -" .. c .. ": invalid option")
        vp.write(2, "unset: usage: unset [-f] [-v] [-n] [name ...]\n")
        return pf(S, 2)
      end
      seen[c] = true
    end
    i = i + 1
  end
  if seen.f and seen.v then
    say(S, "unset: cannot simultaneously unset a function and a variable")
    return 1
  end
  -- (-f with -n, in either order: the function; -n with -v: the reference itself)
  if seen.f then
    mode = "f"
  elseif seen.n and mode == "v" then
    mode = "n"
  end
  if a[i] == "--" then
    i = i + 1
  end
  local st = 0
  -- (unsetting POSIXLY_CORRECT ends posix mode)
  if mode ~= "f" and S.opts.posix then
    for j = i, #a do
      if a[j] == "POSIXLY_CORRECT" then
        local r = S.vars.POSIXLY_CORRECT
        if not (r and r.ro) then
          setopt(S, "posix", false)
          S.opts.posix = nil
        end
      end
    end
  end
  for j = i, #a do
    local n = a[j]
    if mode == "f" then
      if S.funcs[n] and S.fro and S.fro[n] then
        say(S, "unset: " .. n .. ": cannot unset: readonly function")
        st = 1
      else
        S.funcs[n] = nil
        if S.ftrace then
          S.ftrace[n] = nil
        end
        if S.fexp then
          S.fexp[n] = nil
        end
      end
    else
      -- (this name's: see below)
      local mode = mode
      local viaElement
      if mode ~= "n" and isname(n) then
        local d, dix = X.deref(S, n)
        -- (through a reference: a variable only, not a function of its target's name, bash)
        if d ~= n and mode == nil then
          mode = "v"
        end
        if dix then
          viaElement = true
          n = d .. "[" .. dix .. "]"
        elseif d ~= "\0" then
          n = d
        end
      end
      local nn, ix = match(n, "^([%a_][%w_]*)%[(.*)%]$")
      local _, rix
      if nn then
        _, rix = X.deref(S, nn)
      end
      if nn and rix then
        -- (a reference to an element, subscripted: bash unsets nothing)
      elseif nn then
        nn = X.deref(S, nn)
        local r = S.vars[nn]
        local ix0 = ix
        local literal = r and r.A and (S.shopt.array_expand_once or a.literalKeys and a.literalKeys[j] == n)
        if r and not literal and ix ~= "@" and ix ~= "*" and (find(ix, "[$`'\"\\]") or r.A and sub(ix, 1, 1) == "~") then
          ix = X.aindex(S, nn, ix, true, true)
        end
        if X.isro(S, nn) then
          say(S, "unset: " .. nn .. ": cannot unset: readonly variable")
          st = pf(S, 1)
        elseif NOUNSET[nn] and not r then
          say(S, "unset: " .. nn .. ": cannot unset")
          st = pf(S, 1)
        elseif r then
          if (ix == "@" or ix == "*") and not r.A then
            -- an indexed array is emptied (an associative one has such keys)
            if r.a then
              r.a = {}
            elseif not viaElement then
              say(S, "unset: " .. nn .. ": not an array variable")
              st = 1
            end
            -- (an associative array's key that expands to nothing is a bad subscript; one written empty is no key)
          elseif r.A and ix == "" and ix0 ~= "" then
            say(S, "unset: [" .. ix0 .. "]: bad array subscript")
            st = 1
          elseif r.A then
            X.aput(r.A, ix, nil)
            X.adel(r, ix)
            -- (an indexed array's empty subscript names no element: nothing goes, bash)
          elseif r.a and ix == "" then
          elseif r.a then
            local x = X.subint(S, ix)
            if x < 0 then
              local k = X.akeys(r.a)
              x = (k[#k] or -1) + 1 + x
            end
            if x < 0 then
              say(S, "unset: [" .. ix .. "]: bad array subscript")
              st = 1
            else
              X.aput(r.a, x, nil)
            end
          elseif (X.subint(S, ix)) == 0 then
            BB.unset(S, {"unset", "-v", nn})
          elseif not viaElement then
            -- Only a direct subscript diagnoses a missing scalar element.
            say(S, "unset: " .. nn .. ": not an array variable")
            st = 1
          end
        end
      elseif not isname(n) and mode == nil then
        if S.funcs[n] and S.fro and S.fro[n] then
          say(S, "unset: " .. n .. ": cannot unset: readonly function")
          st = 1
        else
          S.funcs[n] = nil
          if S.fexp then
            S.fexp[n] = nil
          end
        end
      elseif not isname(n) then
        say(S, "unset: `" .. n .. "': not a valid identifier")
        st = pf(S, 1)
      elseif mode ~= "f" and not S.vars[n] and (S.rodyn or X.RODYN)[n] then
        say(S, "unset: " .. n .. ": cannot unset: readonly variable")
        st = pf(S, 1)
      elseif mode ~= "f" and NOUNSET[n] and not S.vars[n] then
        say(S, "unset: " .. n .. ": cannot unset")
        st = pf(S, 1)
      else
        local r = S.vars[n]
        -- (PIPESTATUS stays what it is, bash)
        if mode ~= "n" and not (r and r.ro) and n ~= "PIPESTATUS" then
          X.undyn(S, n)
        end
        -- (GLOBIGNORE unset, also one never set: dotglob is off, bash)
        if n == "GLOBIGNORE" and mode ~= "n" and not (r and r.ro) then
          S.shopt.dotglob = false
        end
        -- unset -n: only a name reference (a readonly variable is still refused, bash)
        if mode == "n" and r and not r.n and not r.ro then
          r = nil
        end
        if r and r.ro then
          say(S, "unset: " .. n .. ": cannot unset: readonly variable")
          st = pf(S, 1)
        elseif r then
          -- a local of the current function stays local (and unset)
          -- a local of a calling function is removed: the variable it shadowed shows again
          local fr = curframe(S)
          -- (as an assignment to it: the table is emptied)
          if n == "PATH" then
            S.hashed = nil
          end
          if n == "GLOBIGNORE" then
            S.shopt.dotglob = false
          end
          if n == "BASH_XTRACEFD" then
            X.xtfd(S, nil)
          end
          if r.tmp then
            local sv = r.tmp.sv
            S.vars[n] = sv[n] or nil
            sv[n] = nil
          elseif fr and fr[n] ~= nil then
            S.vars[n] = {decl = true, x = r.fromtemp and r.x}
          else
            local up
            for k = #S.frames - 1, 1, -1 do
              if S.frames[k][n] ~= nil then
                up = S.frames[k]
                break
              end
            end
            if up and S.shopt.localvar_unset then
              S.vars[n] = {decl = true}
            elseif up then
              S.vars[n] = up[n] or nil
              up[n] = nil
            else
              S.vars[n] = nil
            end
          end
        elseif mode == nil and S.funcs[n] then
          if S.fro and S.fro[n] then
            say(S, "unset: " .. n .. ": cannot unset: readonly function")
            st = 1
          else
            S.funcs[n] = nil
            if S.fexp then
              S.fexp[n] = nil
            end
          end
        end
      end
    end
  end
  return st
end
BB.shift = function(S, a)
  local n = 1
  local i = a[2] == "--" and 3 or 2
  if a[i] then
    n = X.decint(a[i])
    if not n then
      say(S, "shift: " .. a[i] .. ": numeric argument required")
      return pf(S, 2)
    end
    if a[i + 1] then
      toomany(S, "shift")
    end
    if n < 0 then
      say(S, "shift: " .. a[i] .. ": shift count out of range")
      return 1
    end
  end
  if n > #S.pos then
    if S.shopt.shift_verbose then
      say(S, "shift: " .. (a[i] and a[i] .. ": " or "") .. "shift count out of range")
    end
    return 1
  end
  S.pos = table.move(S.pos, n + 1, #S.pos, 1, {})
  return 0
end
BB.let = function(S, a)
  -- (the end of the options, as for any builtin)
  if a[2] == "--" then
    a = {a[1], table.unpack(a, 3)}
  end
  if #a < 2 then
    say(S, "let: expression expected")
    return 1
  end
  local v = 0
  for i = 2, #a do
    local sl = S.inlet
    S.inlet = true
    local ok, r = pcall(X.asoft, S, "let: ", a[i])
    S.inlet = sl
    if not ok then
      if r == X.AFAIL then
        return 1
      end
      error(r, 0)
    end
    v = r
  end
  return v ~= 0 and 0 or 1
end
