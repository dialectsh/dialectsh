-- SPDX-License-Identifier: MIT
-- rt/zsh_stat.lua: zstat, the builtin of zsh's zsh/stat module, for lib/rt/zsh_b.lua. Written from the zshmodules
-- manual and black-box comparison with zsh 5.9:
--   zstat [-gnNolLtTrs] [-f fd] [-H hash] [-A array] [-F fmt] [+element] [file ...]
-- Elements: device inode mode nlink uid gid rdev size atime mtime ctime blksize blocks link (a prefix will do).
-- -s gives strings (the mode as ls -l does, user and group names, times through -F, by default
-- "%a %b %e %k:%M:%S %Z %Y"), -r both ("raw (string)"), -o the mode in octal, -L lstat (link: where a link points),
-- -A and -H store into an array or an association, -n and -N show or hide file names, -t and -T element names.
local J = R.need("zsh_opts")
local X, B = J.X, J.B
local dfs = package.preload["dfs"]("dfs")
local concat, find, format, sub = table.concat, string.find, string.format, string.sub

local ELEMENTS = {"device", "inode", "mode", "nlink", "uid", "gid", "rdev", "size", "atime", "mtime", "ctime",
  "blksize", "blocks", "link"}
local TIMES = {atime = true, mtime = true, ctime = true}
local TYPECHAR = {f = "-", d = "d", l = "l", p = "p", c = "c", b = "b", s = "s"}

local function bad(S, msg)
  J.Z.callerror(S, msg, S.cname and "zsh" or S.srcfile or S.file or "zsh", "zstat")
  return 1
end

-- the mode as ls -l writes it, set-id and sticky bits too
local function modestring(st)
  local m, out = st.mode, {TYPECHAR[st.type] or "?"}
  local bits = {{256, "r"}, {128, "w"}, {64, "x", 2048, "s"}, {32, "r"}, {16, "w"}, {8, "x", 1024, "s"},
    {4, "r"}, {2, "w"}, {1, "x", 512, "t"}}
  for _, b in ipairs(bits) do
    local on = m & b[1] ~= 0
    if b[3] and m & b[3] ~= 0 then out[#out + 1] = on and b[4] or b[4]:upper()
    else out[#out + 1] = on and b[2] or "-" end
  end
  return concat(out)
end

local function element(name)
  for _, e in ipairs(ELEMENTS) do
    if sub(e, 1, #name) == name then return e end
  end
end

-- the values of one file, raw and as strings
local function values(S, st, path, o)
  local raw = {device = st.dev, inode = st.ino, mode = st.fullmode, nlink = st.nlink, uid = st.uid, gid = st.gid,
    rdev = st.rdev, size = st.size, atime = st.atime_s, mtime = st.mtime_s, ctime = st.ctime_s,
    blksize = st.blksize, blocks = st.blocks, link = ""}
  if st.type == "l" and path then raw.link = dfs.readlink(path) or "" end
  local str = {}
  for _, e in ipairs(ELEMENTS) do str[e] = tostring(raw[e]) end
  local date = R.need("zsh_prompt").date
  if o.s or o.r then
    str.mode = modestring(st)
    str.uid = dfs.username(st.uid) or str.uid
    str.gid = dfs.groupname(st.gid) or str.gid
    for e in pairs(TIMES) do str[e] = date(S, o.F or "%a %b %e %k:%M:%S %Z %Y", raw[e], 0) end
  end
  local out = {}
  for _, e in ipairs(ELEMENTS) do
    local v = tostring(raw[e])
    if e == "mode" and o.o then v = format("0%o", raw[e]) end
    if o.r and str[e] ~= v and e ~= "link" then v = v .. " (" .. str[e] .. ")"
    elseif o.s then v = str[e] end
    out[e] = v
  end
  return out
end

B.zstat = function(S, a)
  local o, i, want = {}, 2, nil
  while a[i] do
    local x = a[i]
    if x == "--" then i = i + 1 break end
    if sub(x, 1, 1) == "+" and #x > 1 then
      want = element(sub(x, 2))
      if not want then return bad(S, sub(x, 2) .. ": no such stat element") end
    elseif sub(x, 1, 1) == "-" and #x > 1 then
      local k = 2
      while k <= #x do
        local c = sub(x, k, k)
        if c == "f" or c == "H" or c == "A" or c == "F" then
          local v = sub(x, k + 1)
          if v == "" then i = i + 1 v = a[i] end
          if not v then return bad(S, "argument expected after -" .. c) end
          o[c] = v
          if c == "F" then o.s = true end
          break
        elseif find("gnNolLtTrs", c, 1, true) then o[c] = true
        else return bad(S, "bad option: -" .. c) end
        k = k + 1
      end
    else break end
    i = i + 1
  end
  local files = {}
  for k = i, #a do files[#files + 1] = a[k] end
  if o.f then files = {false} end
  if #files == 0 then return bad(S, "no files given") end
  local names = (o.n or #files > 1) and not o.N
  local stored, st = {}, 0
  local lines = {}
  for _, path in ipairs(files) do
    local info, err
    if path then info, err = dfs.stat(path, o.L)
    else info, err = dfs.fstat(math.tointeger(tonumber(o.f)) or -1) end
    if not info then
      st = 1
      bad(S, (path or o.f) .. ": " .. (err or "no such file or directory"):lower())
    else
      local v = values(S, info, path, o)
      if o.A or o.H then
        if want then stored[#stored + 1] = v[want]
        else for _, e in ipairs(ELEMENTS) do stored[#stored + 1] = o.H and e or nil stored[#stored + 1] = v[e] end end
      elseif want then
        local prefix = names and path and path .. " " or ""
        if o.t then prefix = prefix .. want .. " " end
        lines[#lines + 1] = prefix .. v[want]
      else
        if names and path then lines[#lines + 1] = path .. ":" end
        for _, e in ipairs(ELEMENTS) do
          lines[#lines + 1] = o.T and v[e] or e .. string.rep(" ", 8 - #e) .. v[e]
        end
        if names then lines[#lines + 1] = "" end
      end
    end
  end
  if o.H then
    local pairs_ = {}
    for k = 1, #stored, 2 do pairs_[#pairs_ + 1] = stored[k] pairs_[#pairs_ + 1] = stored[k + 1] end
    local r = S.vars[o.H]
    if not (r and r.A) then X.BB.typeset(S, {"typeset", "-gA", o.H}) end
    X.setarr(S, o.H, false, function() return pairs_ end, "A")
  elseif o.A then
    X.setarr(S, o.A, false, function() return stored end)
  end
  if #lines > 0 then vp.write(1, concat(lines, "\n") .. "\n") end
  return st
end
return J
