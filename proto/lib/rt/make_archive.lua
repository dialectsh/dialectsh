-- SPDX-License-Identifier: MIT
-- Unix ar member references in Makefile rules. Walk headers only, including
-- GNU // string tables and BSD #1/ inline names. Never run ar for a lookup.
local R, vp = R, vp
local M = {}

function M.parts(name)
  return name:match("^([^()]+)%(([^()]+)%)$")
end

function M.prerequisite(name)
  local _, member = M.parts(name)
  return member or name
end

-- Preserve the existing quoted-blank tokenizer. Only an opening parenthesis
-- with a matching closing word starts an archive member list.
function M.words(split, text)
  if not text:find("(", 1, true) then return split(text) end
  local result, pending, archive = {}
  for w in split(text) do
    if not pending then
      archive = w:match("^([^()]+)%([^()]*$")
      if archive then pending = {} end
    end
    if pending then
      pending[#pending+1] = w
      if w:sub(-1) == ")" then
        pending[1] = pending[1]:sub(#archive+2)
        pending[#pending] = w:sub(1, -2)
        for _, name in ipairs(pending) do
          if name ~= "" then result[#result+1] = archive .. "(" .. name .. ")" end
        end
        pending = nil
      end
    else result[#result+1] = w end
  end
  if pending then table.move(pending, 1, #pending, #result+1, result) end
  local index = 0
  return function()
    index = index + 1
    return result[index]
  end
end

-- -> the times of the members by name, and where the headers with them are
local function scan(fd, size)
  if vp.read(fd, 8) ~= "!<arch>\n" then return end
  local members, places, strings, offset = {}, {}, nil, 8
  while offset < size do
    if not vp.seek(fd, offset) then return end
    local h = vp.read(fd, 60)
    if not h or #h ~= 60 or h:sub(59) ~= "`\n" then return end
    local n = tonumber(h:sub(49,58):match("^%s*(%d+)%s*$") or "")
    if not n or n > size-offset-60 then return end
    local key = h:sub(1,16):gsub(" +$", "")
    local stamp = tonumber(h:sub(17,28)) or 0
    local name
    if key == "//" then
      strings = {start = offset+60, length = n}
    elseif key:match("^/%d+$") then
      local at = tonumber(key:sub(2))
      if not strings or at >= strings.length or not vp.seek(fd, strings.start+at) then return end
      local entry = vp.read(fd, math.min(4096, strings.length-at))
      name = entry and entry:match("^(.-)/\n")
    elseif key:match("^#1/%d+$") then
      local len = tonumber(key:sub(4))
      if len > n or len > 4096 then return end
      local entry = vp.read(fd, len)
      name = entry and entry:gsub("%z+$", "")
    elseif key ~= "/" and key ~= "/SYM64/" then
      name = key:gsub("/$", "")
    end
    if name and not members[name] then members[name], places[name] = stamp, offset end
    offset = offset + 60 + n + n%2
  end
  return members, places
end

function M.bind(S, links)
  local cache = {}
  local function contents(file)
    local st = vp.stat(file)
    if not st or st.type ~= "f" then return end
    local old = cache[file]
    if old and st.dev == old.dev and st.ino == old.ino and st.size == old.size and st.mtime == old.mtime then
      return old.members
    end
    local fd = R.open(S, file, "r")
    if not fd then return end
    st.members = scan(fd, st.size)
    vp.close(fd)
    cache[file] = st
    return st.members
  end
  local function membertime(file, name)
    local members = contents(file)
    return members and members[name:match("[^/]+$")]
  end
  local function exists(path)
    local file, member = M.parts(path)
    if file then return membertime(file, member) ~= nil end
    return vp.stat(path, links) ~= nil
  end
  local function glob(path)
    local file, pat = M.parts(path)
    if not file then return vp.glob(path) end
    local names = {}
    for member in pairs(contents(file) or {}) do
      if vp.fnmatch(pat, member) then names[#names+1] = file .. "(" .. member .. ")" end
    end
    return names
  end
  -- make -t: the time of a member is in its archive, that of a file its own. A failure is told -> whether it was set
  local function touch(E, path, who, errw)
    local file, member = M.parts(path)
    if not file then return E.sh.cmd("touch", "--", path):status() == 0 end
    local fd = vp.stat(file) and R.open(S, file, "rw")
    local why = "Archive '" .. file .. "' does not exist"
    if fd then
      local _, places = scan(fd, vp.stat(file).size)
      local at = places and places[member:match("[^/]+$")]
      why = places and "Member '" .. member .. "' does not exist in '" .. file .. "'" or "'" .. file .. "' is not a valid archive"
      if at then
        local ok, e = vp.seek(fd, at + 16)
        if ok then ok, e = vp.write(fd, ("%-12d"):format(os.time())) end
        why = not ok and file .. ": " .. tostring(e) or nil
      end
      vp.close(fd)
      cache[file] = nil
    end
    if why then errw(who .. ": touch: " .. why .. "\n") end
    return why == nil
  end
  return {time = membertime, exists = exists, glob = glob, touch = touch}
end

function M.builtin(rules)
  local line = {text = "$(AR) $(ARFLAGS) $@ $<", line = 0, file = "builtin"}
  rules[#rules+1] = {tp = "(%)", prereqs = {"%"}, order = {}, builtin = true,
    recipe = {lines = {line}, has = true}}
end

return M
