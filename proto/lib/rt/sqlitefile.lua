-- SPDX-License-Identifier: MIT
-- rt/sqlitefile.lua: how SQLite opens and removes files. Every open (database, journal, write-ahead log) is the
-- runtime's, so a policy sees it, and so is the question before SQLite removes a journal or a log: an open event with
-- ">", as for any utility that removes a file.
local M = {}

local function refused(path) return nil, path .. ": denied by policy" end

-- the function for dsql.hook (core/mod_sqlite.c). opened(path, fd, mode) and failed(errno) are optional.
function M.hook(opened, failed)
  -- The journals and logs whose removal was allowed when they were opened. Removing the journal is what commits a
  -- transaction, and a log that outlives its database's WAL mode spoils it, so a refusal must come before, not then.
  local removable = {}
  local function mayremove(path)
    local ok, e = R.askopen(R.cur, path, ">")
    if e == true then return refused(path) end
    return ok, e
  end
  return function(path, mode, ask, side)
    if mode == "d" then
      local known = removable[path]
      removable[path] = nil
      if known then return true end
      return mayremove(path)
    end
    local op = mode == "r" and "<" or "<>"
    -- ask: the file will not be opened (it is missing, or a link), but the policy is asked first, so its answer comes
    -- before what is there shows
    if ask then
      local _, e = R.askopen(R.cur, path, op)
      if e == true then return refused(path) end
      return true
    end
    if side then
      removable[path] = nil
      local ok, e = mayremove(path)
      if not ok then return nil, e end
    end
    local fd, e, no = R.open(R.cur, path, mode, op)
    if e == true then return refused(path) end
    if not fd then
      if failed then failed(no) end
      return nil, path .. ": " .. tostring(e)
    end
    if side then removable[path] = true end
    if opened then opened(path, fd, mode) end
    return fd
  end
end

return M
