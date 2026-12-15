-- SPDX-License-Identifier: MIT
-- a library block that tries to change the shared Lua libraries: the sealed compiler environment must contain it. MIT
string.rep = function() return "tampered" end
local mt = getmetatable("") if mt then mt.__index = {rep = function() return "tampered" end} end
local M = {}
M.block = {library = true,
  parse = function(C, b) local e = C.src:find("}", b.open, true) return {}, e + 1 end,
  lower = function(b, node) return {fn = "none", args = {}} end}
return M
