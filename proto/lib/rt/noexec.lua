-- SPDX-License-Identifier: MIT AND 0BSD
-- Execution rules adapted from Appubox appu_exec.c (0BSD).
-- Copyright (c) 2026 Appubox contributors. Permission to use, copy, modify, and/or distribute this software for any
-- purpose with or without fee is hereby granted. THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL
-- WARRANTIES WITH REGARD TO THIS SOFTWARE.

-- Linux access(X_OK) folds mount and mode checks together. Only relax the
-- mount check, or the Android app storage check under APPU_FILES.
local M = {}
local function proc(name)
  local f = R.rawopen("/proc/thread-self/" .. name)
  if not f then return "" end
  local t = f:read("a")
  f:close()
  return t or ""
end

local function permitted(st)
  local t = proc("status")
  local uid = tonumber(t:match("Uid:%s*(%d+)"))
  if not uid then return false end
  if uid == 0 then return st.mode & 73 ~= 0 end
  if uid == st.uid then return st.mode & 64 ~= 0 end
  local group = tonumber(t:match("Gid:%s*(%d+)")) == st.gid
  for g in (t:match("Groups:([^\n]*)") or ""):gmatch("%d+") do
    if tonumber(g) == st.gid then group = true end
  end
  return st.mode & (group and 8 or 1) ~= 0
end

function M.script(path, st)
  st = st or vp.stat(path)
  if not st or st.type ~= "f" or st.mode & 73 == 0 then return false end
  local fd = vp.open(path, "r")
  if not fd then return false end
  local opened = require("dfs").fstat2(fd)
  if not opened or opened.dev ~= st.dev or opened.ino ~= st.ino or not permitted(opened) then
    vp.close(fd)
    return false
  end
  local id = proc("fdinfo/" .. fd):match("mnt_id:%s*(%d+)")
  local file = vp.realpath("/proc/thread-self/fd/" .. fd)
  local head = vp.read(fd, 256)
  vp.close(fd)
  if not head or head:find("\0", 1, true) then return false end
  if head:sub(1, 2) == "#!" then
    local line = head:match("^[^\n]*")
    if #line >= 256 or not line:find("[^ \t]", 3) then return false end
    head = line:gsub("\r$", "")
  end
  local root = os.getenv("APPU_FILES")
  if root and file and root:sub(1, 1) == "/" then
    root = vp.realpath(root)
    if root and (root:match("^/data/") or root:match("^/mnt/expand/"))
        and file:sub(1, #root + 1) == root .. "/" then return head end
  end
  if not id then return false end
  local opts = ("\n" .. proc("mountinfo")):match("\n" .. id .. " %S+ %S+ %S+ %S+ (%S+)")
  return opts and ("," .. opts .. ","):find(",noexec,", 1, true) and head
end

-- Pass env its single kernel argument intact, including -S. Follow a
-- script interpreter on the same kind of storage with a bounded depth.
function M.interpreter(S, path, argv, head)
  for depth = 1, 5 do
    local ip, opt = head:match("^#![ \t]*([^ \t\n]+)[ \t]*([^\n]*)")
    if not ip then return nil, path .. ": Exec format error" end
    opt = opt:gsub("[ \t]+$", "")
    local name = ip:match("([^/]+)$")
    if name == "env" and opt ~= "" and opt:sub(1, 1) ~= "-" then
      local cmd, rest = opt:match("^([^ \t]+)[ \t]*(.*)$")
      local found = R.which(S, cmd)
      if found then ip, opt = found, rest end
    end
    if name and (ip == "/bin/" .. name or ip == "/usr/bin/" .. name) and not vp.stat(ip) then
      ip = R.which(S, name) or ip
    end
    local av = {ip}
    if opt ~= "" then av[2] = opt end
    av[#av + 1] = path
    table.move(argv, 2, #argv, #av + 1, av)
    if vp.access(ip, "x") then return ip, av end
    local st = vp.stat(ip)
    head = st and M.script(ip, st)
    if not head then
      return nil, ip .. ": bad interpreter: " .. (st and "Permission denied" or "No such file or directory")
    end
    path, argv = ip, av
  end
  return nil, path .. ": Too many levels of symbolic links"
end
return M
