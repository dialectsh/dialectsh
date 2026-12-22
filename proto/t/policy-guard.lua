-- SPDX-License-Identifier: MIT
-- t/policy-writers.sh runs this in a copy of its fixture, under the policy that denies everything below no/: each call
-- of lib/rt/cmdguard.lua on a denied name fails with "Permission denied", and the same call on an allowed name works. MIT
local G = R.need("cmdguard")
local D = G.dfs
local function say(good, name, why) print((good and "ok guard " or "BAD guard ") .. name .. (good and "" or ": " .. tostring(why))) end
-- refused(NAME, results of the call): it must have been refused by the policy
local function refused(name, r, e, no)
  say(not r and tostring(e):find("Permission denied", 1, true) and no == 13, name .. " refused", e or r)
end
local function works(name, r, e) say(r, name .. " works", e) end
local function on(path, follow, fn)
  local h <close>, e, no = D.hold(path, follow)
  if not h then return nil, e, no end
  return fn(h)
end

local calls = {
  {"claim", "f", "no/s", function(h) return h:claim() end},
  {"chmod", "f", "no/s", function(h) return h:chmod(384) end},
  {"chown", "f", "no/s", function(h) return h:chown(-1, -1) end},
  {"utime", "f", "no/s", function(h) return h:utime(5, 0) end},
  {"symlink", "l1", "no/l1", function(h) return h:symlink("x") end},
  {"mkdir", "d1", "no/d1", function(h) return h:mkdir(448) end},
  {"temp", "f", "no/s", function(h)
    local fd, file, dir = h:temp(384)
    if not fd then return nil, file, dir end
    dfs = require("dfs")
    dfs.closefd(fd)
    file:unlink()
    return dir:unlink(true)
  end},
  {"open for reading", "f", "no/s", function(h) return h:open("rN") end},
  {"open for writing", "f", "no/s", function(h) return h:open("w") end},
  {"open of a new file", "n1", "no/n1", function(h) return h:open("wx", 384) end},
  {"renew", "g", "no/s", function(h) return h:renew() end},
  {"unlink", "crlf", "no/s", function(h) return h:unlink() end},
  {"rmtree", "d", "no/d", function(h) return h:rmtree() end},
  -- the tree itself may go, a name in it may not: nothing of it goes
  {"rmtree of a tree with a denied name", "a", "m", function(h) return h:rmtree() end},
}
for _, c in ipairs(calls) do
  refused(c[1], on(c[3], false, c[4]))
  works(c[1], on(c[2], false, c[4]))
end
say(vp.stat("m/x"), "rmtree kept the allowed names beside a denied one", "m/x is gone")
-- a followed link is judged by where it leads
refused("chmod through a link", D.chmod("lno", 384))
refused("utime through a link", D.utime("lno", 5))
refused("chown through a link", D.chown("lno", -1, -1))
works("chown of a link itself", D.chown("lno", -1, -1, true))
refused("open through a link", on("lno", true, function(h) return h:open("r") end))
refused("a name below a linked directory", on("dno/s", false, function(h) return h:unlink() end))
refused("a hold in a directory that is not there", D.hold("no/nodir/x"))

local function two(name, from, to, fn)
  local a <close> = D.hold(from, false)
  local b <close> = D.hold(to, false)
  return fn(a, b)
end
refused("renameh from", two("", "no/s", "n2", D.renameh))
refused("renameh to", two("", "g.new", "no/n2", D.renameh))
works("renameh", two("", "g.new", "n2", D.renameh))
-- a hard link would be a second path to a file
local r, e = two("", "f", "n3", D.linkh)
say(not r and e == "Operation not permitted", "linkh refused", e)
r, e = D.link("f", "n3")
say(not r and e == "Operation not permitted", "dfs.link refused", e)
refused("dfs.link to", D.link("f", "no/n3"))
r, e = D.mknod("n3", 4096 + 384, 0)
say(not r and e == "Operation not permitted" and not vp.stat("n3"), "dfs.mknod refused", e)
refused("dfs.mknod to", D.mknod("no/n3", 4096 + 384, 0))
refused("readat", on("no", true, function(h)
  local dir <close> = h:dir()
  return dir:readat("s", 100)
end))
works("readat", on(".", true, function(h) return h:readat("f", 100) end))

refused("dfs.mkdir", D.mkdir("no/d2", 448))
refused("dfs.symlink", D.symlink("x", "no/l2"))
refused("dfs.chown", D.chown("no/s", -1, -1))
works("dfs.chown", D.chown("f", -1, -1))
refused("dfs.rename from", D.rename("no/s", "n4"))
refused("dfs.rename to", D.rename("f", "no/n4"))
works("dfs.rename", D.rename("f", "n4"))
refused("os.remove", G.os.remove("no/s"))
refused("os.rename from", G.os.rename("no/s", "n5"))
refused("os.rename to", G.os.rename("n4", "no/n5"))
works("os.rename", G.os.rename("n4", "n5"))
works("os.remove", G.os.remove("n5"))
works("os.remove of a directory", G.os.remove("empty"))
say(not pcall(G.os.tmpname), "os.tmpname refused", "it made a name")
say(G.require("dfs") == D, "require gives the asking module", "it is the raw one")
