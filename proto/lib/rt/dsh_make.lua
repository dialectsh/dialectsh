-- SPDX-License-Identifier: MIT
-- runtime of dsh `make { }` blocks: compile with the make frontend, bind to the script's task engine. MIT
local R = R
local M = {}
function M.new(d, E, DM, S)
  local name = S.arg0 or "make"
  local o = {}
  local function compile(line, text)
    local ok, code = pcall(R.compile, "make", text, S)
    if not ok then if type(code) == "table" and code.k == "syntax" then DM.failat(code.line or line, "make: " .. tostring(code.m)) end error(code, 0) end
    return code end
  function o.check(line, text) compile(line, text) end
  function o.load(line, text)
    local m = R.need("make").bind(S, d, E, name, {}, true)
    local f, e = load(compile(line, text), "=" .. name, "t", {__m = m})
    if not f then DM.failat(line, "make: " .. tostring(e)) end
    f() end
  return o end
return M
