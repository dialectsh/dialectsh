-- SPDX-License-Identifier: MIT
-- rt/bash_traps.lua: signal names and traps.
local R, vp = R, vp
local X = R.need("bash")
local B, BB = R.builtin, X.BB
local concat, sort = table.concat, table.sort
local sub, match, gsub, format = string.sub, string.match, string.gsub, string.format
local say = X.say
local Options = R.need("bash_options")
local pf = Options.pf
local out = Options.out

-- traps ----------------------------------------------------------------------------------------
local SIGS = {HUP = 1, INT = 2, QUIT = 3, ILL = 4, TRAP = 5, ABRT = 6, BUS = 7, FPE = 8, KILL = 9, USR1 = 10, SEGV = 11, USR2 = 12, PIPE = 13,
  ALRM = 14, TERM = 15, STKFLT = 16, CHLD = 17, CONT = 18, STOP = 19, TSTP = 20, TTIN = 21, TTOU = 22, URG = 23, XCPU = 24, XFSZ = 25,
  VTALRM = 26, PROF = 27, WINCH = 28, IO = 29, PWR = 30, SYS = 31}
for n = 34, 64 do
  SIGS[n <= 49 and (n == 34 and "RTMIN" or "RTMIN+" .. (n - 34)) or (n == 64 and "RTMAX" or "RTMAX-" .. (64 - n))] = n
end
local SIGN = {}
for k, v in pairs(SIGS) do
  SIGN[v] = k
end
-- the table of trap -l and kill -l
local function siglist()
  local o, c = {}, 0
  for n = 1, 64 do
    if SIGN[n] then
      c = c + 1
      o[#o + 1] = format("%2d) SIG%s", n, SIGN[n]) .. (c % 5 == 0 and "\n" or "\t")
    end
  end
  out(concat(o) .. (c % 5 == 0 and "" or "\n"))
end
local function sigkey(s)
  local u = s:upper()
  if u == "EXIT" then
    return 0
  end
  if u == "DEBUG" or u == "RETURN" or u == "ERR" then
    return u
  end
  -- (a number as bash reads one: blanks around it, a + and leading zeros allowed)
  do
    local d = match(s, "^%s*%+?(%d+)%s*$")
    if d then
      local n = tonumber(d)
      if n == 0 then
        return 0
      end
      if n >= 1 and n <= 64 then
        return n
      end
      return nil
    end
  end
  u = gsub(u, "^SIG", "")
  do
    local d = match(u, "^RTMIN%+%s*(%d+)$")
    if d then
      local n = 34 + tonumber(d)
      if n <= 64 then
        return n
      end
      return nil
    end
  end
  return SIGS[u]
end
local function signame(k, S)
  if k == 0 then
    return "EXIT"
  end
  if type(k) == "string" then
    return k
  end
  return ((S and S.opts.posix) and "" or "SIG") .. (SIGN[k] or tostring(k))
end
-- the traps trap -p shows: a subshell's view; in a function or sourced file that is not traced, none for DEBUG and
-- RETURN, which it does not see (bash)
function X.trapview(S)
  if S.ptraps then
    return S.ptraps
  end
  if S.dbgoff and (S.depth > 0 or (S.sourcing or 0) > 0) and (S.traps.DEBUG or S.traps.RETURN) then
    -- (a RETURN trap the function set itself it sees)
    local own = S.depth > 0 and (S.sourcing or 0) == 0 and S.retgen ~= S.retgen0
    local v = {}
    for k, x in pairs(S.traps) do
      if k ~= "DEBUG" and (k ~= "RETURN" or own) then
        v[k] = x
      end
    end
    return v
  end
  return S.traps
end
-- all (trap -p in posix mode): every condition, the ones at their default as -
local function trapprint(S, keys, all)
  local T = X.trapview(S)
  if all and not keys then
    keys = {0}
    for n = 1, 64 do
      keys[#keys + 1] = n
    end
    keys[#keys + 1] = "DEBUG"
    keys[#keys + 1] = "ERR"
    keys[#keys + 1] = "RETURN"
  end
  -- a signal ignored when the shell started stays ignored (a non-interactive shell cannot trap it): listed as ''
  if not S.inter then
    local c = {}
    for k, v in pairs(T) do
      c[k] = v
    end
    for n = 1, 64 do
      if c[n] == nil and R.startign(S, n) then
        c[n] = ""
      end
    end
    T = c
  end
  if not keys then
    keys = {}
    for k in pairs(T) do
      keys[#keys + 1] = k
    end
    sort(keys, function(x, y)
      local function o(z)
        if z == 0 then
          return -1
        end
        if type(z) == "number" then
          return z
        end
        return ({DEBUG = 100, ERR = 101, RETURN = 102})[z] or 103
      end
      return o(x) < o(y)
    end)
  end
  for _, k in ipairs(keys) do
    if T[k] then
      out("trap -- '" .. gsub(T[k], "'", "'\\''") .. "' " .. signame(k, S) .. "\n")
    elseif all then
      out("trap -- - " .. signame(k, S) .. "\n")
    end
  end
end
local trapb
BB.trap = function(S, a)
  local r = trapb(S, a)
  R.exitsigs(S)
  return r
end
trapb = function(S, a)
  local i = 2
  local fl = {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in sub(a[i], 2):gmatch(".") do
      if c == "l" or c == "p" or c == "P" then
        fl[c] = true
      else
        say(S, "trap: -" .. c .. ": invalid option")
        vp.write(2, "trap: usage: trap [-Plp] [[action] signal_spec ...]\n")
        return pf(S, 2)
      end
    end
    i = i + 1
  end
  if a[i] == "--" and (fl.p or fl.P or fl.l) then
    i = i + 1
  end
  if fl.p and fl.P then
    say(S, "trap: cannot specify both -p and -P")
    return pf(S, 2)
  end
  if fl.l then
    siglist()
    return 0
  end
  if fl.P and not a[i] then
    say(S, "trap: -P requires at least one signal name")
    return 2
  end
  if fl.p or fl.P then
    if not a[i] then
      trapprint(S, nil, S.opts.posix)
      return 0
    end
    -- (each in its turn: an invalid signal is told there, and fails the command)
    local st = 0
    for j = i, #a do
      local k = sigkey(a[j])
      if not k then
        say(S, "trap: " .. a[j] .. ": invalid signal specification")
        st = 1
      elseif fl.P then
        local T = X.trapview(S)
        if T[k] then
          out(T[k] .. "\n")
        end
      else
        trapprint(S, {k}, S.opts.posix)
      end
    end
    return st
  end
  if a[i] == "--" then
    i = i + 1
  end
  if not a[i] then
    trapprint(S)
    return 0
  end
  local act = a[i]
  local sigs = {}
  -- one operand that names no condition (foo, 99, -) is a usage error; posix mode: an action and no condition
  -- is one too (a number alone still resets)
  if not a[i + 1] and sigkey(act) == nil then
    vp.write(2, "trap: usage: trap [-Plp] [[action] signal_spec ...]\n")
    return pf(S, 2)
  end
  if S.opts.posix and not a[i + 1] and not match(act, "^%d+$") then
    vp.write(2, "trap: usage: trap [-Plp] [[action] signal_spec ...]\n")
    return pf(S, 2)
  end
  -- (a signal's number first: all are reset; another number is an action)
  if (sigkey(act) ~= nil and not a[i + 1]) or act == "-" or (match(act, "^%d+$") and sigkey(act) ~= nil) then
    -- reset (an invalid one is reported, the others are reset)
    local st = 0
    for j = (act == "-" and i + 1 or i), #a do
      local k = sigkey(a[j])
      if not k then
        say(S, "trap: " .. a[j] .. ": invalid signal specification")
        st = 1
        -- (one a function or sourced file that is not traced does not see: left as it is, bash)
      elseif (k == "DEBUG" or k == "RETURN") and S.dbgoff and (S.depth > 0 or (S.sourcing or 0) > 0) then
        -- (a RETURN trap the function set itself is its own: removing it gives back the one there when it was called,
        -- which it does not run, bash)
        if k == "RETURN" and S.depth > 0 and S.retgen ~= S.retgen0 then
          S.traps.RETURN = S.retent
          S.retgen = S.retgen0
        end
      elseif k == "DEBUG" or k == "RETURN" then
        S.traps[k] = nil
        if k == "DEBUG" then
          X.dbgsync(S)
        end
      else
        local r = B.trap(S, {"trap", "-", tostring(k == "ERR" and "ERR" or k)})
        if r ~= 0 then
          st = r
        end
      end
    end
    S.ptraps = nil
    return st
  end
  if act ~= "" and i < #a then R.trapparser(S) end
  local st = 0
  for j = i + 1, #a do
    local k = sigkey(a[j])
    if not k then
      say(S, "trap: " .. a[j] .. ": invalid signal specification")
      st = 1
    elseif k == "DEBUG" or k == "RETURN" then
      S.traps[k] = act
      if k == "DEBUG" then
        if (S.depth > 0 or (S.sourcing or 0) > 0) and act ~= "" and act ~= "-" then
          S.dbgoff = false
        end
        X.dbgsync(S)
      else
        S.retgen = (S.retgen or 0) + 1
      end
    else
      local r = B.trap(S, {"trap", act, tostring(k)})
      if r ~= 0 then
        st = r
      end
    end
  end
  S.ptraps = nil
  return st
end

return {
  SIGN = SIGN,
  sigkey = sigkey,
  siglist = siglist,
}
