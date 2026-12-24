-- SPDX-License-Identifier: MIT
-- Python imports posixpath for POSIX path joining, normalization and resolution.
local dfs = require("dfs")
local fsname = R.need("python/fsname")
local trim = R.need("trim")
local function absolute(s) return s:sub(1,1) == "/" end
local function join(a,b)
  if absolute(b) or a == "" then return b end
  if a:sub(-1) == "/" then return a .. b end
  return a .. "/" .. b
end
local function split(s)
  local head,tail = s:match("^(.*/)([^/]*)$")
  if not head then return "",s end
  if head:find("[^/]") then head = head:match("^.*[^/]") end
  return head,tail
end
local function components(s)
  local parts = {}
  for part in s:gmatch("[^/]+") do
    if part ~= "." then parts[#parts+1] = part end
  end
  return parts
end
local function norm(s)
  local root = absolute(s) and "/" or ""
  if s:match("^//[^/]") or s == "//" then root = "//" end
  local parts = {}
  for _,part in ipairs(components(s)) do
    if part == ".." and #parts > 0 and parts[#parts] ~= ".." then
      parts[#parts] = nil
    elseif part ~= ".." or #parts > 0 or root == "" then
      parts[#parts+1] = part
    end
  end
  local result = root .. table.concat(parts,"/")
  return result == "" and "." or result
end
local function shared(a,b)
  local i = 0
  while i < #a and a[i+1] == b[i+1] do i = i+1 end
  return i
end
-- $NAME and ${NAME} replaced by value(NAME), in one pass: a value is not expanded again. A name without a value stays
-- as written, and so does everything from a "${" without its end.
local function expand_variables(s,value)
  local out,i = {},1
  while true do
    local dollar = s:find("$",i,true)
    if not dollar then break end
    local name,after = s:match("^([%w_]+)()",dollar+1)
    if s:sub(dollar+1,dollar+1) == "{" then
      name,after = s:match("^{([^}]*)}()",dollar+1)
      if not name then break end
    end
    after = after or dollar+1
    out[#out+1] = s:sub(i,dollar-1)
    out[#out+1] = name and value(name) or s:sub(dollar,after-1)
    i = after
  end
  out[#out+1] = s:sub(i)
  return table.concat(out)
end
local M = {}
function M.init(P, G)
  local H = R.need("python/oshost").new(P,G)
  local define,wrap = H.define,H.wrap
  G.ALLOW_MISSING = P.instance(P.builtins.object)
  define("normcase",1,1,function(a) return H.fspath(a[1]) end)
  G.sep,G.curdir,G.pardir,G.extsep,G.pathsep,G.devnull,G.altsep = "/",".","..",".",":","/dev/null",P.none
  local function arg(x,bytes)
    local s,b = H.path(x,true)
    if bytes ~= nil and b ~= bytes then P.fail("TypeError","Can't mix strings and bytes in path components") end
    return s,b
  end
  local function unary(name,fn)
    define(name,1,1,function(a)
      local s,b = arg(a[1])
      return wrap(fn(s),b)
    end)
  end
  define("join",1,math.huge,function(a)
    local s,b = arg(a[1])
    for i=2,#a do s = join(s,arg(a[i],b)) end
    return wrap(s,b)
  end)
  define("split",1,1,function(a)
    local s,b = arg(a[1])
    local dir,name = split(s)
    return P.tuple({wrap(dir,b),wrap(name,b)})
  end)
  define("splitext",1,1,function(a)
    local s,b = arg(a[1])
    local stem,ext = s:match("^(.*)(%.[^./]*)$")
    if not stem or not trim.after(stem,"/"):find("[^.]") then stem,ext = s,"" end
    return P.tuple({wrap(stem,b),wrap(ext,b)})
  end)
  unary("dirname",split)
  unary("basename",function(s) return trim.after(s,"/") end)
  unary("normpath",norm)
  unary("normcase",function(s) return s end)
  G.defpath="/bin:/usr/bin"
  define("splitdrive",1,1,function(a)
    local s,b=arg(a[1])
    return P.tuple({wrap("",b),wrap(s,b)})
  end)
  define("splitroot",1,1,function(a)
    local s,b=arg(a[1])
    local root=s:match("^/*")
    if #root>2 then root="/" end
    return P.tuple({wrap("",b),wrap(root,b),wrap(s:sub(#root+1),b)})
  end)
  define("isjunction",1,1,function() return false end)
  define("ismount",1,1,function(a)
    local path=arg(a[1])
    if path=="" or path:find("%z") then return false end
    local st=dfs.stat(path,true)
    if not st or st.type~="d" then return false end
    local parent=dfs.stat(join(path,".."))
    return parent~=nil and (parent.dev~=st.dev or parent.ino==st.ino)
  end)
  define("samestat",2,2,function(a)
    return P.attr(a[1],"st_dev")==P.attr(a[2],"st_dev") and P.attr(a[1],"st_ino")==P.attr(a[2],"st_ino")
  end)
  define("sameopenfile",2,2,function(a)
    local function file(fd) return "/proc/self/fd/"..P.index(fd) end
    return P.call(G.samefile,{file(a[1]),file(a[2])},{})
  end)
  define("isabs",1,1,function(a) return absolute(arg(a[1])) end)
  local function rooted(s,b)
    if absolute(s) then return s end
    local cwd=P.call(P.attr(P.import_module("os",0),b and "getcwdb" or "getcwd"),{},{})
    return join(arg(cwd,b),s)
  end
  define("abspath",1,1,function(a)
    local s,b=arg(a[1])
    return wrap(norm(rooted(s,b)),b)
  end)
  define("relpath",1,2,function(a)
    local s,b = arg(a[1])
    if s == "" then P.fail("ValueError","no path specified") end
    local start = "."
    if a[2] ~= nil and a[2] ~= P.none then start = arg(a[2],b) end
    local x,y = components(norm(rooted(s,b))),components(norm(rooted(start,b)))
    local n = shared(x,y)
    local out = {}
    for i=n+1,#y do out[#out+1] = ".." end
    for i=n+1,#x do out[#out+1] = x[i] end
    return wrap(#out == 0 and "." or table.concat(out,"/"),b)
  end,{path=1,start=2})
  define("realpath",1,1,function(a)
    local s,b,obj = H.path(a[1])
    local full = rooted(s,b)
    -- ALLOW_MISSING is strict except that missing components are kept as they are.
    local missing_ok = a[2] == G.ALLOW_MISSING
    if not missing_ok and P.truth(a[2] or false) then return wrap(H.check(obj,nil,vp.realpath(full)),b) end
    local pending,links,dir = {},0,"/"
    local function push(path)
      local parts = components(path)
      for i=#parts,1,-1 do pending[#pending+1] = parts[i] end
    end
    push(full)
    while #pending > 0 do
      local part = table.remove(pending)
      if part == ".." then
        dir = split(dir)
      else
        local path = join(dir,part)
        if missing_ok then
          -- Only a missing name may stay unresolved: past any other error (a path too long, no search
          -- permission) links would go unseen, and tarfile's filters judge by the result.
          local st,msg,num = dfs.stat(path,true)
          if not st and num ~= 2 then H.check(wrap(path,b),nil,nil,msg,num) end
          if st and st.type ~= "l" and st.type ~= "d" and #pending > 0 then
            H.check(wrap(path,b),nil,nil,vp.strerror(20),20)
          end
          if st and st.type == "l" and links >= 40 then H.check(wrap(path,b),nil,nil,vp.strerror(40),40) end
        end
        local target = links < 40 and dfs.readlink(path)
        if target then
          links = links+1
          if absolute(target) then dir = "/" end
          push(target)
        else
          dir = path
        end
      end
    end
    return H.host(dir,b)
  end,{filename=1,strict=2})
  for name,ft in pairs({lexists="*",exists="*",isfile="f",isdir="d",islink="l"}) do
    define(name,1,1,function(a)
      if name=="exists" and type(a[1])=="boolean" then
        local warn=P.attr(P.import_module("warnings",0),"warn")
        P.call(warn,{"bool is used as a file descriptor",P.builtins.RuntimeWarning},{})
        a[1]=a[1] and 1 or 0
      end
      if name=="exists" and math.type(a[1])=="integer" then return dfs.stat("/proc/self/fd/"..a[1])~=nil end
      local s = arg(a[1])
      if s:find("%z") then return false end
      if type(P.payload(H.fspath(a[1]))) == "string" then
        local ok,name = pcall(fsname.encode,P,s)
        if not ok then return false end
        s = name
      end
      local st = dfs.stat(s,ft == "l" or name == "lexists")
      return st ~= nil and (ft == "*" or st.type == ft)
    end,{path=1})
  end
  local function stat(x)
    local s,_,obj = H.path(x)
    return H.check(obj,nil,dfs.stat(s))
  end
  define("getsize",1,1,function(a) return stat(a[1]).size end)
  define("getmtime",1,1,function(a) return stat(a[1]).mtime end)
  define("getatime",1,1,function(a) return stat(a[1]).atime end)
  define("getctime",1,1,function(a) return stat(a[1]).ctime end)
  define("samefile",2,2,function(a)
    local x,y = stat(a[1]),stat(a[2])
    return x.dev == y.dev and x.ino == y.ino
  end)
  local function env(k)
    if not P.osenv then P.import_name("os",nil,0) end
    return P.lookup(P.osenv,k)
  end
  unary("expanduser",function(s)
    local user,tail = s:match("^~([^/]*)(.*)$")
    if not user then return s end
    local home
    if user == "" then home = env("HOME") or vp.homedir()
    elseif not user:find("%z") then home = vp.homedir(user) end
    if not home then return s end
    local path = home:gsub("/+$","") .. tail
    return path == "" and "/" or path
  end)
  define("expandvars",1,1,function(a)
    local s,b = arg(a[1])
    if not b then return expand_variables(s,env) end
    return P.bytes(expand_variables(s,function(name)
      local value = env(fsname.decode(P,name))
      return value and fsname.encode(P,value)
    end))
  end,{path=1})
  define("commonpath",1,1,function(a)
    local parts,b,abs
    for x in P.iter(a[1]) do
      local s,bytes = arg(x,b)
      local nextparts = components(s)
      if not parts then
        parts,b,abs = nextparts,bytes,absolute(s)
      else
        if abs ~= absolute(s) then P.fail("ValueError","mixed absolute and relative paths") end
        for i=#parts,shared(parts,nextparts)+1,-1 do parts[i] = nil end
      end
    end
    if not parts then P.fail("ValueError","empty sequence") end
    return wrap((abs and "/" or "") .. table.concat(parts,"/"),b)
  end)
  define("commonprefix",1,1,function(a)
    local prefix,b
    for x in P.iter(a[1]) do
      local s,bytes = arg(x,b)
      if not prefix then prefix,b = s,bytes end
      local i = 1
      while i <= #prefix and prefix:byte(i) == s:byte(i) do i = i+1 end
      if not b and i <= #prefix then i = utf8.offset(prefix,0,i) end
      prefix = prefix:sub(1,i-1)
    end
    return wrap(prefix or "",b)
  end)
end
return M
