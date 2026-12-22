-- SPDX-License-Identifier: MIT
local vp, R = vp, R
local say = R.say
local M = {}
M.getopts = function(S, a)
  local spec, name = a[2], a[3]
  if not name then
    if S.bash then
      vp.write(2, "getopts: usage: getopts optstring name [arg ...]\n")
    else
      say(S, "getopts: usage")
    end
    return 2
  end
  local args = a[4] and table.move(a, 4, #a, 1, {}) or S.pos
  local ov = R.get(S, "OPTIND")
  local ind = tonumber(ov or "1") or 1
  if S.dialect == "sh" and (ind < 0 or not math.tointeger(ind)) then
    R.die(S, "getopts: invalid OPTIND: " .. ov, 2)
  end
  local orec = S.vars.OPTIND
  local go = orec and orec.go
  -- (bash: the index is read as atoi reads it, into a C int: its leading whole number, 0 for none, strtol's bound past
  -- 64 bits, then its low 32 bits; OPTIND that could not be set, readonly, leaves getopts at the place it reached,
  -- which
  -- it keeps for itself: go.failed, as the value it was left with may be none)
  if S.bash then
    local w = ov and (ov:match("^%s*([-+]?%d+)") or "0") or "1"
    ind = math.tointeger(tonumber(w)) or (w:sub(1, 1) == "-" and math.mininteger or math.maxinteger)
    ind = ((ind + 0x80000000) & 0xffffffff) - 0x80000000
    if go and go.failed and go.stuck == ov then ind = go.ind end
  end
  -- (bash: OPTIND below 1 or no whole number starts the parse again; OPTIND keeps its attributes and is set as any
  -- assignment sets it, so a readonly one is told and stays)
  if ind == 0 or S.bash and (math.tointeger(ind) == nil or ind < 1) then
    ind = 1
    go = nil
  end
  -- (new arguments: the place in a word starts again; bash keeps it while OPTIND is not assigned, whatever the words)
  local src = a[4] and table.concat(args, "\0") or S.pos
  if go and go.restart == src then ind = 1
  elseif go and go.advance and go.ind == ind then ind = ind + 1 end
  local off = (go and go.ind == ind and (go.src == src or S.bash)) and go.off or 1
  local quiet = spec:sub(1, 1) == ":"
  -- sh exposes the next argument index even while scanning a group of flags.
  if not S.bash and off > 1 then ind = ind - 1 end
  local arg = args[ind]
  -- (a place past the end of a word that has changed under it: the word from its start)
  if S.bash and arg and off > #arg then off = 1 end
  -- (bash: inside a word, getopts goes on in it whatever OPTIND was set to since, but 1)
  if S.bash and go and go.src == src and go.word and go.off > 1 and ind <= #args then
    arg = go.word
    off = go.off
  end
  -- (bash: OPTARG unset keeps its attributes: declare -x OPTARG)
  -- (bash: unset as unset -v does it, a caller's local taken away and the one beneath shown)
  local function noarg()
    local r = S.vars.OPTARG
    if S.bash and r and r.ro then
      S.vars.OPTARG = nil
    elseif S.bash and r then
      R.bx.BB.unset(S, {"unset", r.n and "-n" or "-v", "OPTARG"})
    else
      S.vars.OPTARG = nil
    end
  end
  -- (bash: an option that takes no argument leaves OPTARG there with no value, its attributes kept)
  local function flagarg()
    if not S.bash then return noarg() end
    local r = S.vars.OPTARG
    if not r then
      S.vars.OPTARG = {x = S.opts.allexport or nil}
    elseif not r.a and not r.A and not r.ro then
      r.v = r.i and "0" or nil
    end
  end
  -- (bash: a readonly OPTARG is told, getopts goes on)
  local function optarg(v)
    local ok, e = pcall(R.set, S, "OPTARG", v)
    if not ok and not (S.bash and type(e) == "table" and e.k == "abort") then error(e, 0) end
  end
  -- getopt(3)'s wording under $0, silenced by OPTERR=0
  local function gomsg(msg)
    local oe = R.get(S, "OPTERR")
    if oe and oe ~= "" and (tonumber(oe:match("^%s*([-+]?%d*)")) or 0) == 0 then return end
    vp.write(2, (S.arg0 or S.dialect) .. ": " .. msg .. "\n")
  end
  local function fin(c, st, flag)
    -- Native zsh exposes the current index through the last flag in a cluster.
    -- Advance on the following call, unless the option consumed a value.
    local advance = S.zsh and flag and off == 1 and not R.bx.Z.opt(S, "posixbuiltins")
    if advance then ind = ind - 1 end
    if not S.bash and off > 1 then ind = ind + 1 end
    -- An invalid destination fails the assignment after the option was
    -- consumed. Preserve OPTARG and advance OPTIND even in that case.
    local invalid = not S.bash and not name:match("^[%a_][%w_]*$")
    local ok, e
    if not invalid then ok, e = pcall(R.set, S, name, c) end
    local ok2, e2 = pcall(R.set, S, "OPTIND", tostring(ind))
    local rr = S.vars.OPTIND
    if rr then
      rr.go = {
        ind = ind, off = off, src = src, advance = advance, word = off > 1 and arg or nil, failed = not ok2 or nil,
        stuck = not ok2 and R.get(S, "OPTIND") or nil
      }
    end
    -- bash: a readonly name fails getopts (1 at the end of the options, else 2); a readonly OPTIND is only told
    if not ok2 and not (S.bash and type(e2) == "table" and e2.k == "abort") then error(e2, 0) end
    if invalid then
      say(S, "getopts: " .. name .. ": bad variable name")
      return 2
    end
    if not ok then
      if S.bash and type(e) == "table" and e.k == "abort" then return st == 1 and 1 or 2 end
      error(e, 0)
    end
    return st
  end
  local plus = S.zsh and arg and arg:sub(1, 1) == "+"
  if not arg or (off == 1 and (#arg < 2 or (not plus and arg:sub(1, 1) ~= "-"))) then
    noarg()
    if ind > #args + 1 then ind = S.bash and #args + 1 or 1 end
    return fin("?", 1)
  end
  if off == 1 and arg == "--" then
    ind = ind + 1
    noarg()
    return fin("?", 1)
  end
  if off == 1 then off = 2 end
  local c = arg:sub(off, off)
  off = off + 1
  local at = c ~= ":" and spec:find(c, 1, true)
  local rest = arg:sub(off)
  if off > #arg then
    ind = ind + 1
    off = 1
  end
  if not at then
    if quiet then
      optarg(c)
    else
      noarg()
      if S.zsh then R.bx.Z.opterror(S, arg:sub(1, 1) .. c, false)
      else gomsg("illegal option -- " .. c) end
    end
    return fin("?", 0, true)
  end
  if spec:sub(at + 1, at + 1) == ":" then
    if off ~= 1 then
      optarg(rest)
      ind = ind + 1
      off = 1
    else
      if rest == "" then
        local v = args[ind]
        if not v then
          ind = ind
          if quiet then
            optarg(c)
            return fin(":", 0, true)
          end
          noarg()
          if S.zsh then R.bx.Z.opterror(S, arg:sub(1, 1) .. c, true)
          else gomsg("option requires an argument -- " .. c) end
          return fin("?", 0, true)
        end
        ind = ind + 1
        optarg(v)
      else
        optarg(rest)
      end
    end
  else
    flagarg()
  end
  -- (bash: ? in the optstring is found, and then taken as the error it stands for: OPTARG ? when quiet, else unset)
  -- (one taking an argument keeps it)
  if S.bash and c == "?" and spec:sub(at + 1, at + 1) ~= ":" then
    if quiet then
      optarg("?")
    else
      noarg()
    end
  end
  return fin(plus and "+" .. c or c, 0, spec:sub(at + 1, at + 1) ~= ":")
end
return M
