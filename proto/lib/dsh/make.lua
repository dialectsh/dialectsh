-- SPDX-License-Identifier: MIT
-- dsh sublanguage `make { … }`: Makefile rules inside a dsh script, as tasks of the script (spec/11-make.md). MIT
-- The rules join the script's task engine: a dsh task can depend on a make target and the other way round, and
-- the script's arguments can name either. The block's common indentation (spaces) is removed first; recipe lines then
-- start with a tab as in any Makefile. Checked when the script loads; messages carry the dsh line.
local sub = string.sub
local SH = require("sh")
local M = {}
M.block = {
  fence = true,
  parse = function(C, b)
    local e, text
    if b.fence then text, e = sub(C.src, b.fence.a, b.fence.z), b.fence.e + 1
    else e = SH.scanner(C.src, C.fail)(b.open + 1, "}") text = sub(C.src, b.open + 1, e - 2) end
    text = text:gsub("\r\n", "\n")              -- a CRLF script: the recipe lines end at LF, without the CR
    if C.span then C.span("make", b.open + 1, e - 2) end
    local min
    for l in text:gmatch("[^\n]+") do if l:find("%S") then local n = #l:match("^ *") if not min or n < min then min = n end end end
    if min and min > 0 then text = text:gsub("[^\n]+", function(l) return l:sub(1, min):find("^ *$") and l:sub(min + 1) or l end) end
    return {text = text, line = C.lineof(b.open)}, e end,
  -- dialectsh --check: the rules as the script's load checks them (lib/runtime.lua R.blockcheck)
  verify = function(b, node) return {lang = "make", line = b.line, text = node.text, nline = node.line} end,
  lower = function(C, b, node)
    local padded = string.rep("\n", node.line - 1) .. node.text
    C.prologue("__d.B.make.check(" .. b.line .. ", " .. C.q(padded) .. ")")
    local f = C.F(b.line, "__d.B.make.load(" .. b.line .. ", " .. C.q(padded) .. ")") f.call = true return f end}
return M
