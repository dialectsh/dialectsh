-- SPDX-License-Identifier: MIT
-- fmt [-cstu] [-p PREFIX] [-w WIDTH] [-g GOAL] [-WIDTH] [FILE...]: fill paragraphs, with GNU fmt's options, words and
-- messages. A paragraph is a run of lines with the same indentation; with -c or -t its first line may be indented
-- differently and the lines after it take the second line's indentation; -s splits long lines but joins none; -p
-- formats only the lines that begin with PREFIX (after blanks), and passes the others through. Spacing inside a line is
-- kept (with -u one space between words and two after a sentence); where lines are joined, a word ending a sentence
-- gets two spaces. Lines are filled greedily, shorter than WIDTH; GNU's fmt weighs the breaks of a whole paragraph,
-- so its lines can break earlier (-g is read and not used). MIT
local R = ...
local unicode = vp.libload((DSH_LIB or ".") .. "/clitools/unicode.lua", _ENV)()

local function usage(msg)
  vp.write(2, "fmt: " .. msg .. "\nTry 'fmt --help' for more information.\n")
  error({k = "exit", n = 1}, 0)
end

local LONG = {["crown-margin"] = "c", ["goal"] = "g", ["prefix"] = "p", ["split-only"] = "s",
  ["tagged-paragraph"] = "t", ["uniform-spacing"] = "u", ["width"] = "w"}
local TAKES = {g = true, p = true, w = true}

local function number(o, k, v)
  local n = v:match("^%d+$") and tonumber(v)
  local what = k == "g" and "goal" or "width"
  if not n then usage("invalid " .. what .. ": '" .. v .. "'") end
  if n > 2500 then
    vp.write(2, "fmt: invalid " .. what .. ": '" .. v .. "': Value too large for defined data type\n")
    error({k = "exit", n = 1}, 0)
  end
  o[k] = n
end

local function set(o, k, v)
  if k == "w" or k == "g" then number(o, k, v)
  elseif k == "p" then o.p = v
  else o[k] = true end
end

local function long(o, a, i)
  local x = a[i]
  local name, eq, v = x:match("^%-%-([^=]+)(=?)(.*)$")
  local k
  for l, s in pairs(LONG) do
    if l == name then k = s break end
    if l:sub(1, #name) == name then
      if k then usage("option '" .. x .. "' is ambiguous") end
      k = s
    end
  end
  if not k then usage("unrecognized option '" .. x .. "'") end
  if TAKES[k] and eq == "" then
    i = i + 1
    v = a[i]
    if not v then usage("option '--" .. name .. "' requires an argument") end
  end
  set(o, k, TAKES[k] and v or nil)
  return i
end

local function short(o, a, i)
  local x, p = a[i], 2
  while p <= #x do
    local c = x:sub(p, p)
    if not ("cgpstuw"):find(c, 1, true) then usage("invalid option -- '" .. c .. "'") end
    if TAKES[c] then
      local v = x:sub(p + 1)
      if v == "" then
        i = i + 1
        v = a[i]
        if not v then usage("option requires an argument -- '" .. c .. "'") end
      end
      set(o, c, v)
      break
    end
    set(o, c)
    p = p + 1
  end
  return i
end

local function parse(a)
  local o, files, i = {w = 75}, {}, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #files + 1, files)
      break
    elseif x:match("^%-%-.") then i = long(o, a, i)
    elseif x:match("^%-%d+$") and i == 2 then number(o, "w", x:sub(2))
    elseif x:match("^%-.") then i = short(o, a, i)
    else files[#files + 1] = x end
    i = i + 1
  end
  if o.g and o.g > o.w then
    vp.write(2, "fmt: invalid width: '" .. o.g .. "': Value too large for defined data type\n")
    error({k = "exit", n = 1}, 0)
  end
  if #files == 0 then files[1] = "-" end
  return o, files
end

-- the display column after a string that starts at column col
local function columns(s, col)
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    col = c == "\t" and col + 8 - col % 8 or col + unicode.width(c)
  end
  return col
end

-- a line split in its lead (blanks, prefix, blanks) and words, each with the blanks after it; nil without the prefix
local function split(o, s)
  local lead = s:match("^[ \t]*")
  if o.p then
    if s:sub(#lead + 1, #lead + #o.p) ~= o.p then return nil end
    lead = lead .. o.p
    lead = lead .. s:match("^[ \t]*", #lead + 1)
  end
  local words = {}
  for w, sp, p in s:gmatch("([^ \t]+)([ \t]*)()", #lead + 1) do
    local last = p > #s
    -- a sentence ends with . ? or ! (closing quotes or brackets after it) and two spaces or the line's end
    local stop = w:match("[.?!][\"')%]]*$") and (last or sp:sub(1, 2) == "  " or sp:sub(1, 1) == "\t")
    words[#words + 1] = {w = w, sp = sp, stop = stop and true or false, last = last}
  end
  return {lead = lead, ind = columns(lead, 0), words = words}
end

-- the space after a word: as in the line (one, or two after a sentence with -u); at a joined line's end one or two
local function gap(o, word)
  if word.last or o.u then return word.stop and "  " or " " end
  return word.sp
end

-- fill one paragraph: its words, the first line's lead and the others'
local function fill(o, out, words, lead1, lead2)
  local line, lead, col = {}, lead1, nil
  for k, word in ipairs(words) do
    if col then
      local g = gap(o, words[k - 1])
      local c = columns(word.w, columns(g, col))
      if c >= o.w then
        out[#out + 1] = lead .. table.concat(line) .. "\n"
        line, lead, col = {}, lead2, nil
      else
        line[#line + 1] = g
        line[#line + 1] = word.w
        col = c
      end
    end
    if not col then
      line[#line + 1] = word.w
      col = columns(word.w, columns(lead, 0))
    end
  end
  if #line > 0 then out[#out + 1] = lead .. table.concat(line) .. "\n" end
end

-- the paragraph that starts at line i: its words, its second lead and the line after it
local function paragraph(o, lines, i, first)
  local words, lead2, ind = {}, first.lead, first.ind
  table.move(first.words, 1, #first.words, 1, words)
  local j = i + 1
  local second = not o.s and lines[j] and split(o, lines[j])
  if second and #second.words > 0 and (o.c or o.t or second.ind == ind) then
    lead2, ind = second.lead, second.ind
    while lines[j] do
      local nxt = split(o, lines[j])
      if not nxt or #nxt.words == 0 or nxt.ind ~= ind then break end
      table.move(nxt.words, 1, #nxt.words, #words + 1, words)
      j = j + 1
    end
  end
  return words, lead2, j
end

local function format(o, data, out)
  local lines = {}
  for s in (data:sub(-1) == "\n" and data or data .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = s end
  local i = 1
  while i <= #lines do
    local first = split(o, lines[i])
    if not first or #first.words == 0 then
      out[#out + 1] = (first and first.lead:gsub("[ \t]+$", "") or lines[i]) .. "\n"
      i = i + 1
    else
      local words, lead2, j = paragraph(o, lines, i, first)
      fill(o, out, words, first.lead, lead2)
      i = j
    end
  end
end

local function slurp(fd)
  local chunks = {}
  while true do
    local s, err = vp.read(fd, 65536)
    if not s or s == "" then return table.concat(chunks), err end
    chunks[#chunks + 1] = s
  end
end

local function run(S, a)
  local o, files = parse(a)
  local status = 0
  for _, path in ipairs(files) do
    local fd, e = 0
    if path ~= "-" then fd, e = vp.open(path, "r") end
    if not fd then
      vp.write(2, "fmt: cannot open " .. R.lquote(S, path) .. " for reading: " .. tostring(e) .. "\n")
      status = 1
    else
      local data, err = slurp(fd)
      if path ~= "-" then vp.close(fd) end
      if err then
        vp.write(2, "fmt: " .. path .. ": " .. tostring(err) .. "\n")
        status = 1
      end
      local out = {}
      format(o, data, out)
      if not vp.write(1, table.concat(out)) then return 1 end
    end
  end
  return status
end
return {accepts = function() return true end, run = run}
