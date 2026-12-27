-- SPDX-License-Identifier: MIT
-- bash's text of a parsed command: what `declare -f`, `type`, `export -f`, `jobs` and $BASH_COMMAND show.
-- Written from bash's observed output (bash is only an oracle here); the layout:
--   function bodies: one command per line, 4 spaces a level, `;` after each but the last of a { } list;
--   job text: { } and ( ) on one line, if/while/for/case over lines as in a function body.
-- Words keep their source text (w.raw); the text of each $( ) inside is laid out again.
local D = {}
local longlists = require("longlists")
local concat, rep, gsub, sub, match = table.concat, string.rep, string.gsub, string.sub, string.match

-- Keep the original arithmetic expressions for function listings and DEBUG traps.
function D.forparts(text)
  local parts, start, depth, quote, passed = {}, 1, 0
  for i = 1, #text do
    local c = sub(text, i, i)
    if passed then
      passed = false -- (what a backslash quotes)
    elseif c == "\\" and quote ~= "'" then
      passed = true
    elseif quote then
      if c == quote then quote = nil end
    elseif c == '"' or c == "'" then
      quote = c
    elseif c == "(" or c == "{" then
      depth = depth + 1
    elseif c == ")" or c == "}" then
      depth = depth - 1
    elseif c == ";" and depth <= 0 then
      parts[#parts + 1] = sub(text, start, i - 1)
      start = i + 1
    end
  end
  parts[#parts + 1] = sub(text, start)
  return parts
end

-- a part of a word, written at i to j of its text raw, as it is shown; nil: as it is written
local function shown(p, raw, i, j)
  local open, last = sub(raw, i, i + 1), sub(raw, j, j)
  if p.loc then return open == '$"' and "" or nil end -- ($"...": its $ dropped)
  if p.original then return p.original end
  if p.ansi then
    if open ~= "$'" or last ~= "'" then return nil end
    if p.xq then return p.s end -- (in double quotes: the text itself)
    -- $'...' shows as the text it stands for, single-quoted (a lone ' as \')
    return p.s == "'" and "\\'" or "'" .. gsub(p.s, "'", "'\\''") .. "'"
  end
  if last ~= ")" then return nil end
  local function body() return D.list(p.body, {job = true, lvl = 0, ind = D.pretty}) end
  if p.t == "psub" then -- (<( ) and >( ) bodies laid out again too)
    return sub(open, 2) == "(" and p.dir .. "(" .. body() .. ")" or nil
  end
  if open ~= "$(" then return nil end
  local b = body()
  return "$(" .. (sub(b, 1, 1) == "(" and " " or "") .. b .. ")" -- `$( (` must not read as `$((`
end
-- the source text of a word, its $( ) bodies laid out again on one line
local function word(w)
  if type(w) ~= "table" then return tostring(w or "") end
  local raw = w.raw
  if not raw then local o = {} for i, p in ipairs(w) do if p.t ~= "lit" then return "" end o[i] = p.s end return concat(o) end
  if not w.a or not match(raw, "[$(]") then return raw end
  local cs = {}
  local function take(l) for _, p in ipairs(l) do
    if (p.t == "csub" and not p.bq or p.t == "psub" or p.ansi) and p.s0 and p.s1 then cs[#cs + 1] = p end
    if p.loc then cs[#cs + 1] = {loc = true, s0 = p.loc, s1 = p.loc} end
    if p.t == "var" then if p.w then take(p.w) end if p.w2 then take(p.w2) end end end end -- (a ${ } word's own)
  take(w) table.sort(cs, function(x, y) return x.s0 < y.s0 end)
  local o, from = {}, 1
  for _, p in ipairs(cs) do
    local i, j = p.s0 - w.a + 1, p.s1 - w.a + 1
    local text = i >= from and j <= #raw and shown(p, raw, i, j)
    if text then
      o[#o + 1] = sub(raw, from, i - 1)
      o[#o + 1] = text
      from = j + 1
    end
  end
  o[#o + 1] = sub(raw, from)
  return concat(o)
end
D.word = word

function D.pretty(l) return rep("    ", l) end
function D.flat(l) return l > 0 and " " or "" end -- export -f: one space for any depth

local function redir(r, hd)
  local op, t = r.op, word(r.w)
  -- (a default descriptor written out is not shown: 1> as >, 0< as <, bash)
  local fd = r.fdvar and "{" .. r.fdvar .. "}" or r.fd and not (tonumber(r.fd) == 1 and (op == ">" or op == ">>" or op == ">|") or tonumber(r.fd) == 0 and op == "<") and tostring(r.fd) or ""
  -- (a quoted delimiter, however it was quoted, is shown in single quotes, bash)
  if op == "<<" then hd[#hd + 1] = r return fd .. (r.strip and "<<-" or "<<") .. (r.quoted and r.delim and "'" .. gsub(r.delim, "'", "'\\''") .. "'" or r.w and r.w.raw or r.delim or "") end
  if op == ">&" or op == "<&" then
    if t == "-" then return (fd ~= "" and fd or (op == "<&" and "0" or "1")) .. ">&-" end
    if match(t, "^%d+%-?$") or fd ~= "" then return (fd ~= "" and fd or (op == "<&" and "0" or "1")) .. op .. t end
    return op .. t
  end
  return fd .. op .. " " .. t
end
local function redirs(rd, hd) if not rd or #rd == 0 then return "" end local o = {} for i, r in ipairs(rd) do o[i] = redir(r, hd) end return " " .. concat(o, " ") end
-- heredoc bodies, printed after the line that holds them
local function bodies(hd)
  local o = {}
  for _, r in ipairs(hd) do o[#o + 1] = "\n" .. (r.raw or "") .. (r.delim or "") end
  return concat(o) .. (hd[1] and hd[1].zsh and "" or "\n")
end

local cmd
-- a list: c.job lays { } ( ) lists on one line; lvl is the indentation of its lines
function D.list(l, c, sepl)
  local it = {}
  for i, n in ipairs(l) do
    local hd = {}
    local bg = n.t == "bg"
    local s = cmd(bg and n.b or n, c, hd)
    if #hd > 0 then s = s .. (bg and " &" or "") .. bodies(hd) end -- `cmd <<E &`, then the body (bash)
    it[i] = {s = s, hd = #hd > 0, mid = hd.mid, bg = bg, bghd = bg and #hd > 0}
  end
  -- here-document bodies take the place of the `;` after their command; the separator after them has none (bash)
  local o, skip = {}, false
  for i, x in ipairs(it) do
    o[#o + 1] = x.s
    local semi = not (x.hd or x.mid or skip)
    local after = skip
    skip = x.hd
    if i < #it then
      if x.bghd then o[#o + 1] = "  " -- bash: two blanks after the bodies of a background command
      elseif x.bg then o[#o + 1] = " & "
      -- (on one line, as in a $( ): a newline instead, bash; one that would lose its `;` too, so the text still reads
      -- as separate commands)
      elseif not semi then o[#o + 1] = sepl and "\n" .. c.ind(c.lvl) or ((x.hd or after) and "\n" or " ")
      else o[#o + 1] = sepl and ";\n" .. c.ind(c.lvl) or "; " end
    elseif x.bg and not x.bghd then o[#o + 1] = " &" end
  end
  local z = it[#it]
  return concat(o), z and z.hd, z and z.bg
end
-- a body over lines: each command ends with `;` (bash), one with a here-document with its body
local function body(l, c, lvl, loop)
  local cc = {job = c.job, lvl = lvl, ind = c.ind}
  local s, hd, bg = D.list(l, cc, true)
  if loop and hd then loop.mid = true end
  return c.ind(lvl) .. s .. ((hd or bg) and "" or ";") .. "\n"
end
-- a { } list: on its own lines in a function body, else on one line
local function group(l, c, top)
  if c.job then local s, hd, bg = D.list(l, c, false) return "{ " .. s .. ((hd or bg) and " " or "; ") .. "}" end
  local cc = {job = false, lvl = c.lvl + 1, ind = c.ind}
  local s = D.list(l, cc, true)
  return "{ " .. ((top and c.flat) and "" or "\n") .. cc.ind(cc.lvl) .. s .. "\n" .. c.ind(c.lvl) .. "}"
end
local function inline(l, c) local s = D.list(l, {job = true, lvl = c.lvl, ind = c.ind}, false) return s end
-- a condition and the word after it: no ; after a background command (if : & then)
-- (one ending in a here-document's body: the word on a line of its own, indented as the command, bash)
-- (in a function body, a condition of several commands: one a line, bash)
local function headw(l, c, w) local s, hd, bg = D.list(l, {job = true, lvl = c.lvl, ind = c.ind}, not c.job)
  if hd then if sub(s, -1) ~= "\n" then s = s .. "\n" end return s .. c.ind(c.lvl) .. w end
  return s .. (bg and " " or "; ") .. w end

local function cond(e)
  local s
  if e.t == "and" or e.t == "or" then
    -- (a && b && c: the tree is as deep as the list is long, its text put together once)
    local back, l = {cond(e.r)}, e.l
    while l.t == e.t and (l.paren or 0) == 0 do
      back[#back + 1] = cond(l.r)
      l = l.l
    end
    local o = {cond(l)}
    for i = #back, 1, -1 do o[#o + 1] = back[i] end
    s = concat(o, e.t == "and" and " && " or " || ")
  elseif e.t == "not" then s = "! " .. cond(e.e)
  elseif e.t == "un" then s = e.op .. " " .. word(e.w)
  elseif e.t == "zcomp" then local o = {e.op} for _, w in ipairs(e.ws) do o[#o + 1] = word(w) end s = table.concat(o, " ")
  elseif e.t == "bin" then s = word(e.l) .. " " .. e.op .. " " .. word(e.r)
  else s = "-n " .. word(e.w) end -- (a lone word: its test written out, bash)
  for _ = 1, e.paren or 0 do s = "( " .. s .. " )" end
  return s
end

local function func(n, c, nested)
  local b = n.b
  local cc = {job = false, lvl = c.lvl, ind = c.ind, flat = c.flat}
  local t
  if b.t == "group" then local hd = {} t = group(b.body, cc, true) .. redirs(b.rd, hd) if #hd > 0 then t = t .. bodies(hd) end
  else t = group({b}, cc, true) end
  -- (a name that would read as an assignment keeps the keyword, bash)
  return ((nested or match(n.n, "^[%a_][%w_]*%+?=")) and "function " or "") .. n.n .. " () \n" .. c.ind(c.lvl) .. t
end

local declarations = {typeset = true, declare = true, ["local"] = true, integer = true,
  float = true, export = true, readonly = true}

function cmd(n, c, hd)
  local t = n.t
  if t == "simple" then
    local o = {}
    -- (an assignment's value: its $( ) laid out again, as in a word)
    for _, a in ipairs(n.as or {}) do local r = a.raw or (a.n .. "=")
      if a.w and a.w.raw == r and a.w.a then r = word(a.w) end
      o[#o + 1] = r end
    for _, w in ipairs(n.ws or {}) do o[#o + 1] = word(w) end
    local suffix = redirs(n.rd, hd)
    if #o == 0 then return sub(suffix, 2) end
    if n.zsh and suffix == "" and (#n.ws == 0 or
        declarations[o[#n.as + 1]] and (n.kw or n.wasg)) then
      suffix = " "
    end
    return concat(o, " ") .. suffix
  elseif t == "pipe" then
    if n.zsh and n.neg and not n.time and #n.s == 0 then return "!" end
    local o = {}
    for i, s in ipairs(n.s) do
      local h = {}
      o[#o + 1] = cmd(s, c, h)
      -- zsh prints all here-documents after the complete pipeline.
      if h[1] and h[1].zsh then
        for _, r in ipairs(h) do hd[#hd + 1] = r end
        h = {}
      end
      if i < #n.s then
        -- (|& shows as 2>&1 |, bash)
        local bar = "|" if n.amp and n.amp[i] then o[#o] = o[#o] .. " 2>&1" end
        if #h > 0 then o[#o + 1] = " " .. bar .. bodies(h) .. "  " hd.mid = true else o[#o + 1] = " " .. bar .. " " end
      else for _, r in ipairs(h) do hd[#hd + 1] = r end end
    end
    return (n.time and (n.time.p and "time -p " or "time ") or "") .. (n.neg and "! " or "") .. concat(o)
  elseif t == "andor" then
    -- (here-documents of the left side: their bodies right after the operator, then the right side, bash)
    local items, ops = longlists.items(n)
    local h = {}
    local o = {cmd(items[1], c, h)}
    for i = 2, #items do
      o[#o + 1] = ops[i] == "&&" and " && " or " || "
      if #h > 0 then
        if i == #items then hd.mid = true end
        o[#o + 1] = bodies(h) .. " "
      end
      h = i == #items and hd or {}
      o[#o + 1] = cmd(items[i], c, h)
    end
    return concat(o)
  elseif t == "bg" then return cmd(n.b, c, hd) .. " &"
  elseif t == "group" then return group(n.body, c) .. redirs(n.rd, hd)
  elseif t == "subshell" then
    if n.zsh and not c.job and not c.flat then
      local cc = {job = false, lvl = c.lvl + 1, ind = c.ind}
      return "(\n" .. cc.ind(cc.lvl) .. D.list(n.body, cc, true) .. "\n" .. c.ind(c.lvl) .. ")" .. redirs(n.rd, hd)
    end
    return "( " .. D.list(n.body, c, not c.job) .. " )" .. redirs(n.rd, hd)
  elseif t == "arith" then return (n.src and "((" .. n.src .. "))" or "(( " .. (n.raw or "") .. " ))") .. redirs(n.rd, hd) -- (as written, bash)
  elseif t == "cond" then return "[[ " .. cond(n.e) .. " ]]" .. redirs(n.rd, hd)
  elseif t == "if" then
    local function arms(k, lvl)
      local a = n.arms[k]
      local s = "if " .. headw(a.c, {job = c.job, lvl = lvl, ind = c.ind}, "then") .. "\n" .. body(a.b, c, lvl + 1)
      if n.arms[k + 1] then s = s .. c.ind(lvl) .. "else\n" .. c.ind(lvl + 1) .. arms(k + 1, lvl + 1) .. ";\n"
      elseif n.els then s = s .. c.ind(lvl) .. "else\n" .. body(n.els, c, lvl + 1) end
      return s .. c.ind(lvl) .. "fi"
    end
    return arms(1, c.lvl) .. redirs(n.rd, hd)
  elseif t == "while" then
    return (n.neg and "until " or "while ") .. headw(n.c, c, "do") .. "\n"
      .. body(n.b, c, c.lvl + 1, hd) .. c.ind(c.lvl) .. "done" .. redirs(n.rd, hd)
  elseif t == "for" or t == "select" then
    local ws = {} for i, w in ipairs(n.ws or {}) do ws[i] = word(w) end
    return t .. " " .. (n.n or n.bad or "") .. " in " .. (n.ws and concat(ws, " ") or '"$@"') .. ";\n" .. c.ind(c.lvl) .. "do\n"
      .. body(n.b, c, c.lvl + 1, hd) .. c.ind(c.lvl) .. "done" .. redirs(n.rd, hd)
  elseif t == "arithfor" then
    -- (an empty one shows as 1, bash)
    local r = {}
    for i = 1, 3 do
      r[i] = match(n.raws and n.raws[i] or "", "^%s*(.*)$")
      if r[i] == "" then r[i] = "1" end
    end
    return "for ((" .. concat(r, "; ") .. "))\n" .. c.ind(c.lvl) .. "do\n"

      .. body(n.b, c, c.lvl + 1, hd) .. c.ind(c.lvl) .. "done" .. redirs(n.rd, hd)
  elseif t == "case" then
    local zsh = n.zsh and not c.job and not c.flat
    local o = {"case " .. word(n.w) .. (zsh and " in\n" or " in \n")}
    for _, a in ipairs(n.arms) do
      local ps = {} for i, p in ipairs(a.ps) do ps[i] = word(p) end
      local cc = {job = c.job, lvl = c.lvl + 2, ind = c.ind}
      local commands = D.list(a.b, cc, true)
      local indent = c.ind(c.lvl + 1)
      if zsh then
        local term = a.term == ";;&" and ";|" or a.term
        o[#o + 1] = indent .. "(" .. concat(ps, " | ") .. ") " .. commands .. " " .. term .. "\n"
      else
        -- A first pattern esac needs the opening parenthesis to read back correctly.
        o[#o + 1] = indent .. (ps[1] == "esac" and "(" or "") .. concat(ps, " | ") .. ")\n"
        if #a.b > 0 then o[#o + 1] = cc.ind(cc.lvl) .. commands end
        o[#o + 1] = "\n" .. indent .. a.term .. "\n"
      end
    end
    return concat(o) .. c.ind(c.lvl) .. "esac" .. redirs(n.rd, hd)
  elseif t == "anon" then
    local args = {"() " .. cmd(n.f.b, c, hd)}
    for _, w in ipairs(n.ws) do args[#args + 1] = word(w) end
    return concat(args, " ") .. redirs(n.rd, hd)
  elseif t == "always" then
    return group(n.body, c) .. " always " .. group(n.fin, c) .. redirs(n.rd, hd)
  elseif t == "repeat" then
    return "repeat " .. word(n.w) .. "\n" .. c.ind(c.lvl) .. "do\n"
      .. body(n.b, c, c.lvl + 1, hd) .. c.ind(c.lvl) .. "done" .. redirs(n.rd, hd)
  elseif t == "func" then return func(n, c, true)
  elseif t == "coproc" then -- (a compound command's coproc shows its name, COPROC too; a simple command's none, bash)
    local b = n.b while type(b) == "table" and b.t == "pipe" and #b.s == 1 and not b.neg and not b.time do b = b.s[1] end
    return "coproc " .. ((n.n ~= "COPROC" or not (type(b) == "table" and b.t == "simple")) and n.n .. " " or "") .. cmd(n.b, c, hd)
  end
  return ""
end

-- one command as `jobs` and $BASH_COMMAND show it
-- withhd: the here-documents' bodies after it (each body and its delimiter on lines of their own)
function D.cmd(n, withhd)
  local hd = {}
  local s = cmd(n, {job = true, lvl = 0, ind = D.pretty}, hd)
  if withhd and #hd > 0 then s = s .. bodies(hd) end
  return s
end
-- Noninteractive zsh passes an empty history line and two renderings of
-- the command to preexec. A function body is elided in the short form.
function D.preexec(list, q)
  if #list == 0 then return "" end
  local compact, full = {}, {}
  for i, n in ipairs(list) do
    if n.t == "func" and n.src then
      compact[i] = n.n .. " () { ... }"
      full[i] = n.n .. " () " .. n.src:gsub("^{ *\n", "{\n"):gsub("\n    ", "\n\t")
    else
      compact[i] = D.cmd(n)
      full[i] = D.cmd(n, true)
    end
  end
  return "R.bx.Z.preexec(S,"
    .. q(concat(compact, "; ")) .. "," .. q(concat(full, "\n")) .. ") "
end

-- a job's text: bash leaves out the `!` of its pipeline
function D.job(n)
  if n.t == "pipe" and n.neg then local c = {} for k, v in pairs(n) do c[k] = v end c.neg = false n = c end
  return D.cmd(n)
end
-- a function's body as `declare -f` shows it after "NAME () \n" (flat: as export -f puts it in the environment)
function D.fbody(n, flat)
  local c = {job = false, lvl = 0, ind = flat and D.flat or D.pretty, flat = flat}
  local b = n.b
  if b.t == "group" then local hd = {} local t = group(b.body, c, true) .. redirs(b.rd, hd) return #hd > 0 and t .. bodies(hd) or t end
  return group({b}, c, true)
end

return D
