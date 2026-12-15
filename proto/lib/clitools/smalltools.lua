-- SPDX-License-Identifier: MIT
-- smalltools: the few C helpers filetype.lua needs (stat with type names, readlink), over the dfs module. MIT
local dfs = package.preload["dfs"]("dfs")
local TN = { f = "regular", d = "directory", l = "link", p = "fifo", c = "char", b = "block", s = "socket" }
local M = {}
function M.stat(path, follow) -- follow: true = stat, false/nil = lstat (as the original: follow flag selects stat)
  local a, e = dfs.stat(path, not follow)
  if not a then return nil, e end
  a.type = TN[a.type] or a.type
  return a
end
function M.readlink(path) return (dfs.readlink(path)) end
return M
