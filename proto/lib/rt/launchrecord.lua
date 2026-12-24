-- SPDX-License-Identifier: MIT
-- rt/launchrecord.lua: the launch record of an outside program under a policy (R.launchrecord), and whether a script
-- may still run by its name (R.scriptrefused). Loaded by lib/rt/exec.lua when the first one is wanted.
local vp, R = vp, R
local POL = R.need("policy")
local interpreters = R.need("shebang")
local sysenv, envprog = interpreters.sysenv, interpreters.envprog
local M = {}
-- launch record: the file is opened once; hooks see where it is (and its interpreter) and exactly that file is executed
function M.record(path, S)
  local fd, real, ty, x, head = vp.execrec(path)
  if not fd then return nil end
  local r = {fd = fd, real = real, type = ty, x = x, head = head}
  function r.close()
    if r.fd then
      vp.close(r.fd)
      r.fd = nil
    end
    if r.ifd then
      vp.close(r.ifd)
      r.ifd = nil
    end
  end
  if not head then
    r.unread = true
    return r
  end
  -- may be executed, not read
  if head:sub(1, 2) == "#!" and ty == "f" and x then
    -- the kernel would look the interpreter up again
    local line = head:match("^#!([^\n]*)\n") or (#head < 256 and head:match("^#!([^\n]*)$"))
    local ip, arg = (line or ""):match("^[ \t]*([^ \t]+)[ \t]*(.-)[ \t]*$")
    if not ip then return r end
    -- (#! alone: the kernel refuses it as it refuses a file without one; a shell runs it itself)
    -- #!/usr/bin/env NAME: the program env would run is what is held, shown and executed (env would look it up again)
    local viaenv
    if sysenv(ip) then
      local p = envprog(S, arg)
      if p then
        viaenv = ip
        ip, arg = p, ""
      end
    end
    local f, ir, it, ix, ih = vp.execrec(ip)
    if not f or it ~= "f" or not ix then
      if f then vp.close(f) end
      r.bad = "interpreter " .. ip .. " cannot be held"
      return r
    end
    if ih and ih:sub(1, 2) == "#!" then
      vp.close(f)
      r.bad = "interpreter " .. ip .. " is a script"
      return r
    end
    r.ifd, r.interp, r.ipath, r.viaenv = f, ir, ip, viaenv
    r.iargv = function(argv)
      local o = {ip}
      if arg ~= "" then o[2] = arg end
      o[#o + 1] = path
      return table.move(argv, 2, #argv, #o + 1, o)
    end
  end
  return r
end
-- a foreign interpreter opens the script by its name, after the hook approved the file we hold: refused when the
-- policy asks for exact mediation (R.strictinterp), else the name must still be that file now (a narrower window).
-- -> why it does not run | nil
function M.refused(impl, rec)
  if not rec.iargv then return nil end
  if POL.strictinterp() then
    return "denied by policy: " .. tostring(rec.interp) .. " would open the script by its name"
  end
  local a, b = vp.stat(impl), vp.stat("/proc/thread-self/fd/" .. rec.fd)
  if not a or not b or a.ino ~= b.ino or a.dev ~= b.dev then
    return "denied: the script changed after it was approved"
  end
end
return M
