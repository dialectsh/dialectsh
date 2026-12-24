-- SPDX-License-Identifier: MIT
-- make frontend: a Makefile -> Lua text for lib/rt/make.lua, one output line per source line. MIT
-- Pure compiler for GNU make syntax (spec/11-make.md). It does what make decides before expanding anything: logical
-- lines (`\` continuation), comments, define bodies, directives, and whether a line assigns a variable or is a rule.
-- What needs values (the targets of a rule, conditions, a line made by $(eval) or a function) is the runtime's.
-- The rules become tasks of the dsh task engine (lib/rt/dsh_task.lua), so make and dsh share one dependency walk.
local fe = {program = true, chunk = true, environment = "make"}
local find, match, sub, concat, gsub = string.find, string.match, string.sub, table.concat, string.gsub
local function q(s) return (string.format("%q", s):gsub("\\\n", "\\n"):gsub("\r", "\\13")) end
local function fail(line, m) error({k = "syntax", m = m, line = line}, 0) end
local COND = {ifeq = 1, ifneq = 1, ifdef = 1, ifndef = 1}
local MOD = {override = "o", export = "x", private = "p", unexport = "u"}
local function trim(s) local from = find(s, "%S") return from and match(s, "^.*%S", from) or "" end

-- the first position in s, from i, of a character of set outside $(…) and ${…}; a `\#` is no `#`
local function top(s, set, i)
  i = i or 1
  local n, close = #s, {}
  while i <= n do
    if not close[1] then
      local a = find(s, "[$\\" .. set .. "]", i)
      if not a then return nil end
      i = a
    end
    local ch = sub(s, i, i)
    if ch == "$" then local d = sub(s, i + 1, i + 1)
      -- A deferred reference in a prerequisite may itself contain assignment punctuation.
      -- The inline recipe delimiter is recognized before deferred expansion.
      if set ~= ";" and d == "$" and match(sub(s, i + 2, i + 2), "[({]") then
        i = i + 1
        d = sub(s, i + 1, i + 1)
      end
      if d == "(" then close[#close + 1] = ")" elseif d == "{" then close[#close + 1] = "}" end
      i = i + 2
    elseif close[1] then
      if ch == close[#close] then close[#close] = nil elseif ch == "(" then close[#close + 1] = ")" elseif ch == "{" then close[#close + 1] = "}" end
      i = i + 1
    elseif ch == "\\" and sub(s, i + 1, i + 1) == "#" then i = i + 2
    elseif ch == "\\" and find(set, ":", 1, true) and match(sub(s, i + 1, i + 1), "[\\:]") then
      i = i + 2
    elseif find(set, ch, 1, true) then return i
    else i = i + 1 end
  end
end
-- the text before a comment; a `\#` outside a reference is a plain `#`
local function nocomment(s)
  local c = top(s, "#") if c then s = sub(s, 1, c - 1) end
  local o, i, depth = {}, 1, 0
  while true do
    local a = find(s, "[\\%$()]", i) if not a then o[#o + 1] = sub(s, i) break end
    local ch = sub(s, a, a)
    if ch == "\\" and depth == 0 and sub(s, a + 1, a + 1) == "#" then o[#o + 1] = sub(s, i, a - 1) .. "#" i = a + 2
    else if ch == "(" then depth = depth + 1 elseif ch == ")" and depth > 0 then depth = depth - 1 end
      o[#o + 1] = sub(s, i, a) i = a + 1 end
  end
  return concat(o) end
-- Fold a non-recipe continuation, including paired backslashes before the final one.
local function continuation(text)
  local n = #(match(text, "(\\+)$") or "")
  if n % 2 == 0 then return text, false end
  local prefix = sub(text, 1, #text - n) .. string.rep("\\", n // 2)
  return gsub(prefix, "%s+$", ""), true, prefix end
-- Makefile text may be read under .POSIX, possibly set by an include.
-- Keep both forms until the line runs. Recipe text keeps the original
-- continuations with just one leading prefix character removed.
local function foldedLine(lines, i, pre)
  local text = lines[i]
  local part, more, preserved = continuation(text)
  if not more or i == #lines then return i, text, nil, text end
  local parts, raws, posixParts = {}, {text}, {}
  while more and i < #lines do
    if part ~= "" or #parts == 0 then parts[#parts + 1] = part end
    posixParts[#posixParts + 1] = preserved
    i = i + 1
    local nx = lines[i]
    if sub(nx, 1, 1) == pre then nx = sub(nx, 2) end
    raws[#raws + 1] = nx
    part, more, preserved = continuation(match(lines[i], "^%s*(.*)$"))
  end
  parts[#parts + 1] = part
  posixParts[#posixParts + 1] = part
  return i, concat(parts, " "), concat(raws, "\n"), concat(posixParts, " ")
end
-- NAME OP VALUE -> name, op, value; or nil and the position of a rule's colon
local function assignment(s)
  local p = top(s, ":=") if not p then return nil end
  local name, op, value
  if sub(s, p, p) == "=" then
    local pc = sub(s, p - 1, p - 1)
    if pc == "+" or pc == "?" or pc == "!" then op = pc .. "=" name = sub(s, 1, p - 2) else op = "=" name = sub(s, 1, p - 1) end
    value = sub(s, p + 1)
  elseif sub(s, p, p + 3) == ":::=" then op, name, value = ":::=", sub(s, 1, p - 1), sub(s, p + 4)
  elseif sub(s, p, p + 2) == "::=" then op, name, value = "::=", sub(s, 1, p - 1), sub(s, p + 3)
  elseif sub(s, p, p + 1) == ":=" then op, name, value = ":=", sub(s, 1, p - 1), sub(s, p + 2)
  else return nil, p end
  return trim(name), op, (gsub(value, "^%s+", ""))
end
-- leading override/export/private words -> their flags and the rest
local function modifiers(s)
  local flags = ""
  while true do local w, rest = match(s, "^%s*(%a+)%s+(.*)$")
    -- (a modifier word right before the operator is the variable's name: `export export = 1`)
    if not (w and MOD[w]) or match(rest, "^[:+?!]*=") then return flags, s end
    flags, s = flags .. MOD[w], rest end end
-- `ifeq (a,b)`, `ifeq "a" 'b'` -> the two texts, or nil
local function condargs(arg)
  local inner = match(arg, "^%((.*)%)$")
  if inner then local c = top(inner, ",") if not c then return nil end
    -- (GNU takes off only the blanks before the comma and those after it: `ifeq ( a,a)` is false, `ifeq (a, a )` too)
    return (gsub(sub(inner, 1, c - 1), "%s+$", "")), (gsub(sub(inner, c + 1), "^%s+", "")) end
  local a, b = match(arg, "^\"(.-)\"%s+\"(.-)\"$") if a then return a, b end
  a, b = match(arg, "^'(.-)'%s+'(.-)'$") if a then return a, b end
  a, b = match(arg, "^\"(.-)\"%s+'(.-)'$") if a then return a, b end
  a, b = match(arg, "^'(.-)'%s+\"(.-)\"$") if a then return a, b end
end

-- the arguments of a conditional as Lua text: kind, a, b
local function cond(l0, kind, arg)
  if kind == "ifdef" or kind == "ifndef" then
    -- (one variable name; words with no reference in them are a mistake GNU stops at)
    if find(arg, "%s") and not find(arg, "$", 1, true) then fail(l0, "invalid syntax in conditional") end
    return q(kind) .. ", " .. q(arg) end
  local a, b = condargs(arg) if not a then fail(l0, "invalid syntax in conditional") end
  return q(kind) .. ", " .. q(a) .. ", " .. q(b) end

-- pre: the recipe prefix in effect (.RECIPEPREFIX, a tab by default)
local function translate(src, pre, check)
  if sub(src, 1, 3) == "\239\187\191" then src = sub(src, 4) end
  pre = pre or "\t"
  -- Files made entirely of literal single-colon rules can be read as data. Validate the
  -- grammar before selecting this reader: assignments, references, directives, recipes,
  -- patterns, escaped file names and static/double-colon rules use the full compiler.
  if not find(src, "$", 1, true) and not find(src, "#", 1, true) and not find(src, ";", 1, true)
    and not find(src, "=", 1, true) and not find(src, "%", 1, true) then
    local raw = find(src, "\r", 1, true) and gsub(src, "\r\n", "\n") or src
    if sub(raw, -1) ~= "\n" then raw = raw .. "\n" end
    local folded = gsub(raw, "\\\n", " ")
    if not find(raw, "\r", 1, true) and sub(raw, -2) ~= "\\\n" and not find(folded, "\\", 1, true)
      and sub(raw, 1, 1) ~= pre and not find(raw, "\n" .. pre, 1, true)
      and gsub("\n" .. folded, "\n *[^%s:]+:[^:\n]*", "") == "\n" then
      local eq = ""
      while find(raw, "]" .. eq .. "]", 1, true) do eq = eq .. "=" end
      return "__m.literal([" .. eq .. "[\n" .. raw .. "]" .. eq .. "]); __m.main()"
    end
  end
  -- out[line] = Lua text of that line
  local out = {}
  -- (a CR before the newline goes, as GNU make reads lines: a makefile with CRLF endings runs `echo`, not `echo\r`)
  local lines = {} for l in (src:gsub("\n$", "") .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = (gsub(l, "\r$", "")) end
  -- A continuation ending at EOF still folds its newline.
  if sub(src, -1) == "\n" and #(match(lines[#lines], "(\\+)$") or "") % 2 == 1 then
    lines[#lines + 1] = ""
  end
  local i, depth, inrule = 1, 0, false
  -- elsed[depth]: that conditional has had its plain else (a second one is GNU's error)
  local elsed = {}
  local function emit(l, s) out[l] = (out[l] and out[l] .. " " or "") .. s end
  -- a line that is not a recipe line -> Lua text (or nil for nothing); l0 its line; raw: the line with its
  -- continuations joined as a recipe's are, for a recipe after `;`
  local function plain(l0, text, raw)
    local body = text
    -- a rule's recipe after `;` keeps its comment characters
    local semi, hash = top(body, ";"), top(body, "#")
    local recipe
    if semi and (not hash or semi < hash) then
      local head = sub(body, 1, semi - 1)
      local _, rest = modifiers(head)
      local c = not assignment(rest) and select(2, assignment(rest))
      -- `t: V += a;b` sets a target variable to text with `;` in it: no recipe
      local tv = c and assignment(select(2, modifiers(sub(rest, c + (sub(rest, c + 1, c + 1) == ":" and 2 or 1)))))
      if c and not tv then recipe = sub(body, semi + 1) body = head
        -- the recipe keeps its `\` line ends for the shell: the same `;` in the raw line starts it
        if raw then local n = select(2, gsub(sub(text, 1, semi), ";", "")) local p = 0
          for _ = 1, n do p = find(raw, ";", p + 1, true) end recipe = sub(raw, p + 1) end end
    end
    body = nocomment(body)
    local w = match(body, "^%s*(%S+)")
    if not w then return nil end
    if w == "include" or w == "-include" or w == "sinclude" then inrule = false
      return "__m.include(" .. l0 .. ", " .. q(match(body, "^%s*%S+%s*(.-)%s*$")) .. ", " .. tostring(w ~= "include") .. ")" end
    if w == "vpath" then inrule = false return "__m.vpath(" .. l0 .. ", " .. q(match(body, "^%s*%S+%s*(.-)%s*$")) .. ")" end
    if w == "load" or w == "-load" then return "__m.unsupported(" .. l0 .. ", \"'load' (dynamic objects)\", 'load')" end
    if w == "endef" then return "__m.err(" .. l0 .. ", " .. q("extraneous 'endef'") .. ")" end
    local flags, rest = modifiers(body)
    local w2 = match(rest, "^%s*(%S+)")
    if w2 == "undefine" and not assignment(rest) then
      inrule = false
      return "__m.undefine(" .. l0 .. ", " .. q(match(rest, "^%s*undefine%s*(.-)%s*$")) .. ", " .. q(flags) .. ")" end

    if w == "export" and match(body, "^%s*export%s*$") then inrule = false return "__m.export(" .. l0 .. ", \"\", true)" end
    if w == "unexport" and match(body, "^%s*unexport%s*$") then inrule = false return "__m.export(" .. l0 .. ", \"\", false)" end
    local name, op, value = assignment(rest)
    if name then inrule = false
      if top(name, " \t") then return "__m.err(" .. l0 .. ", " .. q("missing separator") .. ")" end
      if name == "" then return "__m.err(" .. l0 .. ", " .. q("empty variable name") .. ")" end
      return "__m.set(" .. l0 .. ", " .. q(name) .. ", " .. q(op) .. ", " .. q(value) .. ", " .. q(flags) .. ")" end
    if flags:find("x") and flags == "x" then inrule = false return "__m.export(" .. l0 .. ", " .. q(rest) .. ", true)" end
    if flags == "u" then inrule = false return "__m.export(" .. l0 .. ", " .. q(match(rest, "^%s*(.-)%s*$")) .. ", false)" end
    local colon = select(2, assignment(body))
    -- dialectsh --check (check): a line outside every conditional with no colon and no reference is GNU's "missing
    -- separator" whatever runs before it, so the check tells it; a run tells it when it gets there, as GNU does
    if not colon and depth == 0 then
      if match(body, "^%s*ifn?eq%(") then
        fail(l0, "missing separator (ifeq/ifneq must be followed by whitespace)")
      end
      if not find(body, "$", 1, true) then
        if pre == "\t" and match(body, "^        ") then
          fail(l0, "missing separator (did you mean TAB instead of 8 spaces?)")
        end
        if check then fail(l0, "missing separator") end
      end
    end
    if not colon then return "__m.line(" .. l0 .. ", " .. q(body) .. (recipe and ", " .. q(recipe) or "") .. ")" end
    local targets, dc = sub(body, 1, colon - 1), sub(body, colon + 1, colon + 1) == ":"
    local after = sub(body, colon + (dc and 2 or 1))
    local tflags, trest = modifiers(after)
    local tn, top_, tv = assignment(trest)
    if tn and tn ~= "" and not recipe then inrule = false
      return "__m.tvar(" .. l0 .. ", " .. q(targets) .. ", " .. q(tn) .. ", " .. q(top_) .. ", " .. q(tv) .. ", " .. q(tflags) .. ")" end
    inrule = true
    return "__m.rule(" .. l0 .. ", " .. q(targets) .. ", " .. tostring(dc) .. ", " .. q(after) .. (recipe and ", " .. q(recipe) or "") .. ")"
  end
  while i <= #lines do
    local l0, text = i, lines[i]
    local recipe = sub(text, 1, 1) == pre
    -- a line ending in an odd number of backslashes continues: a recipe keeps `\` and the line end (minus the
    -- next line's tab), other lines join with one space (raw: joined as a recipe, for one after `;`)
    local raw, posixText
    if recipe then
      while #(match(lines[i], "(\\+)$") or "") % 2 == 1 and i < #lines do
        i = i + 1
        local nx = lines[i] if sub(nx, 1, 1) == pre then nx = sub(nx, 2) end
        text = text .. "\n" .. nx
      end
    else
      i, text, raw, posixText = foldedLine(lines, i, pre)
    end
    i = i + 1
    local w = match(text, "^%s*(%S+)")
    local wc = w and (COND[w] or w == "else" or w == "endif")
    if recipe and not (wc and not inrule) then
      if match(sub(text, 2), "^%s*$") then
      elseif inrule then emit(l0, "__m.T(" .. l0 .. ", " .. q(sub(text, 2)) .. ")")
      else local alt = plain(l0, sub(text, 2))
        -- (outside a rule a recipe line may still be an assignment or a directive, but not a rule: GNU's "recipe
        -- commences before first target", whatever came before)
        if alt and (find(alt, "^__m%.rule%(") or find(alt, "^__m%.line%(") or find(alt, "^__m%.tvar%(")) then alt = "__m.err(" .. l0 .. ", " .. q("recipe commences before first target") .. ")" end
        emit(l0, "__m.T(" .. l0 .. ", " .. q(sub(text, 2)) .. (alt and ", function() " .. alt .. " end" or "") .. ")") end
    elseif (w == "define" and not match(text, "^%s*define%s+[:+?!]*=")) or (w and MOD[w] and match(text, "^%s*%a+%s+define%f[%s]")) or match(text, "^%s*override%s+export%s+define%f[%s]") then
      local flags, rest = modifiers(text)
      local header = match(nocomment(rest), "^%s*define%s+(.-)%s*$") or ""
      local name, op, extra = assignment(header)
      if not name then name, op = header, "=" end
      if extra and extra ~= "" then emit(l0, "__m.extra(" .. l0 .. ", 'define')") end
      if not name or name == "" then fail(l0, "empty variable name") end
      local vals, posixVals, nest = {}, {}, 0
      while true do
        if i > #lines then fail(l0, "missing 'endef', unterminated 'define'") end
        local l, original, alt
        -- (only the first word of a line that is no recipe line counts: neither `we define things` nor `override define`)
        local text = sub(lines[i], 1, 1) == pre
        i, l, original, alt = foldedLine(lines, i, pre)
        i = i + 1
        local word = not text and match(l, "^%s*(%S+)")
        if word == "endef" then
          if nest == 0 then
            if trim(nocomment(l)) ~= "endef" then emit(i - 1, "__m.extra(" .. (i - 1) .. ", 'endef')") end
            break
          end
          nest = nest - 1
        elseif word == "define" then nest = nest + 1 end
        vals[#vals + 1] = l
        posixVals[#posixVals + 1] = alt
      end
      inrule = false
      local body, alt = q(concat(vals, "\n")), q(concat(posixVals, "\n"))
      if body ~= alt then body = "(__m.posix() and " .. alt .. " or " .. body .. ")" end
      emit(l0, "__m.set(" .. l0 .. ", " .. q(name) .. ", " .. q(op) .. ", " .. body .. ", " .. q(flags .. "d") .. ")")
    elseif wc then
      local body = nocomment(text)
      if COND[w] then depth = depth + 1 elsed[depth] = false emit(l0, "__m.cond(" .. l0 .. ", " .. cond(l0, w, match(body, "^%s*%S+%s*(.-)%s*$")) .. ")")
      elseif w == "else" then if depth == 0 then fail(l0, "extraneous 'else'") end
        if elsed[depth] then fail(l0, "only one 'else' per conditional") end
        local rest = match(body, "^%s*else%s+(%S.-)%s*$")
        if rest then local w2, arg = match(rest, "^(%S+)%s*(.-)$") if not COND[w2] then fail(l0, "extraneous text after 'else' directive") end
          emit(l0, "__m.elsecond(" .. l0 .. ", " .. cond(l0, w2, arg) .. ")")
        else elsed[depth] = true emit(l0, "__m.elsecond(" .. l0 .. ")") end
      else if depth == 0 then fail(l0, "extraneous 'endif'") end depth = depth - 1 emit(l0, "__m.endif(" .. l0 .. ")") end
    else
      -- .POSIX can be conditional or come from an include, so choose
      -- between the two whitespace rules only when executing the line.
      local code = plain(l0, text, raw)
      if posixText and posixText ~= text then
        local alt = plain(l0, posixText, raw)
        if alt ~= code then
          code = "if __m.posix() then " .. (alt or "") .. " else " .. (code or "") .. " end"
        end
      end
      if code then emit(l0, code) end
      -- .RECIPEPREFIX = X: lines after it that start with X are recipe lines; it must be known while reading
      local rp = match(nocomment(text), "^%s*%.RECIPEPREFIX%s*:?:?=%s*(.-)%s*$")
      if rp then
        if find(rp, "$", 1, true) then emit(l0, "__m.unsupported(" .. l0 .. ", '.RECIPEPREFIX set from a reference', 'RECIPEPREFIX')")
        else pre = rp == "" and "\t" or sub(rp, 1, 1) end end end
  end
  if depth > 0 then fail(#lines + 1, "missing 'endif'") end
  local last = #lines
  emit(last > 0 and last or 1, "__m.main()")
  local o = {} for l = 1, math.max(last, 1) do o[l] = out[l] or "" end
  return concat(o, "\n")
end
function fe.units(src, o) local done return function() if done then return nil end done = true return translate(src, o and o.prefix, o and o.check) end end
-- GNU form: FILE:LINE: *** MESSAGE.  Stop.
function fe.message(e) return (e.name and e.name .. ":" or "") .. (e.line and e.line .. ": " or "") .. "*** " .. tostring(e.m or e.msg) .. ".  Stop.\n" end
return fe
