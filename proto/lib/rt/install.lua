-- SPDX-License-Identifier: MIT
-- `dialectsh --install-links DIR [NAME...]` (spec/00-naming.md): the compatibility names (bash, make, jq ...) as
-- symbolic links to this binary in DIR, made only when asked for. An entry that is not already a link to this binary
-- is never replaced: then nothing at all is changed, and each such entry is named. MIT
local vp = vp
-- (under a policy each link is asked about as a write of its name, as a link the File API or Python makes)
local dfs = R.dfs()
local M = {}
-- the names of the tools dialectsh stands in for, and its own frontend names (which a package makes anyway)
M.COMPAT = {"sh", "bash", "make", "just", "ninja", "jq", "task", "nu", "zsh"}
-- the names made when none is given: zsh is early (scripts only, most of zsh's own tests still fail), so its link is
-- made only when named
M.DEFAULT = {"sh", "bash", "make", "just", "ninja", "jq", "task", "nu"}
M.OWN = {"dialectsh", "dialectsh-sh", "dialectsh-bash", "dialectsh-make", "dialectsh-just", "dialectsh-ninja",
  "dialectsh-jq", "dialectsh-task", "dialectsh-nu", "dialectsh-zsh"}
local function say(m) vp.write(2, "dialectsh: --install-links: " .. m .. "\n") end

-- the path the links point to: this binary, by its main name when that is the same file
local function target()
  local self = vp.realpath("/proc/self/exe") if not self then return nil end
  local me = dfs.stat(self)
  local main = self:gsub("[^/]*$", "dialectsh")
  -- A symlink here may itself be one of the names we are installing.
  local m = dfs.stat(main, true)
  if me and m and m.ino == me.ino and m.dev == me.dev then return main, me end
  return self, me
end

-- a link to TO made at tmp and renamed over the link at path; refused or failed, the old one stays and tmp goes
local function replace(to, tmp, path)
  local new <close>, e = dfs.hold(tmp, false)
  if not new then return nil, e end
  local old <close>, e2 = dfs.hold(path, false)
  if not old then return nil, e2 end
  local ok, msg = new:symlink(to)
  if not ok then return nil, msg end
  ok, msg = dfs.renameh(new, old)
  if not ok then new:unlink() end
  return ok, msg
end

function M.run(args)
  local dir = args[1]
  if not dir or dir == "" or dir:sub(1, 1) == "-" then
    say("usage: dialectsh --install-links DIR [NAME...]; the names are " .. table.concat(M.COMPAT, " ") .. " (all but zsh by default; zsh only when named)") return 2 end
  dir = dir:gsub("(.)/+$", "%1")
  local d = dfs.stat(dir)
  if not d or d.type ~= "d" then say(dir .. ": not a directory") return 2 end
  local known = {} for _, n in ipairs(M.COMPAT) do known[n] = true end for _, n in ipairs(M.OWN) do known[n] = true end
  local names = {} for i = 2, #args do names[#names + 1] = args[i] end
  if #names == 0 then names = M.DEFAULT end
  for _, n in ipairs(names) do if not known[n] then say(n .. ": not a name of dialectsh (" .. table.concat(M.COMPAT, " ") .. ", or dialectsh-NAME)") return 2 end end
  local to, me = target()
  if not to or not me then say("cannot find this binary (/proc/self/exe)") return 1 end
  -- first every entry is looked at; a single one that is not ours stops the whole request
  local plan, bad = {}, 0
  for _, n in ipairs(names) do
    local p = dir .. "/" .. n
    local l = dfs.stat(p, true)
    if not l then plan[#plan + 1] = {n, p, "made"}
    elseif l.type == "l" then
      local t = dfs.stat(p)
      if t and t.ino == me.ino and t.dev == me.dev then plan[#plan + 1] = {n, p, dfs.readlink(p) == to and "kept" or "replaced"}
      else bad = bad + 1 say(p .. ": a symbolic link to " .. tostring(dfs.readlink(p)) .. ", not to this binary; left alone") end
    elseif l.ino == me.ino and l.dev == me.dev then plan[#plan + 1] = {n, p, "kept"}
    else bad = bad + 1 say(p .. ": exists and is not a link to this binary; left alone") end
  end
  if bad > 0 then say("nothing was changed in " .. dir .. " (remove those entries first, or name the others)") return 1 end
  local st = 0
  for _, e in ipairs(plan) do
    local n, p, what = e[1], e[2], e[3]
    local ok, msg
    if what == "made" then ok, msg = dfs.symlink(to, p)
    elseif what == "replaced" then
      -- a new link beside it, renamed over it: the name is never missing
      ok, msg = replace(to, dir .. "/." .. n .. ".dialectsh-new", p)
    else ok = true end
    if ok then vp.write(1, what .. ": " .. p .. " -> " .. to .. "\n")
    else st = 1 say(p .. ": " .. tostring(msg)) end
  end
  return st
end

return M
