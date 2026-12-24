-- SPDX-License-Identifier: MIT
-- The zsh name queries share resolution order but differ in how they present aliases.
local J = R.need("zsh_opts")
local B, BB = J.B, J.BB
local reserved = {}
for name in ("! [[ { } case coproc declare do done elif else end esac export fi float for foreach function if " ..
    "integer local nocorrect readonly repeat select then time typeset until while"):gmatch("%S+") do
  reserved[name] = true
end

local function classify(S, name, o, found)
  if o.p then return end
  if not o.standard then
    if S.aliases and S.aliases[name] then
      local global = S.zglobal and S.zglobal[name]
      if found(global and "global alias" or "alias", S.aliases[name]) then return end
    end
    local ext = S.zsuffix and name:match("^.+%.([^./]+)$")
    if ext and S.zsuffix[ext] and found("suffix alias", S.zsuffix[ext]) then return end
    if reserved[name] and found("reserved") then return end
    if (S.funcs[name] or S.zauto and S.zauto[name]) and found("function") then return end
  end
  if B[name] or BB[name] or R.builtin[name] then found("builtin") end
end

-- -S shows every link, including links in the directory part of the name.
local function links(path, all)
  if path:sub(1, 1) ~= "/" then return path end
  if not all then
    local target = vp.realpath(path)
    return target and path .. " -> " .. target or path
  end
  local readlink = require("dfs").readlink
  local trail = {path}
  for depth = 1, 40 do
    local nextpath
    for pos in path:gmatch("[^/]+()") do
      local prefix = path:sub(1, pos - 1)
      local link = readlink(prefix)
      if link then
        if link:sub(1, 1) ~= "/" then link = prefix:match("^.*/") .. link end
        nextpath = link .. path:sub(pos)
        break
      end
    end
    if not nextpath then break end
    path = nextpath
    trail[#trail + 1] = path
  end
  return table.concat(trail, " -> ")
end

local function describe(S, name, kind, value, o)
  if kind == "function" and (o.f or o.c and not o.w) then
    local body = J.Z.functiontext(S, name, o.indent)
    if body then return J.Z.functionname(S, name) .. " () {\n" .. body .. "\n}" end
  end
  if kind == "suffix alias" then
    local ext = name:match("%.([^./]+)$")
    if o.w then return ext .. ": suffix alias" end
    if o.c then return ext .. ": suffix aliased to " .. value end
    if o.v then return ext .. " is a suffix alias for " .. value end
    return value
  end
  if o.w then return name .. ": " .. (kind or "none") end
  if not kind then return (o.v or o.c) and name .. " not found" or nil end
  if kind == "alias" or kind == "global alias" then
    local global = kind == "global alias"
    if o.c then return name .. (global and ": globally aliased to " or ": aliased to ") .. value end
    if o.v then return name .. (global and " is a global alias for " or " is an alias for ") .. value end
    if o.command then
      return (global and "alias -g " or "alias ") .. J.quote(name, "+", S) .. "=" .. J.quote(value, "+", S)
    end
    return value
  end
  if kind == "command" then
    if o.s or o.S then value = links(value, o.S) end
    return o.v and name .. " is " .. value or value
  end
  if o.c then
    return name .. (kind == "reserved" and ": shell reserved word" or ": shell built-in command")
  end
  if not o.v then return name end
  if kind == "reserved" then return name .. " is a reserved word" end
  if kind == "builtin" then return name .. " is a shell builtin" end
  if not S.funcs[name] then return name .. " is an autoload shell function" end
  local file = S.fsrc and S.fsrc[name]
  if S.cname and (not file or file == "main" or file == "-c") then file = "zsh" end
  local from = file and file ~= "main"
  return name .. " is a shell function" .. (from and " from " .. file or "")
end

local function search(S, name, o, found)
  if not (o.standard or o.a) or name:find("/", 1, true) then
    local path = R.which(S, name)
    if path then found("command", path) end
    return
  end
  local dirs = o.standard and "/bin:/usr/bin" or R.get(S, "PATH") or ""
  for dir in (dirs .. ":"):gmatch("([^:]*):") do
    local path = (dir == "" and "." or dir) .. "/" .. name
    local st = vp.access(path, "x") and vp.stat(path)
    if st and st.type == "f" and found("command", path) then return end
  end
end

local function query(S, args, i, o)
  local status, any = 0, false
  if not args[i] then return 1 end
  for k = i, #args do
    local name, matched = args[k], false
    local function show(kind, value)
      local text = describe(S, name, kind, value, o)
      if text then vp.write(1, text .. "\n") end
      matched, any = true, true
      return not o.a
    end
    classify(S, name, o, show)
    if not matched or o.a then search(S, name, o, show) end
    if not matched and not (o.a and any) then
      status = 1
      local text = describe(S, name, nil, nil, o)
      if text then vp.write(1, text .. "\n") end
    end
  end
  return status
end

B.whence = function(S, a)
  local i = 2
  local options = {v = a[1] == "type", c = a[1] == "where" or a[1] == "which", a = a[1] == "where"}
  while a[i] and a[i]:match("^%-%a") do
    local flags, width = a[i]:match("^%-(%a-)x(.*)$")
    if flags then
      if width == "" then
        i = i + 1
        width = a[i]
      end
      options.indent = math.tointeger(tonumber(width or ""))
      if not options.indent or options.indent > 65536 then
        J.say(S, a[1] .. ": number expected after -x")
        return 1
      end
    end
    for c in (flags or a[i]:sub(2)):gmatch(".") do options[c] = true end
    i = i + 1
  end
  if a[i] == "--" then i = i + 1 end
  return query(S, a, i, options)
end
B.type, B.where, B.which = B.whence, B.whence, B.whence

B.command = function(S, a)
  local i = 2
  local options = {command = true}
  while a[i] and a[i]:match("^%-[pvV]+$") do
    for c in a[i]:sub(2):gmatch(".") do
      if c == "p" then options.standard = true
      else options.v = c == "V" end
    end
    i = i + 1
  end
  if options.v == nil then return BB.command(S, a) end
  if a[i] == "--" then i = i + 1 end
  return query(S, a, i, options)
end
return true
