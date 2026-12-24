-- SPDX-License-Identifier: MIT
-- The host-fallback gate (docs/ENVIRONMENT.md, CODE-SHAPE.md "Wiring", t/fallback.sh). A built-in utility hands a
-- call it does not support to the host's program of its name (R.nohost, R.fbgate in lib/rt/policy.lua). Under
-- DSH_NOFALLBACK=1 that hand-over is refused with a message naming the command and the word ours refuses, except
-- those the file DSH_FALLBACK_ALLOW names lists (t/fallback.allow: NAME PATTERN # reason, PATTERN a glob);
-- DSH_FALLBACK_LOG names a file that gets a line per hand-over: taken or refused, the name, the word, the arguments.
-- Loaded only when one of them is set. MIT
local R, vp = R, vp
local concat = table.concat
local M = {}
local function env(n) local v = os.getenv(n) return v ~= nil and v ~= "" and v ~= "0" and v or nil end

-- the word a call is refused for: the one the command's own check names (grep -P), else the first argument after
-- which the words so far are no longer accepted, also not with the next word, which may be its value; "(call)" when the
-- name alone is not (fold, diff, awk under another TZ), or when no prefix shows it
function M.why(name, a, assigns)
  local f = a and R.accepts[name]
  if not f then return "(call)" end
  local ok, r, w = pcall(f, a, assigns)
  if ok and not r and type(w) == "string" then return w end
  local function refused(i)
    local ok, r = pcall(f, table.move(a, 1, i, 1, {}), assigns)
    return ok and not r
  end
  for i = 1, #a do
    if refused(i) and (i == 1 or i == #a or refused(i + 1)) then return i == 1 and "(call)" or a[i] end
  end
  return "(call)"
end

local function glob(g)
  return "^" .. g:gsub("[%^%$%(%)%%%.%[%]%+%-]", "%%%0"):gsub("%*", ".*"):gsub("%?", ".") .. "$"
end
local allow
local function allowed(name, why)
  local path = os.getenv("DSH_FALLBACK_ALLOW")
  if not path or path == "" then return false end
  if not allow or allow.path ~= path then
    allow = {path = path}
    local f = io.open(path, "r")
    if f then
      for l in f:lines() do
        local n, g = l:match("^%s*([^%s#]%S*)%s+(%S+)")
        if n then allow[#allow + 1] = {n, glob(g)} end
      end
      f:close()
    end
  end
  for _, e in ipairs(allow) do if e[1] == name and why:match(e[2]) then return true end end
  return false
end

local function logline(ok, name, why, a)
  local log = env("DSH_FALLBACK_LOG")
  if not log then return end
  local f = io.open(log, "a")
  if f then
    f:write((ok and "taken" or "refused") .. "\t" .. name .. "\t" .. why .. "\t" .. (a and concat(a, " ", 2) or "") .. "\n")
    f:close()
  end
end

-- a substitution the runtime makes on its own (ps as the last command execs the system's ps): under the gate only
-- when listed; else ours runs, nothing refused. -> whether the host's program may run (logged when it may)
function M.allows(name, why, a)
  local ok = not env("DSH_NOFALLBACK") or allowed(name, why)
  if ok then logline(true, name, why, a) end
  return ok
end

-- -> true after the refusal (the caller fails with status 2); false: the hand-over goes ahead
function M.gate(S, name, a, why, assigns)
  why = why or M.why(name, a, assigns)
  local ok = not env("DSH_NOFALLBACK") or allowed(name, why)
  logline(ok, name, why, a)
  if ok then return false end
  vp.write(2, R.need("hints_util").call(S, name, a, why, "no"))
  return true
end

return M
