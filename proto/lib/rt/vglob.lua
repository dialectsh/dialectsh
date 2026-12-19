-- SPDX-License-Identifier: MIT
-- rt/vglob.lua: nu command lookup and globbing. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, NULL, throw, fail, list, rec = H.N, H.NULL, H.throw, H.fail, H.list, H.rec
local rset, C, def, val = H.rset, H.C, H.def, H.val

-- which: the user's commands and aliases visible where it is called (the parser's "\0scope", rt/vhelp.lua), nu's
-- keywords and built-ins, then the executables on PATH; a user's command hides the built-in of its name. -a lists
-- every match, else the first. ^name is the externals only; a name with a slash is a file from the current directory
def("which", {ins="none", rest="any", flags={all={short="a"}}, out="list"}, function(S, inp, a, f)
  local o = list()
  local users = f["\0scope"] or {}
  local sig = R.need("../nu/sigdata").cmds
  for _, x in ipairs(a) do
    local name = N.to_str(x)
    local function row(p, ty, def)
      local r = rec()
      rset(r, "command", name)
      rset(r, "path", p)
      rset(r, "type", ty)
      if def then
        rset(r, "definition", def)
      end
      o[#o + 1] = r
    end
    local ext, before = name:sub(1, 1) == "^", #o
    if ext then
      name = name:sub(2)
    end
    if not ext then
      for i = #users, 1, -1 do
        local u = users[i]
        if u.name == name then
          if u.kind == "alias" then
            row("source", "alias", u.exp)
          else
            row("source", u.kind == "extern" and "external" or "custom")
          end
          break
        end
      end
      if #o == before then
        local s = sig[name]
        if s and s.k == "k" then
          row("", "keyword")
        elseif s or (C[name] and name ~= "sh") then
          row("", "built-in")
        end
      end
    end
    if name == "" or (#o > before and not f.all) then
    elseif name:find("/") then
      local p = name:sub(1, 1) == "/" and name or (S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd()).."/"..name:gsub("^%./", "")
      local st = vp.stat(p)
      if st and st.type == "f" and vp.access(p, "x") then
        row(p, "external")
      end
    else
      local path = N.envget(S, "PATH", true)
      local dirs = {}
      if type(path) == "table" and path.t == "list" then
        for j = 1, #path do
          dirs[j] = N.to_str(path[j])
        end
      elseif type(path) == "string" then
        for d in path:gmatch("[^:]+") do
          dirs[#dirs + 1] = d
        end
      end
      for _, d in ipairs(dirs) do
        local p = d.."/"..name
        local st = vp.stat(p)
        if st and st.type == "f" and vp.access(p, "x") then
          row(p, "external")
          if not f.all then
            break
          end
        end
      end
    end
  end
  return o
end)
-- $nu: the fields a script uses; the config paths of an interactive nu are left out
local function readline1(p)
  local fh = io.open(p)
  if not fh then
    return nil
  end
  local l = fh:read("l")
  fh:close()
  return l
end
function N.nuvar(S)
  local r = rec()
  local home = N.envget(S, "HOME", true)
  rset(r, "home-dir", home ~= NULL and home or vp.homedir() or "")
  local tmp = N.envget(S, "TMPDIR", true)
  rset(r, "temp-dir", tmp ~= NULL and tmp or "/tmp")
  rset(r, "pid", S.pid or vp.self())
  local os_ = rec()
  rset(os_, "name", "linux")
  rset(os_, "arch", readline1("/proc/sys/kernel/arch") or "x86_64")
  rset(os_, "family", "unix")
  rset(os_, "kernel_version", readline1("/proc/sys/kernel/osrelease") or "")
  rset(r, "os-info", os_)
  rset(r, "is-interactive", false)
  rset(r, "is-login", false)
  -- the binary under a name that runs nu (its own when it was started as one): a script re-runs it as `^$nu.current-exe`
  local exe = vp.realpath("/proc/self/exe") or ""
  local nuexe = exe:gsub("[^/]*$", "dialectsh-nu")
  if not exe:match("/dialectsh%-nu$") and not exe:match("/nu$") and vp.stat(nuexe) then
    exe = nuexe
  end
  rset(r, "current-exe", exe)
  return r
end
-- glob: nu's (wax's) patterns: * ? [..] {a,b} **, dotfiles included. The literal leading components are the root;
-- the rest is matched against the paths below it, walked in directory order (pre-order, links not followed)
-- as nu does. Paths are absolute: the root joined with the relative path.
local function braces(p)
  local a, b = p:find("%b{}")
  if not a then
    return {p}
  end
  local o = {}
  for alt in (p:sub(a + 1, b - 1)..","):gmatch("([^,]*),") do
    for _, x in ipairs(braces(p:sub(1, a - 1)..alt..p:sub(b + 1))) do
      o[#o + 1] = x
    end
  end
  return o
end
local function globerr(label)
  fail("nu::shell::error", "error with glob pattern", label)
end
-- a pattern's components: "." ones are dropped; also whether it ends in "/"
local function globsegs(pat)
  if pat:find("(?", 1, true) or pat:find("<", 1, true) or pat:find("\\", 1, true) then
    throw("unsupported: glob pattern "..pat.." (wax flags, repetitions or escapes)")
  end
  local body = pat:gsub("^/", "")
  if body:find("//", 1, true) then
    globerr("malformed glob expression: adjacent component boundaries `/` or `**`")
  end
  local trail = body ~= "" and body:sub(-1) == "/"
  local segs = {}
  for sg in body:gmatch("[^/]+") do
    if sg ~= "." then
      if sg ~= "**" and sg:find("**", 1, true) then
        throw("unsupported: glob pattern "..pat.." (** inside a component)")
      end
      if sg == "**" and segs[#segs] == "**" then
        globerr("failed to parse glob expression")
      end
      segs[#segs + 1] = sg
    end
  end
  return segs, trail
end
local function segmatch(segs, si, comps, ci)
  if si > #segs then
    return ci > #comps
  end
  local sg = segs[si]
  if sg == "**" then
    for c = ci, #comps + 1 do
      if segmatch(segs, si + 1, comps, c) then
        return true
      end
    end
    return false
  end
  if ci > #comps then
    return false
  end
  return vp.fnmatch(sg, comps[ci]) and segmatch(segs, si + 1, comps, ci + 1)
end
-- the walk root itself (no components): every part must match nothing (wax's * may be empty)
local function rootmatch(segs)
  for _, sg in ipairs(segs) do
    if sg ~= "**" and not vp.fnmatch(sg, "") then
      return false
    end
  end
  return true
end
local function globjoin(a, b)
  return a:sub(-1) == "/" and a..b or a.."/"..b
end
def("glob", {ins="none", pos={"any"}, flags={
    depth={short="d", val="any"},
    ["no-dir"]={short="D"},
    ["no-file"]={short="F"},
    ["no-symlink"]={short="S"},
    exclude={short="e", val="any"}
  }, out="list"}, function(S, inp, a, f)
  local cwd = S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd()
  -- a policy that declares look is asked once, about the pattern as written, before any directory is read (spec/16
  -- §3.2, as the dsh prelude's glob); a denial refuses the whole glob
  local pat0 = N.to_str(a[1])
  local why = R.fileask(S, {kind = "look", op = "glob", path = pat0})
  if why then
    throw("glob: " .. pat0 .. ": " .. why)
  end
  local segs, trail = globsegs(pat0)
  local np = 0
  while np < #segs and not segs[np + 1]:find("[%*%?%[{]") do
    np = np + 1
  end
  local base = pat0:sub(1, 1) == "/" and "/" or cwd
  for k = 1, np do
    base = globjoin(base, segs[k])
  end
  local o = list()
  local function keep(st)
    return not ((f["no-dir"] and st.type == "d") or (f["no-file"] and st.type == "f") or (f["no-symlink"] and st.type == "l"))
  end
  if np == #segs then
    -- no wildcard: the path itself when it exists
    if trail then
      base = globjoin(base, "")
    end
    local st = vp.stat(base, true)
    if st and vp.stat(base) and keep(st) then
      o[1] = base
    end
    return o
  end
  if trail and segs[#segs] ~= "**" then
    throw("unsupported: glob pattern "..pat0.." (a trailing / after a wildcard)")
  end
  local rest = {}
  for k = np + 1, #segs do
    rest[#rest + 1] = segs[k]
  end
  local alts, maxd = {}, 0
  for _, p in ipairs(braces(table.concat(rest, "/"))) do
    local s = globsegs(p)
    for _, sg in ipairs(s) do
      if sg == "**" then
        maxd = math.huge
      end
    end
    if #s > maxd then
      maxd = #s
    end
    alts[#alts + 1] = s
  end
  if f.depth ~= nil and f.depth ~= NULL then
    local d = val(f.depth)
    if math.type(d) ~= "integer" then
      throw("glob: --depth expects an int")
    end
    if d < maxd then
      maxd = d
    end
  end
  local excl = {}
  if f.exclude ~= nil and f.exclude ~= NULL then
    local ex = val(f.exclude)
    if type(ex) ~= "table" or ex.t ~= "list" then
      throw("glob: --exclude expects a list of strings")
    end
    for j = 1, #ex do
      for _, p in ipairs(braces(N.to_str(ex[j]))) do
        excl[#excl + 1] = (globsegs(p))
      end
    end
  end
  local function hits(s, comps)
    if #comps == 0 then
      return rootmatch(s)
    end
    return segmatch(s, 1, comps, 1)
  end
  -- adds the path when it matches; false when the walk must not enter it
  local function visit(p, st, comps)
    for _, s in ipairs(excl) do
      -- an exclusion that ends in ** also keeps the walk out (wax's exhaustive patterns)
      if hits(s, comps) then
        return s[#s] ~= "**"
      end
    end
    local hit = false
    for _, s in ipairs(alts) do
      if #comps == 0 then
        hit = hit or (s[1] == "**" and rootmatch(s))
      else
        hit = hit or segmatch(s, 1, comps, 1)
      end
    end
    if hit and keep(st) then
      o[#o + 1] = p
    end
    return true
  end
  -- the root is a candidate too, even when it is not a directory
  local rst = vp.stat(base)
  if not rst then
    return o
  end
  if not visit(np == 0 and globjoin(base, "") or base, vp.stat(base, true) or rst, {}) or rst.type ~= "d" then
    return o
  end
  local function walk(dir, comps)
    if #comps >= maxd then
      return
    end
    for _, e in ipairs(vp.readdir(dir) or {}) do
      if e ~= "." and e ~= ".." then
        local p = globjoin(dir, e)
        local st = vp.stat(p, true)
        if st then
          local c = table.move(comps, 1, #comps, 1, {})
          c[#c + 1] = e
          if visit(p, st, c) and st.type == "d" then
            walk(p, c)
          end
        end
      end
    end
  end
  walk(base, {})
  return o
end)

return C
