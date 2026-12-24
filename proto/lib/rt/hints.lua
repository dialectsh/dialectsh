-- SPDX-License-Identifier: MIT
-- rt/hints.lua: the words of a refusal: what was refused, that the original program has it and ours does not, and what to
-- write instead (docs/behaviour.md, "Messages say what to write instead"). The features and their replacements are in
-- lib/rt/hints/NAME.lua, one table per frontend; hints/util.lua has the utilities. Loaded only when a message is
-- written. Every replacement a table names is run and compared by t/hints/run.py, so a new one needs a row there. MIT
local R, vp = R, vp
local M = {}

-- a name from a script or a file, for a message: a control character is shown as ^X, so it cannot drive the terminal
function M.vis(s)
  s = tostring(s):gsub("\194[\128-\159]", "?")
  return (s:gsub("%c", function(c) return "^" .. string.char(c:byte() ~ 64) end))
end
local vis = M.vis

local function env(n)
  local v = os.getenv(n)
  return v ~= nil and v ~= "" and v ~= "0"
end

-- whether the file P is this program after all: a script that starts it by its name (python3 on PATH, exec
-- dialectsh-python "$@")
local function wrapper(p)
  local f = io.open(p, "rb")
  local head = f and f:read(4096) or ""
  if f then f:close() end
  return head:sub(1, 2) == "#!" and (head:find("dialectsh", 1, true) or head:find("%f[%w]dsh%f[%W]")) ~= nil
end

-- the original program PROG on PATH, by its path, with the condition when a policy decides; nil when there is none or
-- it may not run. Not one file of many names (busybox, toybox), which has fewer options than the original, and not
-- this program under another name. starts: it runs commands, so untrusted without a policy it is not named. place: what
-- stands between the path and the condition
function M.program(S, prog, starts, place)
  if env("DSH_NOFALLBACK") then return nil end
  local policy = #R.hooks > 0
  if starts and not policy and vp.untrusted() then return nil end
  local path = S and R.get(S, "PATH") or os.getenv("PATH") or "/usr/bin:/bin"
  for d in path:gmatch("/[^:]*") do
    local p = d:gsub("/+$", "") .. "/" .. prog
    local st = vp.access(p, "x") and vp.stat(p)
    if st and st.type == "f" and not R.isself(p, st) then
      local base = (vp.realpath(p) or p):match("[^/]*$")
      if not base:find("^busybox") and not base:find("^toybox") and not base:find("^dialectsh") and not wrapper(p) then
        return vis(p) .. (place or "") .. (policy and " if the policy allows it" or "")
      end
    end
  end
  return nil
end

-- a hint that does not do all that the refused call would have done: then the original program is named too
local function partial(hint)
  return hint:find("leave it out", 1, true) or hint:find("nearest: ", 1, true) or hint:find("without it: ", 1, true)
    or hint:find("^no replacement")
end

-- the end of a message: the replacement, or the original program, or that there is none. "no replacement: WHY" says what
-- would be missing
function M.ending(hint, program)
  local why = hint and hint:match("^no replacement: (.*)")
  if hint and not why then return hint .. (program and partial(hint) and ", or run " .. program or "") end
  return program and "run " .. program or "there is no replacement here" .. (why and ": " .. why or "")
end

-- the row of a feature: its replacement; false when the table lists it without one; nil when the table does not have it.
-- like: {PATTERN, REPLACEMENT or false} for the names of a group, with a third field, the second result here, when the
-- original does not have them either; none: names without a replacement, with | between them
function M.find(area, key)
  local T = R.need("hints/" .. area)
  if T[key] then return T[key] end
  for _, x in ipairs(T.like or {}) do
    if key:find(x[1]) then return x[2], x[3] end
  end
  if ("|" .. (T.none or "") .. "|"):find("|" .. key .. "|", 1, true) then return false end
  return nil
end

-- a frontend's refusal: WHAT (as the frontend names it), then who has it and what to write instead. area: the table.
-- key: the row, when it is not WHAT itself. That the original has it is said only of what the table lists. The original
-- program is named when there is no replacement. A row of true: the message says itself what to do
function M.text(area, what, key, S)
  local tail = M.tail(area, key or what, S)
  return vis(what) .. (tail and ": " .. tail or "")
end

-- the same without WHAT, for a message in the original's own words; nil for a row of true
function M.tail(area, key, S)
  local T = R.need("hints/" .. area)
  local hint, neither = M.find(area, key)
  if hint == true then return nil end
  local program
  if T.program and (not hint or partial(hint)) then program = M.program(S, T.program, true, " in place of " .. T.program) end
  if hint == nil and not neither then
    return T.ours .. " does not know it: check the spelling" .. (program and ", or run " .. program or "")
  end
  local who = T.ref .. " has it, " .. T.ours .. " does not; "
  if neither then who = (neither ~= true and neither or T.neither or T.ref .. " does not have it either") .. "; " end
  return who .. M.ending(hint, program)
end

-- a complete message that may be a refusal, "unsupported: WHAT": with what to write instead; any other unchanged
function M.complete(area, message, S)
  local what = type(message) == "string" and message:match("^unsupported: (.*)")
  return what and "unsupported: " .. M.text(area, what, nil, S) or message
end
-- the same for an error value: a copy with the complete message (a script may hold the original)
function M.refusal(area, e, S)
  local copy = {}
  for k, v in pairs(e) do copy[k] = v end
  copy.m, copy.msg = M.complete(area, e.m, S), M.complete(area, e.msg, S)
  return copy
end

return M
