-- SPDX-License-Identifier: MIT
-- Replace a name tar extraction finds taken: the new entry is made in a private directory beside it and renamed over
-- it, so the old one stays until the new one is complete and after any failure.
local dfs = R.dfs()
return function(P)
  local check = R.need("python/oshost").new(P, {}).check
  local function replace(target, fill)
    local h <close> = check(target, nil, dfs.hold(target, false))
    local fd, file, dir = h:temp(438)
    if not fd then check(target, nil, nil, file, dir) end
    local cleanup <close> = setmetatable({}, {__close = function()
      if fd then dfs.closefd(fd) end
      -- (still there after a rename over another link to the same file, which does nothing)
      file:unlink()
      file:close()
      dir:unlink(true)
      dir:close()
    end})
    if type(fill) == "string" then
      check(target, nil, dfs.write(fd, fill))
      local open = fd
      fd = nil
      dfs.closefd(open)
    else
      check(target, nil, file:unlink())
      check(target, nil, fill(file))
    end
    check(target, nil, dfs.renameh(file, h))
  end
  local M = {}
  function M.symlink(link, target) replace(target, function(file) return file:symlink(link) end) end
  function M.link(source, target)
    local from <close> = check(source, target, dfs.hold(source, false))
    replace(target, function(file) return dfs.linkh(from, file) end)
  end
  function M.file(data, target) replace(target, data) end
  return M
end
