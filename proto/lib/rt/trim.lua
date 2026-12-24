-- SPDX-License-Identifier: MIT
-- rt/trim.lua: text without the white space at its ends, in a time that grows with its length alone. The usual
-- "^%s*(.-)%s*$" and gsub("%s+$", "") try the end again at every blank of a run inside the text: a line with 200,000
-- blanks between two words takes them minutes. For all text that comes from outside
local M = {}

-- S without white space at its end
function M.right(s) return s:match("^.*%S") or "" end

-- S without white space at both ends
function M.both(s)
  local from = s:find("%S")
  return from and s:match("^.*%S", from) or ""
end

-- what follows the last SEP, one plain character, in S: all of S when it has none (s:match("[^/]*$") starts again at
-- every character of what is before the last "/")
function M.after(s, sep) return s:match("^.*%" .. sep .. "(.*)$") or s end
return M
