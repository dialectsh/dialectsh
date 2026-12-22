-- SPDX-License-Identifier: MIT
-- interpreters we stand in for: the system's own shells (by real path) and our own binary; anything else (a private
-- bash, another env) runs as itself
local SYSSH = {bash = true, sh = true, dash = true, ash = true}
local ourexe
local function standin(p)
  local r = p and vp.realpath(p)
  if not r then return false end
  ourexe = ourexe or vp.realpath("/proc/self/exe")
  if r == ourexe then return true end
  local d, b = r:match("^(.*)/([^/]*)$")
  return (d == "/usr/bin" or d == "/bin") and SYSSH[b] == true
end
-- env: /usr/bin/env or /bin/env wherever they lead (uutils coreutils' lead into /usr/lib/cargo/bin/coreutils/), a path
-- named env that leads to one of them, or one that leads to a file of another name (a multicall binary such as
-- busybox or ours, which acts as env by the name it is called by); an env of its own elsewhere runs as itself
local function sysenv(p)
  local r = p and p:match("/env$") and vp.realpath(p)
  if not r then return false end
  return r == "/usr/bin/env" or r == "/bin/env" or p == "/usr/bin/env" or p == "/bin/env" or r:match("[^/]*$") ~= "env"
end
-- #!/usr/bin/env NAME (no options): the program env would run, found as env finds it (PATH); nil if not that form
local function envprog(S, prog)
  if prog == "" or prog:find("^%-") or prog:find("[ \t]") then return nil end
  if prog:find("/", 1, true) then return prog end
  return S and R.which(S, prog)
end
local function shebang(path, h, S)
  if not h then
    local f = vp.open(path, "r")
    if not f then return end
    h = vp.read(f, 200) or ""
    vp.close(f)
  end
  if h:sub(1, 4) == "\127ELF" then return "elf" end
  -- Linux separates the interpreter and its one argument with spaces and tabs. A CR is part of the name or argument.
  local i = h:match("^#!([^\n]*)")
  if i and i:find("[^ \t]") then
    local prog, o = i:match("^[ \t]*([^ \t]+)[ \t]*(.-)[ \t]*$")
    local viaenv = sysenv(prog)
    local lead = viaenv and o or prog
    if viaenv then
      prog, o = envprog(S, o), nil
    elseif o == "" then
      o = nil
    end
    local bn = prog and prog:match("[^/]*$")
    if not standin(prog) then return "other" end
    -- (third: the interpreter's words as ps would show them before the script's path; env passes the name as written)
    if o then lead = lead .. " " .. o end
    if bn == "bash" and not os.getenv("DSH_REALBASH") then return "bash", o, lead end
    if bn == "sh" or bn == "dash" or bn == "ash" or bn == "dialectsh-sh" then
      if o and not o:find("^%-[aefnuvxC]+$") then return "other" end
      return "sh", o, lead
    end
    return "other"
  end
  return "text"
end
R.shebang = shebang
return {sysenv = sysenv, envprog = envprog}
