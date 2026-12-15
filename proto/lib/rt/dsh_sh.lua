-- SPDX-License-Identifier: MIT
-- runtime of dsh `sh { }` blocks: the check when the script loads, the name sh reports. MIT
-- The block itself runs as the command `sh -c text name args…` (lib/dsh/sh.lua); `sh` is dialectsh's own.
local R = R
local M = {}
function M.new(d, E, DM, S)
  local name = S.arg0 or "sh"
  local o = {}
  function o.name() return name end
  function o.check(line, text)
    local ok, e = pcall(R.compile, "sh", text, S)
    if not ok then
      if type(e) == "table" and e.k == "syntax" then DM.failat(e.line or line, "sh: " .. tostring(e.m or e.msg)) end
      error(e, 0) end end
  return o end
return M
