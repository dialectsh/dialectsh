-- SPDX-License-Identifier: MIT
-- rt/bash_dirs.lua: directory stack, wait and umask.
local R, vp = R, vp
local X = R.need("bash")
local B, BB = R.builtin, X.BB
local concat = table.concat
local sub, match, gsub, format = string.sub, string.match, string.gsub, string.format
local tointeger = math.tointeger
local say, scalar = X.say, X.scalar
local out = R.need("bash_options").out

-- directories ------------------------------------------------------------------------------------
-- the stack as bash numbers it: 0 the working directory, then the pushed ones, newest first
-- (no working directory to be had, a removed one forgotten: dirs tells it and shows bash's stand-in)
local NOCWD = ": error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n"
local function dstack(S, who)
  local c = S.cwd or vp.getcwd()
  if not c then
    if who then
      vp.write(2, who .. NOCWD)
    end
    c = "<no current directory>"
  end
  local o = {c}
  local d = S.dirstack or {}
  for k = #d, 1, -1 do
    o[#o + 1] = d[k]
  end
  return o
end
local function dset(S, l)
  local d = {}
  for k = #l, 2, -1 do
    d[#d + 1] = l[k]
  end
  S.dirstack = d
end
local function dtilde(S, p, long)
  local h = scalar(S, "HOME")
  if long or not h or h == "" or h == "/" then
    return p
  end
  if p == h then
    return "~"
  end
  if sub(p, 1, #h + 1) == h .. "/" then
    return "~" .. sub(p, #h + 1)
  end
  return p
end
local function dshow(S, l, long, lines, num)
  if num then
    for k, p in ipairs(l) do
      out(format("%2d  %s\n", k - 1, dtilde(S, p, long)))
    end
    return
  end
  local o = {}
  for k, p in ipairs(l) do
    o[k] = dtilde(S, p, long)
  end
  out(concat(o, lines and "\n" or " ") .. "\n")
end
-- +N counts from the left (0 the working directory), -N from the right; nil when outside the stack
local function dindex(l, x)
  local sgn, n = match(x, "^([+-])(%d+)$")
  n = n and tointeger(tonumber(n))
  if not n then
    return nil
  end
  local k = sgn == "+" and n + 1 or #l - n
  if k < 1 or k > #l then
    return nil, n
  end
  return k
end
BB.dirs = function(S, a)
  local fl, pick = {}, nil
  for k = 2, #a do
    local x = a[k]
    -- (what follows is not looked at, bash)
    if x == "--" then
      break
    end
    if match(x, "^[+-]%d+$") and tointeger(tonumber(sub(x, 2))) then
      pick = x
    elseif match(x, "^%-[clpv]$") then
      fl[sub(x, 2)] = true
    elseif match(x, "^[+-]") then
      say(S, "dirs: " .. x .. ": invalid number")
      vp.write(2, "dirs: usage: dirs [-clpv] [+N] [-N]\n")
      return 2
    else
      say(S, "dirs: " .. x .. ": invalid option")
      vp.write(2, "dirs: usage: dirs [-clpv] [+N] [-N]\n")
      return 2
    end
  end
  if fl.c then
    S.dirstack = {}
    return 0
  end
  local l = dstack(S, "dirs")
  if pick then
    local k, n = dindex(l, pick)
    if not k then
      say(S, "dirs: " .. (#l == 1 and "directory stack empty" or n .. ": directory stack index out of range"))
      return 1
    end
    if fl.v then
      out(format("%2d  %s\n", k - 1, dtilde(S, l[k], fl.l)))
    else
      out(dtilde(S, l[k], fl.l) .. "\n")
    end
    return 0
  end
  dshow(S, l, fl.l, fl.p, fl.v)
  return 0
end
-- pwd: -L the directory the shell keeps (as cd made it), -P the physical one; the last of them counts (set -o
-- physical: -P); getcwd failing (a removed directory) is told, status 1
BB.pwd = function(S, a)
  local opts, i = X.getopt(S, a, 2, "LP", "pwd [-LP]")
  if not opts then
    return i
  end
  local phys = S.opts.physical or false
  for _, o in ipairs(opts) do
    phys = o[1] == "P"
  end
  local d = not phys and S.cwd
  if not d then
    d = vp.getcwd()
    -- (bash: told without a line number; the directory it kept is forgotten)
    if not d then
      vp.write(2, "pwd: error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n")
      S.cwd = nil
      return 1
    end
  end
  -- (posix mode: -P sets PWD to what it found)
  if phys and S.opts.posix then
    S.cwd = d
    pcall(R.set, S, "PWD", d)
  end
  out(d .. "\n")
  return 0
end
-- pushd/popd arguments: -n anywhere, the first operand taken (-- before one), a - word that is no +N/-N refused
local DUSE = {pushd = "pushd [-n] [+N | -N | dir]", popd = "popd [-n] [+N | -N]"}
local function dargs(S, a, name)
  local nocd, x, k = false, nil, 2
  -- (where x is, and whether -n came before it; lit: after --, pushd's +N is a directory)
  local xk, nb, lit
  while a[k] do
    local w = a[k]
    if w == "-n" then
      nocd = true
    elseif w == "--" then
      if x == nil then
        x = a[k + 1]
        xk, nb = k + 1, nocd
        lit = true
      end
      k = k + 1
    elseif x == nil then
      if match(w, "^%-") and not match(w, "^%-%d+$") and not (name == "pushd" and w == "-") then
        say(S, name .. ": " .. w .. ": invalid number")
        vp.write(2, name .. ": usage: " .. DUSE[name] .. "\n")
        return nil, 2
      end
      x = w
      xk, nb = k, nocd
      -- (of several: popd's last is the one, each told when it is no index; pushd's last index after an index)
    elseif not lit and match(x, "^[+-]%d+$") and (name == "popd" or match(w, "^[+-]%d+$")) then
      if name == "popd" and not match(w, "^[+-]%d+$") then
        say(S, "popd: " .. w .. ": invalid argument")
        vp.write(2, "popd: usage: " .. DUSE[name] .. "\n")
        return nil, 2
      end
      x = w
      xk, nb = k, nocd
    end
    k = k + 1
  end
  -- (pushd DIR with any word after it, no -n before it: too many arguments)
  if name == "pushd" and x and xk and not nb and a[xk + 1] ~= nil and not match(x, "^[+-]%d+$") then
    say(S, "pushd: too many arguments")
    return nil, 1
  end
  return nocd, x, lit
end
-- (the stack shown: a write error is told, the command still succeeds; zsh shows it only when interactive)
local function dshow0(S, name)
  if S.zsh and not S.inter then
    return 0
  end
  dshow(S, dstack(S))
  if S.wfail then
    local w = S.wfail
    S.wfail = nil
    X.wfail(S, name, w[1], w[2])
  end
  return 0
end
BB.pushd = function(S, a)
  local nocd, x, lit = dargs(S, a, "pushd")
  if nocd == nil then
    return x
  end
  if not (S.cwd or vp.getcwd()) then
    vp.write(2, "pushd" .. NOCWD)
    return 1
  end
  local l = dstack(S)
  if not x then
    -- (-n alone: nothing to do, even with no other directory, bash)
    if nocd then
      return 0
    end
    if #l < 2 then
      say(S, "pushd: no other directory")
      return 1
    end
    l[1], l[2] = l[2], l[1]
    local r = BB.cd(S, {"cd", "--", l[1]}, "pushd")
    if r ~= 0 then
      return r
    end
    l[1] = S.cwd or vp.getcwd()
    dset(S, l)
  elseif not lit and match(x, "^[+-]%d+$") then
    local k = dindex(l, x)
    -- (+0 and -0 there: the stack as it is)
    if #l == 1 and k ~= 1 then
      say(S, "pushd: directory stack empty")
      return 1
    end
    if not k then
      say(S, "pushd: " .. x .. ": directory stack index out of range")
      return 1
    end
    local o = {}
    for m = k, #l do
      o[#o + 1] = l[m]
    end
    for m = 1, k - 1 do
      o[#o + 1] = l[m]
    end
    if not nocd then
      local r = BB.cd(S, {"cd", "--", o[1]}, "pushd")
      if r ~= 0 then
        return r
      end
      o[1] = S.cwd or vp.getcwd()
    end
    dset(S, o)
    if nocd then
      return 0
    end
    -- (-n +N: the stack not shown)
  elseif x == "" and not nocd then
    say(S, "pushd: null directory")
    return 1
  else
    if nocd then
      table.insert(l, 2, x)
      dset(S, l)
    else
      local r = BB.cd(S, {"cd", "--", x}, "pushd")
      if r ~= 0 then
        return r
      end
      table.insert(l, 1, S.cwd or vp.getcwd())
      dset(S, l)
    end
  end
  return dshow0(S, "pushd")
end
BB.popd = function(S, a)
  -- (what follows -- is not looked at: a plain popd, bash)
  local nocd, x, lit = dargs(S, a, "popd")
  if lit then
    x = nil
  end
  if nocd == nil then
    return x
  end
  local l = dstack(S)
  -- (an empty argument: as -0, bash)
  if x == "" then
    x = "-0"
  end
  -- (an operand that is no index is told before an empty stack is)
  if x and not match(x, "^[+-]%d+$") then
    say(S, "popd: " .. x .. ": invalid argument")
    vp.write(2, "popd: usage: popd [-n] [+N | -N]\n")
    return 2
  end
  if #l == 1 then
    say(S, "popd: directory stack empty")
    return 1
  end
  local k = 1
  if x then
    if not match(x, "^[+-]%d+$") then
      say(S, "popd: " .. x .. ": invalid argument")
      vp.write(2, "popd: usage: popd [-n] [+N | -N]\n")
      return 2
    end
    k = dindex(l, x)
    if not k then
      say(S, "popd: " .. x .. ": directory stack index out of range")
      return 1
    end
  elseif nocd then
    k = 2
  end
  table.remove(l, k)
  if k == 1 and not nocd then
    local r = BB.cd(S, {"cd", "--", l[1]}, "popd")
    if r ~= 0 then
      return r
    end
    l[1] = S.cwd or vp.getcwd()
  end
  dset(S, l)
  return dshow0(S, "popd")
end
BB.wait = function(S, a)
  return B.wait(S, a)
end
-- umask: -p prints a command that restores the mask, -S symbolically
-- a mode for umask: octal (at most 07777), or symbolic clauses [ugoa]*([-+=][rwxXstugo]*)+ joined by commas; the
-- permissions u, g and o copy that class as it was before the whole mode; no class letter means all three
local function umaskmode(S, m)
  if match(m, "^%d") then
    if not match(m, "^[0-7]+$") or #gsub(m, "^0+", "") > 4 or tonumber(m, 8) > 4095 then
      say(S, "umask: " .. m .. ": octal number out of range")
      return nil
    end
    return tonumber(m, 8) & 511
  end
  -- the permissions the mask leaves
  local orig = (~vp.umask()) & 511
  local perm = orig
  local i = 1
  local function c()
    return sub(m, i, i)
  end
  local function bad(what)
    local ch = i <= #m and c() or "\0"
    say(S, "umask: `" .. ch .. "': invalid symbolic mode " .. what)
    return nil
  end
  while true do
    local who = 0
    while match(c(), "^[ugoa]$") do
      local w = c()
      who = who | (w == "u" and 448 or w == "g" and 56 or w == "o" and 7 or 511)
      i = i + 1
    end
    if who == 0 then
      who = 511
    end
    if not match(c(), "^[-+=]$") then
      return bad("operator")
    end
    while match(c(), "^[-+=]$") do
      local op = c()
      i = i + 1
      local v = 0
      while i <= #m and c() ~= "," and not match(c(), "^[-+=]$") do
        local p = c()
        if p == "r" then
          v = v | 4
        elseif p == "w" then
          v = v | 2
        elseif p == "x" then
          v = v | 1
        elseif p == "X" then
          if orig & 73 ~= 0 then
            v = v | 1
          end
        elseif p == "s" or p == "t" then
        elseif p == "u" then
          v = (orig >> 6) & 7
        elseif p == "g" then
          v = (orig >> 3) & 7
        elseif p == "o" then
          v = orig & 7
        else
          return bad("character")
        end
        i = i + 1
      end
      local bits = (v << 6 | v << 3 | v) & who
      if op == "=" then
        perm = (perm & ~who) | bits
      elseif op == "+" then
        perm = perm | bits
      else
        perm = perm & ~bits
      end
    end
    if i > #m then
      break
    end
    if c() ~= "," then
      return bad("operator")
    end
    i = i + 1
  end
  return (~perm) & 511
end
BB.umask = function(S, a)
  local i, p, sym = 2, false, false
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for ch in sub(a[i], 2):gmatch(".") do
      if ch == "p" then
        p = true
      elseif ch == "S" then
        sym = true
      else
        say(S, "umask: -" .. ch .. ": invalid option")
        vp.write(2, "umask: usage: umask [-p] [-S] [mode]\n")
        return 2
      end
    end
    i = i + 1
  end
  if a[i] == "--" then
    i = i + 1
  end
  local setting = a[i] ~= nil
  if a[i] then
    local n = umaskmode(S, a[i])
    if not n then
      return 1
    end
    vp.umask(n)
    if not sym then
      return 0
    end
  end
  if setting then
    p = false
  end
  if sym then
    local m = vp.umask()
    local function q(n)
      local x = 7 & ~(m >> n)
      return ((x & 4) > 0 and "r" or "") .. ((x & 2) > 0 and "w" or "") .. ((x & 1) > 0 and "x" or "")
    end
    out((p and "umask -S " or "") .. "u=" .. q(6) .. ",g=" .. q(3) .. ",o=" .. q(0) .. "\n")
  else
    out((p and "umask " or "") .. format("%04o", vp.umask()) .. "\n")
  end
  return 0
end
