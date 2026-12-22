-- SPDX-License-Identifier: MIT
-- rt/loops.lua: the loop runners the sh and bash compilers emit for while, until and for. A whole loop runs under one
-- pcall: its condition and body are functions made once per loop, not per turn, and a turn makes no closure and
-- calls no pcall. A break, continue or other error comes back to the runner, which decides as R.loop does (break
-- and continue N, a failed jump, $? and S.noerr as they were) and starts the loop again where it goes on.
-- lib/runtime.lua loads it after R.loop.
local R = R
local pcall, type = pcall, type
local throw = R.throw

-- R.loop's decision on an error e from a loop's condition or body, S.loops already one down: true when the loop
-- stops, false when it goes on; any other error is raised again
local function catch(S, e)
  -- (a jump out of every loop by a failed break or continue, bash: the loop fails, errexit as for a command, no ERR
  -- trap)
  if type(e) == "table" and (e.k == "break" or e.k == "cont") and e.fail and not (e.n > 1 and S.loops > 0) then
    S.noerrst = true
    R.status(S, S.st or 1)
    return true
  end
  if type(e) == "table" then
    if e.k == "break" then
      if e.n > 1 and S.loops > 0 then throw("break", e.n - 1) end
      return true
    elseif e.k == "cont" then
      if e.n > 1 and S.loops > 0 then throw("cont", e.n - 1) end
      -- continue bypasses the normal check after a simple command.
      if S.dialect == "sh" then R.checksig(S) end
      return false
    end
  end
  error(e, 0)
end
R.loopcatch = catch

-- the turns of a while (neg: until) loop until its condition ends it; L.inc tells where an error came from, L.st is
-- the loop's status so far (the body's last)
local function turns(S, L)
  local c, b, neg = L.c, L.b, L.neg
  while true do
    L.inc = true
    S.noerr = S.noerr + 1
    c(S)
    S.noerr = S.noerr - 1
    L.inc = false
    if (S.st == 0) == neg then return end
    b(S)
    L.st = S.st
  end
end

-- R.whilel(S, cond, body, neg, bash): a while or until loop; S.st is its status after it. Break in the condition:
-- status 0 in sh; in bash a while's is break's, an until's the body's last. Continue in the condition: the condition
-- again, except in a bash until, which it ends. A loop whose condition ends it leaves bash's PIPESTATUS as the
-- condition's.
function R.whilel(S, c, b, neg, bash)
  local L = {c = c, b = b, neg = neg or false, st = 0, inc = false}
  local nerr = S.noerr
  while true do
    S.loops = (S.loops or 0) + 1
    local ok, e = pcall(turns, S, L)
    S.loops = S.loops - 1
    if ok then
      if bash then S.pipestatus = S.pipestatus or {S.st} end
      break
    end
    local inc = L.inc
    L.inc = false
    if inc then S.noerr = nerr end
    local stop = catch(S, e)
    if inc and stop then
      if bash and not neg then L.st = S.st elseif not bash then L.st = 0 end
      break
    end
    if stop then
      L.st = S.st
      break
    end
    if inc and bash and neg then break end
    if not inc then L.st = S.st end
  end
  S.st = L.st
end

-- the turns of an sh for loop from word L.i on
local function forturns(S, L)
  local a, n, b = L.a, L.n, L.b
  for i = L.i, #a do
    L.i = i + 1
    R.set(S, n, a[i])
    b(S)
  end
end

-- R.forl(S, name, words, body): sh's for loop; an empty list leaves status 0, else the body's last
function R.forl(S, n, a, b)
  if #a == 0 then S.st = 0 end
  local L = {a = a, n = n, b = b, i = 1}
  while true do
    S.loops = (S.loops or 0) + 1
    local ok, e = pcall(forturns, S, L)
    S.loops = S.loops - 1
    if ok or catch(S, e) then return end
  end
end
