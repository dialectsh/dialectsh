-- SPDX-License-Identifier: MIT
-- rt/bash_hash.lua: the command hash table.
local R, vp = R, vp
local X = R.need("bash")
local B, BB = R.builtin, X.BB
local sub, find, match, format = string.sub, string.find, string.match, string.format
local say = X.say
local Options = R.need("bash_options")
local out = Options.out
local opton = Options.opton

-- hash: the commands found on PATH, with the times each ran, in bash's table order (256 buckets); emptied when
-- PATH is assigned. A name hashed with -p runs that file
local function htable(S)
  local t = S.hashed
  if not t then
    t = {A = {}, K = {}, Hnb = 256}
    S.hashed = t
  end
  return t
end
function X.hashset(S, name, path)
  local t = htable(S)
  X.aput(t.A, name, {p = path, hits = 0, set = true})
  X.akey(t, name)
end
-- a hashed path as type and hash -t show it: one found by a relative PATH entry as ./DIR/NAME, hash -p's as given
function X.hshow(h)
  local p = h.p
  if not h.set and sub(p, 1, 1) ~= "/" and sub(p, 1, 2) ~= "./" then
    p = "./" .. p
  end
  return p
end
function X.hashuse(S, name, path)
  if find(name, "/", 1, true) or not opton(S, "hashall") then
    return
  end
  local t = htable(S)
  local h = t.A[name]
  if h then
    h.hits = h.hits + 1
    return
  end
  path = path or X.bwhich(S, name)
  if not path then
    return
  end
  -- (posix: a file that would not run is not remembered)
  if S.opts.posix and not vp.access(path, "x") then
    return
  end
  local w, dot, rel = R.which(S, name)
  X.aput(t.A, name, {p = path, hits = 1, chkdot = w == path and dot and sub(path, 1, 1) == "/" or nil, rel = w == path and rel or nil})
  X.akey(t, name)
end
-- every executable file of that name on PATH, in PATH's order
function X.pathall(S, name)
  if find(name, "/", 1, true) then
    local p = X.bwhich(S, name)
    return p and {p} or {}
  end
  local o = {}
  for d in ((R.get(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do
    d = R.tildepath(S, d)
    local p = d == "" and "./" .. name or sub(d, -1) == "/" and d .. name or d .. "/" .. name
    local st = vp.stat(p)
    if st and st.type ~= "d" and vp.access(p, "x") and not R.execignored(S, p) then
      o[#o + 1] = p
    end
  end
  return o
end
BB.hash = function(S, a)
  local fl, i, path = {}, 2, nil
  while a[i] and match(a[i], "^%-.") do
    local x = a[i]
    if x == "--" then
      i = i + 1
      break
    end
    local k = 2
    while k <= #x do
      local c = sub(x, k, k)
      if c == "p" then
        local v = sub(x, k + 1)
        if v == "" then
          i = i + 1
          v = a[i]
        end
        if not v then
          say(S, "hash: -p: option requires an argument")
          vp.write(2, "hash: usage: hash [-lr] [-p pathname] [-dt] [name ...]\n")
          return 2
        end
        path = v
        k = #x + 1
      elseif find("dlrt", c, 1, true) then
        fl[c] = true
        k = k + 1
      else
        say(S, "hash: -" .. c .. ": invalid option")
        vp.write(2, "hash: usage: hash [-lr] [-p pathname] [-dt] [name ...]\n")
        return 2
      end
    end
    i = i + 1
  end
  if not opton(S, "hashall") then
    say(S, "hash: hashing disabled")
    return 1
  end
  local t = htable(S)
  local names = {}
  for k = i, #a do
    names[#names + 1] = a[k]
  end
  if (fl.d or fl.t) and #names == 0 then
    say(S, "hash: -" .. (fl.d and "d" or "t") .. ": option requires an argument")
    return 1
  end
  if fl.r then
    t.A, t.K, t.H = {}, {}, nil
  end
  if path and #names == 0 then
    vp.write(2, "hash: usage: hash [-lr] [-p pathname] [-dt] [name ...]\n")
    return 2
  end
  if #names == 0 then
    if fl.r then
      return 0
    end
    local ks = X.aorder(t)
    -- (posix mode: nothing)
    if #ks == 0 then
      if not fl.l and not S.opts.posix then
        out("hash: hash table empty\n")
      end
      return 0
    end
    if not fl.l then
      out("hits\tcommand\n")
    end
    for _, n in ipairs(ks) do
      local h = t.A[n]
      if fl.l then
        out("builtin hash -p " .. X.xq(h.p) .. " " .. X.xq(n) .. "\n")
      else
        out(format("%4d\t%s\n", h.hits, h.p))
      end
    end
    return 0
  end
  local st = 0
  for _, n in ipairs(names) do
    if path then
      local ps = vp.stat(path)
      if ps and ps.type == "d" then
        say(S, "hash: " .. path .. ": Is a directory")
        st = 1
        -- (any other path is taken as it is)
      elseif not find(n, "/", 1, true) then
        X.hashset(S, n, path)
      end
    elseif fl.d then
      if t.A[n] then
        X.aput(t.A, n, nil)
        X.adel(t, n)
      else
        say(S, "hash: " .. n .. ": not found")
        st = 1
      end
    elseif fl.t then
      local h = t.A[n]
      if h then
        h.hits = h.hits + 1
      end
      if h then
        h = X.checkdot(h, n)
      end
      if not h then
        say(S, "hash: " .. n .. ": not found")
        st = 1
      elseif fl.l then
        out("builtin hash -p " .. h.p .. " " .. n .. "\n")
        -- (as it is: bash quotes neither here)
      elseif #names > 1 then
        out(n .. "\t" .. X.hshow(h) .. "\n")
      else
        out(X.hshow(h) .. "\n")
      end
    elseif not find(n, "/", 1, true) and not S.funcs[n] and not ((BB[n] or B[n]) and not (S.bdisabled and S.bdisabled[n])) then
      local p = X.bwhich(S, n, true)
      -- (not found: what was hashed for it goes)
      if not p then
        say(S, "hash: " .. n .. ": not found")
        st = 1
        if t.A[n] then
          X.aput(t.A, n, nil)
          X.adel(t, n)
        end
      else
        local w, dot, rel = R.which(S, n)
        X.aput(t.A, n, {p = p, hits = 0, chkdot = w == p and dot and sub(p, 1, 1) == "/" or nil, rel = w == p and rel or nil})
        X.akey(t, n)
      end
    end
  end
  return st
end
