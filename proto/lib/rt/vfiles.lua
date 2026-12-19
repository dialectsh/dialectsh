-- SPDX-License-Identifier: MIT
-- rt/vfiles.lua: nu files and paths. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, NULL, throw, fail, list, rec = H.N, H.NULL, H.throw, H.fail, H.list, H.rec
local rset, concat, C, def, badinput, needint = H.rset, H.concat, H.C, H.def, H.badinput, H.needint
local isrec, islist, val, mapover = H.isrec, H.islist, H.val, H.mapover
local checkrows = R.need("vrecords").checkrows
local formats = R.need("vformats")
local fromjson, fromnuon, tocsv = formats.fromjson, formats.fromnuon, formats.tocsv

-- files / paths --------------------------------------------------------------------------------------------------------------
local MAXREAD = 1 << 26
local function openerror(path, e)
  if e == true then
    throw("denied by policy: "..path)
  end
  if tostring(e):find("Permission denied", 1, true) then
    fail("nu::shell::io::permission_denied", "I/O error", "Permission denied", "The error occurred at '"..path.."'")
  end
  if tostring(e):find("Is a directory", 1, true) then
    fail("nu::shell::io::is_a_directory", "I/O error", "Is a directory", "The error occurred at '"..path.."'")
  end
  fail("nu::shell::io::file_not_found", "File not found", "File not found", "'"..path.."' does not exist")
end
-- sniff(first bytes) -> true: the file is not read on; readfile returns nil
local function readfile(path, sniff)
  local fd, e = R.open(R.cur, path, "r")
  if not fd then
    openerror(path, e)
  end
  local st = require("dfs").fstat(fd)
  local t, n, cap = {}, 0, vp.untrusted()
  while true do
    local d, re = vp.read(fd)
    if not d then
      vp.close(fd)
      fail("nu::shell::io::io_error", "I/O error", tostring(re), "Reading '"..path.."' failed")
    end
    if d == "" then
      break
    end
    if sniff and #t == 0 and sniff(d) then
      vp.close(fd)
      return nil, st
    end
    n = n + #d
    if cap and n > MAXREAD then
      vp.close(fd)
      throw("open: " .. path .. " is larger than " .. MAXREAD .. " bytes (the cap of a value read when untrusted)")
    end
    t[#t + 1] = d
  end
  vp.close(fd)
  return concat(t), st
end
local function ext_of(p)
  return (p:match("%.([%w]+)$") or ""):lower()
end
local OPENNOT = {xml="xml", ods="ods", xlsx="xlsx", ssv="ssv", md="md", kdl="kdl", msgpack="msgpack", msgpackz="msgpackz", url="url"}
-- Simple dotenv text. Refuse quoting, escapes and interpolation rather than guessing their values.
local function dotenv(s)
  if not utf8.len(s) then
    throw("open: expected UTF-8 dotenv text. Use open --raw for binary data.")
  end
  local r = rec()
  for line in (s.."\n"):gmatch("([^\n]*)\n") do
    if not line:match("^%s*$") and not line:match("^%s*#") then
      local k, v = line:match("^%s*([%a_][%w_]*)%s*=%s*(.-)%s*$")
      if not k or v:find([=[["'\$#]]=]) then
        throw("unsupported: open of dotenv syntax beyond simple KEY=value lines. Use open --raw.")
      end
      rset(r, k, v)
    end
  end
  return r
end
local function openfile(S, p, f)
  -- a SQLite database (by its first bytes, whatever its name): the database value (rt/vsrc.lua)
  local s, st = readfile(p, not f.raw and N.issqlite)
  local files = N.inputfile(S, p, st)
  local e = ext_of(p)
  local name = p:match("[^/]+$") or p
  if name:match("^%.env%.") or e == "env" then
    e = "dotenv"
  end
  local converter = f["\0from"] and f["\0from"][e]
  if s and not f.raw and not converter and (e == "json" or e == "toml" or e == "yaml" or e == "yml") then
    local v
    if e == "json" then
      v = fromjson(s)
    elseif e == "toml" then
      v = R.need("toml").parse(s, S)
    else
      v = R.need("yaml").parse(s)
    end
    if files then
      files.decoded = isrec(v) and "rec" or e == "json" and islist(v) and "list"
    end
    return v
  end
  if s == nil then
    return N.opendb(S, p)
  end
  if not f.raw then
    if converter then
      return N.calluser(S, converter, utf8.len(s) and s or N.bin(s), {}, {})
    end
    if e == "dotenv" then
      return dotenv(s)
    end
    if e == "csv" or e == "tsv" then
      return C["from "..e].fn(S, s, {}, {})
    elseif e == "nuon" then
      return fromnuon(s)
    -- nu parses these by their extension (from ssv, from md, …), which this nu lacks: refused, not text in their place
    -- (an .ini file nu has no reader for: its text)
    elseif OPENNOT[e] then
      throw("unsupported: open of ."..e.." files (nu parses them with from "..OPENNOT[e].."); open --raw reads the text")
    end
  end
  -- the whole file is read: a string or bytes result is complete, so a rewrite of it is safe
  if files then
    files.decoded = "text"
  end
  if s:find("[%z\128-\255]") and not utf8.len(s) then
    return N.bin(s)
  end
  local b = N.bstr(s)
  b.rawfile = true
  return b
end
def("open", {ins="manual", rest="glob", flags={raw={short="r"}}, out="value"}, function(S, inp, a, f)
  if #a == 0 then
    a = {val(N.input(S, inp))}
  end
  local paths = {}
  for _, p in ipairs(a) do
    if type(p) == "table" and p.t == "glob" then
      local pat = p.p
      if pat:sub(1, 2) == "~/" then
        pat = (S.vars.HOME and S.vars.HOME.v or vp.homedir() or "~")..pat:sub(2)
      end
      local hits = C.glob.fn(S, NULL, {pat}, {})
      if #hits == 0 then
        fail("nu::shell::io::file_not_found", "File not found", pat)
      end
      table.sort(hits)
      for _, path in ipairs(hits) do
        paths[#paths+1] = path
      end
    elseif type(p) == "string" then
      paths[#paths+1] = p
    else
      badinput(p, "string path")
    end
  end
  if #paths == 0 then
    badinput(NULL, "string path")
  end
  if #paths == 1 then
    return openfile(S, paths[1], f)
  end
  -- Check every path before yielding the first row. Keep reading and decoding lazy.
  for _, path in ipairs(paths) do
    if R.eventmode("look") ~= "allow" then
      local real = vp.lexreal(path)
      if real == false or R.fileask(S, {kind="look", op="stat", path=path, real=real}) then
        throw("denied by policy: "..path)
      end
    end
    local st, err = vp.stat(path)
    if not st then
      openerror(path, err)
    end
    if st.type == "d" then
      openerror(path, "Is a directory")
    end
    if not vp.access(path, "r") then
      openerror(path, "Permission denied")
    end
    N.inputfile(S, path, st)
  end
  local i, nx, close = 0
  return N.stream(function()
    while true do
      if nx then
        local row = nx()
        if row ~= nil then
          return row
        end
        if close then
          close()
        end
        nx, close = nil, nil
      end
      i = i + 1
      if not paths[i] then
        return nil
      end
      local v = openfile(S, paths[i], f)
      nx, close = N.iter(v)
    end
  end, function()
    if close then
      close()
    end
  end)
end)
def("save", {ins="any", pos={"any"}, flags={force={short="f"}, append={short="a"}, raw={short="r"}}, out="none"}, function(S, inp, a, f)
  local p = N.to_str(a[1])
  local v = inp
  local text
  if type(v) == "table" and v.t == "bytes" then
    text = N.bytes_all(v)
  else
    v = val(v)
    if type(v) == "string" then
      text = v
    elseif type(v) == "table" and v.t == "bin" then
      text = v.s
    else
      local e = ext_of(p)
      if f.raw then
        text = N.to_str(v)
      elseif e == "json" then
        text = N.to_json(v, false)
      elseif e == "nuon" then
        text = N.to_nuon(v)
      elseif e == "csv" then
        text = tocsv(v, ",")
      elseif e == "tsv" then
        text = tocsv(v, "\t")
      elseif e == "yaml" or e == "yml" then
        text = R.need("yaml").write(v)
      elseif e == "toml" then
        text = R.need("toml").write(v)
      elseif e == "txt" or e == "" or e == "md" then
        if islist(v) or isrec(v) then
          throw("unsupported: save of structured data to ."..e)
        end
        text = N.to_str(v)
      else
        throw("unsupported: save as ."..e)
      end
    end
  end
  if not f.append and not f.force and vp.stat(p) then
    N.fail("nu::shell::error", "Destination file already exists", "Destination file '"..p.."' already exists", "you can use -f, --force to force overwriting the destination")
  end
  -- save is a library file writer: untrusted, its bytes count against R.limits.write. They are checked
  -- before the file is opened (and truncated) and charged once it is open, so a denied or failed open costs nothing;
  -- a redirection (o> f) is a command's output and stays outside the budget
  local charge
  if vp.untrusted() and #text > 0 then
    local dfs, lim = require("dfs"), R.writelimit()
    local function over(used)
      throw("save: " .. #text .. " bytes would pass the library write budget of " .. lim .. " bytes (" .. used .. " written so far; R.limits.write in the policy)")
    end
    local _, used = dfs.budget(0, lim)
    if lim >= 0 and used + #text > lim then
      over(used)
    end
    charge = function()
      local ok, u = dfs.budget(#text, lim)
      if not ok then
        over(u)
      end
    end
  end
  local parent = p:match("^(.+)/[^/]+$")
  if f.force and parent and not vp.stat(parent) then
    N.call(S, C.mkdir, NULL, {parent}, {})
  end
  N.redir_write(S, p, text, f.append, charge, inp)
  return NULL
end)
-- ls, ps and the SQLite commands: rt/vsrc.lua
local function pathcmd(name, fn, o)
  o = o or {}
  def("path "..name, {ins="stream", pos=o.pos, flags=o.flags, out="value"}, function(S, inp, a, f)
    return mapover(inp, function(x)
      if type(x) ~= "string" then
        throw("path "..name..": expected a string, got "..N.typeof(x))
      end
      return fn(S, x, a, f)
    end)
  end)
end
-- a path's components as Rust's Path::components: root, then the names; empty and "." components are dropped
-- except a leading "." of a relative path. Each is {name, last byte in p}
local function pcomps(p)
  local root, o = p:sub(1, 1) == "/", {}
  for s, c, e in p:gmatch("()([^/]+)()") do
    if c ~= "." or (#o == 0 and not root and s == 1) then
      o[#o + 1] = {c, e - 1}
    end
  end
  return root, o
end
-- Rust's Path::parent (nil for "/" and ""), the text of p up to the component before the last
local function parent(p)
  local root, o = pcomps(p)
  if #o == 0 then
    return nil
  end
  if #o == 1 then
    return root and "/" or ""
  end
  return p:sub(1, o[#o - 1][2])
end
-- Rust's Path::file_name: the last component unless it is ".." or "."
local function filename(p)
  local _, o = pcomps(p)
  local c = o[#o] and o[#o][1]
  if c == nil or c == ".." or c == "." then
    return nil
  end
  return c
end
local function pjoin(a, b)
  if a == "" or b:sub(1, 1) == "/" then
    return b
  elseif a:sub(-1) == "/" then
    return a..b
  end
  return a.."/"..b
end
pathcmd("basename", function(S, p, a, f)
  if f.replace then
    return pjoin(parent(p) or p, N.to_str(f.replace))
  end
  return filename(p) or ""
end, {flags={replace={short="r", val="any"}}})
pathcmd("dirname", function(S, p, a, f)
  local n = f["num-levels"] or 1
  local d, tail = p, {}
  for _ = 1, needint(n, "path dirname") do
    local up = parent(d)
    if not up then
      break
    end
    local b = filename(d)
    if b then
      table.insert(tail, 1, b)
    end
    d = up
  end
  if f.replace then
    d = N.to_str(f.replace)
    for _, b in ipairs(tail) do
      d = pjoin(d, b)
    end
  end
  return d
end, {flags={replace={short="r", val="any"}, ["num-levels"]={short="n", val="any"}}})
-- Rust's Path::strip_prefix by components ("." and repeated slashes dropped, ... as ../..); an absolute path against a relative
-- one, either way, cannot be expressed
pathcmd("relative-to", function(S, p, a)
  local function comps(x)
    local root, cs = pcomps(x)
    local o = {}
    for _, c in ipairs(cs) do
      if c[1]:match("^%.%.%.+$") then
        for _ = 2, #c[1] do
          o[#o + 1] = ".."
        end
      elseif c[1] ~= "." then
        o[#o + 1] = c[1]
      end
    end
    return root, o
  end
  local broot, b = comps(N.to_str(a[1]))
  local qroot, q = comps(p)
  if broot ~= qroot then
    throw("Cannot express the input path relative to the argument path.")
  end
  for i = 1, #b do
    if q[i] ~= b[i] then
      throw("The argument path is not a parent of the input path.")
    end
  end
  return concat(q, "/", #b + 1)
end, {pos={"any"}})
pathcmd("exists", function(S, p)
  return vp.access(p, "f")
end)
local FTYPE = {f="file", d="dir", l="symlink", p="pipe", c="char device", b="block device", s="socket"}
pathcmd("type", function(S, p)
  if p == "" then
    return NULL
  end
  local s = vp.stat(p, true)
  if not s then
    return NULL
  end
  return FTYPE[s.type] or "unknown"
end)
-- absolute, with ~ expanded; then the real path (symlinks resolved) when it exists, else "." and ".." taken away by
-- text, a trailing slash kept (nu's fallback) unless the last component is "."; -n: always by text. A component of
-- n > 2 dots is nu's n-1 levels up (... is ../..). -s: a path that does not exist is an error
pathcmd("expand", function(S, p, a, f)
  if p == "~" or p:sub(1, 2) == "~/" then
    local h = S.vars.HOME and S.vars.HOME.v or vp.homedir() or ""
    p = h..p:sub(2)
  end
  if p:sub(1, 1) ~= "/" then
    p = (S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd()).."/"..p
  end
  local o, last, up = {}, nil, {}
  for c in p:gmatch("[^/]+") do
    last = c
    if c:match("^%.%.%.+$") then
      for _ = 2, #c do
        o[#o] = nil
        up[#up + 1] = ".."
      end
    elseif c == ".." then
      o[#o] = nil
      up[#up + 1] = ".."
    else
      up[#up + 1] = c
      if c ~= "." then
        o[#o + 1] = c
      end
    end
  end
  local r = "/"..concat(o, "/")
  local full = "/"..concat(up, "/")..(p:sub(-1) == "/" and #up > 0 and "/" or "")
  if f.strict and type(vp.realpath(full)) ~= "string" then
    fail("nu::shell::error", "Could not expand path", "could not be expanded (path might not exist, non-final component is not a directory, or other cause)")
  end
  if not f["no-symlink"] then
    local rp = vp.realpath(full)
    if type(rp) == "string" then
      return rp
    end
  end
  if r ~= "/" and p:sub(-1) == "/" and last ~= "." then
    r = r.."/"
  end
  return r
end, {flags={["no-symlink"]={short="n"}, strict={short="s"}}})
-- -e EXT: the extension is EXT when the name ends in .EXT (".bashrc" -e bashrc is all extension), else none
pathcmd("parse", function(S, p, a, f)
  local r = rec()
  local parent = parent(p) or ""
  local file = filename(p) or ""
  local stem, ext
  if f.extension ~= nil then
    local e = N.to_str(f.extension)
    if e ~= "" and #file > #e and file:sub(-#e - 1) == "."..e then
      stem, ext = file:sub(1, -#e - 2), e
    else
      stem, ext = file, ""
    end
  else
    stem, ext = file:match("^(.*)%.([^.]*)$")
    if not stem or stem == "" then
      stem, ext = file, ""
    end
  end
  rset(r, "parent", parent)
  rset(r, "stem", stem)
  rset(r, "extension", ext)
  return r
end, {flags={extension={short="e", val="any"}}})
def("path join", {ins="any", rest="any", out="value"}, function(S, inp, a)
  local v = val(inp)
  local parts = {}
  -- a table (rows from `path parse`): each row joined
  if islist(v) and #v > 0 and isrec(v[1]) then
    checkrows(v)
    local o = list()
    for i = 1, #v do
      o[i] = C["path join"].fn(S, v[i], a)
    end
    return o
  end
  -- a record from `path parse`
  if isrec(v) then
    -- only parse's fields (prefix is Windows'); a parent alone is joined with no name, so no trailing slash
    for _, k in ipairs(v.k) do
      if k ~= "parent" and k ~= "stem" and k ~= "extension" then
        fail("nu::shell::unsupported_input", "Unsupported input", "unsupported key `"..k.."`")
      end
    end
    local file = N.to_str(v.v.stem or "")
    if v.v.extension and v.v.extension ~= "" then
      file = file.."."..N.to_str(v.v.extension)
    end
    local par = v.v.parent and N.to_str(v.v.parent) or ""
    v = par ~= "" and (file ~= "" and list({par, file}) or par) or file
  end
  if islist(v) then
    for i, part in ipairs(v) do
      if type(part) ~= "string" then
        badinput(part, "list<string> or table")
      end
      parts[i] = part
    end
  else
    parts[1] = N.to_str(v)
  end
  for i = 1, #a do
    parts[#parts + 1] = N.to_str(a[i])
  end
  -- Rust's PathBuf::push: an absolute part replaces, an empty base takes the part as it is, else one separator between
  local r = parts[1] or ""
  for i = 2, #parts do
    local p = parts[i]
    if p:sub(1, 1) == "/" or r == "" then
      r = p
    elseif r:sub(-1) == "/" then
      r = r..p
    else
      r = r.."/"..p
    end
  end
  return r
end)
def("path split", {ins="stream", out="list"}, function(S, inp)
  local function one(p)
    if type(p) ~= "string" then
      throw("path split: expected a string, got "..N.typeof(p))
    end
    local root, cs = pcomps(p)
    local o = list()
    if root then
      o[1] = "/"
    end
    for _, c in ipairs(cs) do
      o[#o + 1] = c[1]
    end
    return o
  end
  return mapover(inp, one)
end)

return C
