-- SPDX-License-Identifier: MIT
-- rt/spawnask.lua: a program started for a script that waits for it by its process (python's subprocess, os.system and
-- os.popen), while a policy is set. As R.exec does for the shells: the command is resolved (a bundled utility stands in
-- for the system's own copy), the hook is asked with its argv, may refuse it, answer a status or rewrite it, and what
-- it wrote is resolved and asked again. The file the hook saw is the one that runs. MIT
local vp, R = vp, R
local EACCES, ENOENT = 13, 2

-- a process of this program, a shell or a utility: what it runs and opens is asked there
local function shell(name, args, env)
  local e = table.move(env, 1, #env, 1, {})
  -- (which of our shells it is; argv[0] is only shown)
  e[#e + 1] = "DSH_AS=" .. name
  return vp.spawn("/proc/self/exe", {name, table.unpack(args)}, e)
end
local function utility(argv, env)
  return vp.spawn("/proc/self/exe", {"dsh", "--applet", table.unpack(argv)}, env, nil, nil, true)
end

local function refuse(d)
  if not d.deny then return nil end
  return "denied by policy" .. (type(d.why) == "string" and ": " .. d.why or "")
end

local function external(N, impl, argv, env, rec)
  local why = R.scriptrefused(impl, rec)
  if why then return nil, why, EACCES end
  -- a script of ours runs in our shell, where its commands are asked too
  local lang = rec.head and rec.head:sub(1, 2) == "#!" and R.shebang(impl, rec.head, N)
  if lang == "sh" or lang == "bash" then
    return shell(lang, {impl, table.unpack(argv, 2)}, env)
  end
  return vp.spawn(rec.ipath or impl, rec.iargv and rec.iargv(argv) or argv, env, rec.ifd or rec.fd)
end

-- argv run with the environment entries env, searched for on path: -> its process | nil, message, errno
return function(argv, env, path)
  local N = R.newstate()
  R.importenv(N, env)
  N.vars.PATH = {v = path, x = true}
  local em, emwhy = R.eventmode("exec")
  if em == "deny" then return nil, emwhy, EACCES end
  local named -- toybox NAME: the utility NAME, asked again under its own name, as R.exec does
  for _ = 1, 5 do
    local kind, impl = named, nil
    if not named then kind, impl = R.resolve(N, argv[1], "util") end
    named = nil
    if not kind then return nil, impl or vp.strerror(ENOENT), impl and EACCES or ENOENT end
    local rec
    if kind == "external" then
      local st, e, no = vp.stat(impl)
      if not st then return nil, e, no end
      if st.type == "d" or not vp.access(impl, "x") then return nil, vp.strerror(EACCES), EACCES end
      rec = R.launchrecord(impl, N)
      if not rec or rec.bad then
        if rec then rec.close() end
        return nil, "denied: " .. (rec and rec.bad or "the file cannot be held"), EACCES
      end
    end
    local held <close> = setmetatable({}, {__close = function() if rec then rec.close() end end})
    local d = em == "ask" and R.hook(N, {
      kind = "exec", argv = argv, cmd = kind, path = kind == "external" and impl or nil, real = rec and rec.real,
      interp = rec and rec.interp
    }, nil, true, rec)
    if not d and em == "ask" and kind == "applet" and argv[1] == "toybox" and argv[2] and vp.tbopts(argv[2]) then
      argv, named = R.subargv(argv, 2), "applet"
      goto again
    end
    if not d then
      if rec then return external(N, impl, argv, env, rec) end
      if kind == "lua" and (argv[1] == "sh" or argv[1] == "bash") then
        return shell(argv[1], table.move(argv, 2, #argv, 1, {}), env)
      end
      return utility(argv, env)
    end
    local why = refuse(d)
    if why then return nil, why, EACCES end
    if d.status then
      return R.strand(N, R.worker("local S,a=... S.st=a.status"), nil, nil, {status = d.status & 255})
    end
    argv = table.move(d.argv, 1, #d.argv, 1, {})
    ::again::
  end
  return nil, "denied by policy: rewritten too often", EACCES
end
