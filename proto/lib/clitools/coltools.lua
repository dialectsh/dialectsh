-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- coltools: helpers shared by the small text tools (column, join, numfmt).
--   quote(s)  -> GNU quote() form: 'x' in the C locale, ‘x’ in a UTF-8 locale (LC_ALL > LC_CTYPE > LANG)
--   width(s)  -> display width of a UTF-8 string (unicode.width: CJK/emoji wide = 2, combining = 0; invalid bytes = 1)
--   lines(s)  -> iterator over lines (without "\n"; a final line without newline is still returned)
local M = {}

local function utf8_locale()
  local l = os.getenv("LC_ALL"); if not l or l == "" then l = os.getenv("LC_CTYPE") end
  if not l or l == "" then l = os.getenv("LANG") end
  return l and (l:lower():find("utf%-?8") ~= nil) or false
end
M.utf8 = utf8_locale()
function M.quote(s)
  if M.utf8 then return "\226\128\152" .. s .. "\226\128\153" end
  return "'" .. s .. "'"
end

-- display width: the core's one shared table (Lua module `unicode`)
local unicode = require "unicode"
function M.cpwidth(c)
  local w = unicode.wcwidth(c)
  return w < 0 and 0 or w
end
function M.width(s) return unicode.width(s) end
function M.lines(s, sep)
  sep = sep or "\n"
  local pos = 1
  return function()
    if pos > #s then return nil end
    local e = s:find(sep, pos, true)
    local l
    if e then l = s:sub(pos, e - 1); pos = e + 1 else l = s:sub(pos); pos = #s + 1 end
    return l
  end
end
function M.readall(path)
  if path == nil or path == "-" then return io.read("a") or "" end
  local f, e = io.open(path, "rb")
  if not f then return nil, e end
  local s = f:read("a"); f:close(); return s
end
return M
