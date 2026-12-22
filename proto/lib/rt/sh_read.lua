-- SPDX-License-Identifier: MIT
local vp, R = vp, R
local say = R.say
local checksig, getv = R.checksig, R.getv
local concat = table.concat
local M = {}
M.read = function(S, a)
  local i, raw, array, whole = 2, false
  while a[i] and a[i]:match("^%-") do
    if a[i] == "-r" then
      raw = true
    elseif S.dialect == "sh" and a[i]:match("^%-[raA]*[aA][raA]*$") then
      raw = raw or a[i]:find("r", 1, true)
      array = a[i]:match("[aA]")
    elseif S.dialect == "sh" and (a[i]:match("^%-[raA]*N%-1$") or a[i]:match("^%-[raA]*N$") and a[i+1] == "-1") then
      raw = raw or a[i]:find("r", 1, true)
      array = a[i]:match("[aA]") or array
      if a[i]:sub(-1) == "N" then i = i+1 end
      whole = true
    elseif a[i]:match("^%-r*[dNnpt]") then
      return R.bx.BB.read(S, a)
    elseif a[i] == "--" then
      i = i + 1
      break
    else
      say(S, "read: unsupported option " .. a[i])
      return 2
    end
    i = i + 1
  end
  local names = table.move(a, i, #a, 1, {})
  if #names == 0 then names = {"REPLY"} end
  for _, n in ipairs(names) do
    if not n:match("^[%a_][%w_]*$") then
      say(S, "read: " .. n .. ": bad variable name")
      return 2
    end
  end
  if array and #names ~= 1 then
    say(S, "read: expected one array name")
    return 2
  end
  -- Only Korn's whole-stream form needs character codes. Plain read -a
  -- retains field splitting for scripts written for Bash.
  local codes = whole and array == "a"
  -- q marks escaped byte positions in the assembled line; ordinary text stays in whole pieces.
  local buf, q
  local eof = false
  local len = 0
  -- NUL bytes are dropped, as dash and bash do: a value never holds one
  -- A regular file is read in blocks and sought back past the consumed newline. Pipes and terminals consume
  -- only the current line, so a following builtin or child can read the remaining input from the same fd.
  while true do
    local l, ok, why, no = vp.readdelim(0, "\n", false)
    if ok == nil and why and no ~= 4 then
      say(S, "read: " .. why)
      return no == 9 and 2 or 1
    end
    if not ok then
      eof = true
      checksig(S)
    end
    if not codes and l:find("\0", 1, true) then l = l:gsub("%z", "") end
    -- With raw input and no splitting, the first chunk is already
    -- the complete value. Keep the EOF status for an unterminated line.
    if raw and not whole and not array and #names == 1 and (i > #a or getv(S, "IFS") == "") then
      R.set(S, names[1], l)
      return eof and 1 or 0
    end
    if not buf then buf, q = {}, {} end
    local cont = false
    if raw or not l:find("\\", 1, true) then
      buf[#buf + 1] = l
      len = len + #l
    else
      local k = 1
      while k <= #l do
        local b = l:find("\\", k, true)
        local s = l:sub(k, b and b - 1 or -1)
        buf[#buf + 1] = s
        len = len + #s
        if not b then break end
        if b == #l then
          cont = ok
          break
        end
        buf[#buf + 1] = l:sub(b + 1, b + 1)
        len = len + 1
        q[len] = true
        k = b + 2
      end
    end
    if not cont then
      if not whole or not ok then break end
      buf[#buf+1] = "\n"
      len = len+1
    end
  end
  local line = concat(buf)
  if codes then
    R.sharrays.assign(S, names[1], R.need("sh_typeset").codes(S, line))
    return line ~= "" and 0 or 1
  end
  if whole and line ~= "" then
    line = line:gsub("\n$", "")
    eof = false
  end
  if array then
    R.sharrays.assign(S, names[1], R.bx.ifssplit(S, line, nil, q))
    return eof and 1 or 0
  end
  if i > #a then
    R.set(S, "REPLY", line)
    return eof and 1 or 0
  end
  local ifs = getv(S, "IFS")
  if ifs == nil then ifs = " \t\n" end
  -- Share read -n/-d's character-aware delimiter tracking when IFS is wide.
  if R.ifsmb(S, ifs) then
    local fields = R.bx.ifssplit(S, line, #names, q)
    for k, name in ipairs(names) do R.set(S, name, fields[k] or "") end
    return eof and 1 or 0
  end
  local function isw(k)
    local c = line:sub(k, k)
    return c ~= "" and not q[k] and ifs:find(c, 1, true) and (c == " " or c == "\t" or c == "\n")
  end
  local function iss(k)
    local c = line:sub(k, k)
    return c ~= "" and not q[k] and ifs:find(c, 1, true)
  end
  local p, n = 1, #line
  local cls = ifs ~= "" and "[" .. ifs:gsub("(%W)", "%%%1") .. "]"
  -- Find delimiters in C for ordinary text; an escaped delimiter is skipped by its byte position.
  local function nextsep(k)
    if not cls then return n + 1 end
    while k <= n do
      local d = line:find(cls, k)
      if not d then return n + 1 end
      if not q[d] then return d end
      k = d + 1
    end
    return n + 1
  end
  while isw(p) do
    p = p + 1
  end
  -- (the last name takes the rest, less trailing IFS whitespace; a final delimiter goes too when the rest holds no
  -- other one: "a:" is a, "a b:" stays a b:, bash and POSIX)
  for vi = 1, #names do
    local v
    if vi < #names then
      local s = p
      p = nextsep(p)
      v = line:sub(s, p - 1)
      while isw(p) do
        p = p + 1
      end
      if p <= n and iss(p) and not isw(p) then
        p = p + 1
        while isw(p) do
          p = p + 1
        end
      end
    else
      local e = n
      while e >= p and isw(e) do
        e = e - 1
      end
      if e >= p and iss(e) and not isw(e) then
        local t = e - 1
        while t >= p and isw(t) do
          t = t - 1
        end
        if nextsep(p) > t then e = t end
      end
      v = line:sub(p, e)
    end
    R.set(S, names[vi], v)
  end
  return eof and 1 or 0
end
return M
