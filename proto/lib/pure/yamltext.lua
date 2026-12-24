-- SPDX-License-Identifier: MIT
-- YAML text <-> values for any value model: the common subset that nu (lib/rt/yaml.lua) and dsh (parseYaml, toYaml) read
-- and write. Our own code. MIT
-- Read: block maps and sequences, flow [ ] and { }, plain, quoted and block (| >) scalars, comments, several documents,
-- anchors (&a), aliases (*a) and merge keys (<<). Scalars resolve as YAML 1.2's core schema; quoted scalars may span
-- lines. Tags, directives, complex keys (?) and anchors inside flow collections fail loudly (B.unsup). Linear in the
-- input: no pattern here backtracks over a line, and lines that continue a node are scanned once.
-- Y.parseall(src, B) -> an array of documents (n = count), had comments (Boolean). The builder B:
--   list() -> l, push(l, v), len(l), at(l, i), map() -> m, put(m, k, v), has(m, k), ismap(x), islist(x), each(m) -> keys, get(m, k),
--   null (a value), key(v, raw) -> a map key from a scalar key (raw: its text when plain), alias(v) -> the value an alias
--   gives (nu: the same node; dsh: a copy under a budget), num(text, x) -> a number (x: Lua's reading), bad(m, line),
--   unsup(what, line); span(v, s, e, style) (optional: the span mode of the *Set edits) -> what a one-line scalar becomes.
-- Y.write(v, A) -> text; A: kind(v) -> "map" | "list" | "string" | "scalar", keys(m), get(m, k), len(l), at(l, i),
--   scalar(v) -> text of a non-string scalar, y11 (quote what YAML 1.1 reads as another kind too), fail(m), max (the
--   longest text, optional), keytext(k) -> formatted key (optional, defaults to a string key)
--   strict (safe scalar emission), padblank (indent empty block-scalar lines too); both optional.
local concat, find, sub, match, byte = table.concat, string.find, string.sub, string.match, string.byte
local Y = {}
local MAXDEPTH = 512

-- the end of t without trailing blanks (no backtracking pattern)
local function rtrim(t)
  local e = #t
  while e > 0 do local c = byte(t, e) if c == 32 or (c >= 9 and c <= 13) then e = e - 1 else break end end
  return e == #t and t or sub(t, 1, e) end
Y.rtrim = rtrim
-- the first ':' followed by a blank or the end, at or after p (nil if none)
local function colon(t, p)
  p = p or 1
  while true do local q = find(t, ":", p, true) if not q then return nil end
    local c = byte(t, q + 1) if c == nil or c == 32 or (c >= 9 and c <= 13) then return q end p = q + 1 end end
Y.colon = colon

-- digits in base b: an integer, or nil past Lua's integers (tonumber(s, 16) would wrap around)
-- a decimal read part by part (sign, digits, '.', digits, an exponent with digits): -> the integer digits, the fraction
-- digits and the exponent (nil without one), or nil. One pattern with two optional digit runs would try every way to
-- share a long run of digits between them (quadratic time on "000…0X")
local function decparts(t)
  local i = #match(t, "^[-+]?") + 1
  local ip = match(t, "^%d*", i) i = i + #ip
  if sub(t, i, i) == "." then i = i + 1 end
  local fr = match(t, "^%d*", i) i = i + #fr
  local ex if find(t, "^[eE]", i) then ex = match(t, "^[-+]?%d+", i + 1) if not ex then return nil end i = i + 1 + #ex end
  if i ~= #t + 1 then return nil end
  return ip, fr, ex end
local function radix(d, b)
  local n = 0
  for c in d:gmatch(".") do local v = tonumber(c, b) if n > (math.maxinteger - v) // b then return nil end n = n * b + v end
  return n end
-- a plain scalar's value (core schema)
-- curbad: the current document's error (with its line), for B.lead0
local curbad, curln
local function resolve(s, B, iskey)
  if s == "" or s == "~" or s == "null" or s == "Null" or s == "NULL" then return B.null end
  if s == "true" or s == "True" or s == "TRUE" then return true end
  if s == "false" or s == "False" or s == "FALSE" then return false end
  if B.lead0 and not iskey and find(s, "^[-+]?0%d") and tonumber(s) and curbad then local ok, v = B.lead0(s) if not ok then curbad(v) end return v end
  if find(s, "^[-+]?%d+$") then local n = tonumber(s) if math.type(n) == "integer" then return B.num(s, n) end return B.num(s, n + 0.0, true) end
  if find(s, "^0x%x+$") or find(s, "^0o[0-7]+$") then local b = sub(s, 2, 2) == "x" and 16 or 8 local n = radix(sub(s, 3), b)
    -- past 64 bits: maxinteger, with the third argument saying the integer did not fit (B.num refuses it, naming
    -- the text)
    return B.num(s, n or math.maxinteger, n == nil) end
  local dip, dfr, dex = decparts(s)
  if find(s, "^[-+]?%.%d+$") or find(s, "^[-+]?%d+%.%d*$") or (dex and dip .. dfr ~= "") then
    local x = tonumber(s) if x then return B.num(s, x + 0.0) end end
  local sg, w = match(s, "^([-+]?)%.(%a+)$")
  if w == "inf" or w == "Inf" or w == "INF" then return sg == "-" and -math.huge or math.huge end
  if s == ".nan" or s == ".NaN" or s == ".NAN" then return 0.0 / 0.0 end
  return s
end
Y.resolve = resolve

-- the double-quoted escapes
local DQ = {n = "\n", t = "\t", r = "\r", ["0"] = "\0", a = "\a", b = "\b", e = "\27", f = "\f", v = "\v", ['"'] = '"', ["\\"] = "\\", ["/"] = "/",
    [" "] = " ", ["\t"] = "\t", N = "\u{85}", _ = "\u{a0}"}

-- A hexadecimal escape at p. Only adjacent \u escapes form a UTF-16 pair; every other
-- escape must name a Unicode scalar itself. Shared by flow and multiline quoted scalars.
local function hexescape(s, p, bad)
  local e = sub(s, p + 1, p + 1)
  local len = e == "x" and 2 or e == "u" and 4 or 8
  local h = sub(s, p + 2, p + 1 + len)
  if #h ~= len or not find(h, "^%x+$") then bad("bad escape") end
  local cp = tonumber(h, 16)
  p = p + 2 + len
  if e == "u" and cp >= 0xD800 and cp <= 0xDBFF then
    local low = sub(s, p, p + 5):match("^\\u(%x%x%x%x)$")
    low = low and tonumber(low, 16)
    if not low or low < 0xDC00 or low > 0xDFFF then bad("high surrogate without following low surrogate") end
    cp = 0x10000 + (cp - 0xD800) * 0x400 + low - 0xDC00
    p = p + 6
  end
  if cp > 0x10FFFF or cp >= 0xD800 and cp <= 0xDFFF then bad("escape is not a Unicode scalar value") end
  return utf8.char(cp), p
end

-- does the line tx (its comment removed), indented enough, go on with a plain scalar? Not a list item or a key (no '#'
-- before its first ": ")
local function continues(tx)
  if tx == "" or find(tx, "^%- ") or byte(tx, #tx) == 58 then return false end
  local q = colon(tx, 2)
  return not (q and q < #tx and not find(sub(tx, 1, 1), "[\"'%[{#]") and not find(sub(tx, 2, q), "#", 1, true))
end
-- the line t (indented by ind) ends in a plain scalar: lines indented deeper than what this gives may go on with it. nil:
-- it ends in none
local function plainbase(t, ind)
  local off, base = 1, ind - 1
  while true do
    local after = match(t, "^%-%s+()", off)
    if not after then break end
    base, off = ind + off - 1, after
  end
  local key = colon(t, off)
  if key then
    base = ind + off - 1
    off = match(t, "^%s*()", key + 1)
  end
  off = match(t, "^&%S+%s*()", off) or off
  -- (- - with nothing after it: the last item is on the lines below)
  if off > #t or not key and sub(t, off) == "-" or find(t, "^%*", off) then return nil end
  return base
end

function Y.parseall(src, B)
  -- lines: {ind, text (comment removed, right-trimmed), raw, n}
  local L = {}
  local n = 0
  local docs, cur = {}, nil
  local comments = false
  local span = B.span
  local function unsup(what) B.unsup(what, n) end
  -- what goes on from one line to the next: a flow collection (how many are open, and whether a plain scalar is, in
  -- it), the quote of a quoted scalar, a plain scalar (plainbase), a block scalar's indentation
  local flowDepth, flowplain = 0, false
  local quote, plainind
  local blockBase, blockInd
  local function newdoc()
    flowDepth, flowplain = 0, false
    quote, plainind = nil, nil
    blockBase, blockInd = nil, nil
  end
  -- the start of the comment of a line that a plain scalar goes on in
  local function hash(t)
    local i = find(t, "#", 1, true)
    while i and i > 1 and not find(sub(t, i - 1, i - 1), "%s") do i = find(t, "#", i + 1, true) end
    return i
  end
  -- -> the line without its comment, whether it is the content of a scalar or flow collection from the lines before
  local function stripcomment(t, ind)
    -- Block scalar contents are literal, including brackets, quotes and comment markers.
    if blockBase then
      if not find(t, "%S") then return t end
      if not blockInd and ind > blockBase then blockInd = ind end
      if blockInd and ind >= blockInd then return t, true end
      blockBase, blockInd = nil, nil end
    if plainind then
      local at = ind > plainind and hash(t)
      local text = at and sub(t, 1, at - 1) or t
      if ind > plainind and continues(rtrim(text)) then
        if at then comments = true end
        return text
      end
      plainind = nil
    end
    local inside = quote ~= nil or flowDepth > 0
    if not inside and not find(t, "[#%[{|>\"']") then
      plainind = plainbase(t, ind)
      return t
    end
    local q, i, plain = quote, 1, flowDepth > 0 and flowplain
    local function ended(text)
      quote, flowplain = q, plain
      if plain and not q and flowDepth == 0 and not blockBase then plainind = plainbase(rtrim(text), ind) end
      return text, inside
    end
    while i <= #t do local c = sub(t, i, i)
      if q then if c == q then if q == "'" and sub(t, i + 1, i + 1) == "'" then i = i + 1 else q = nil end elseif c == "\\" and q == '"' then i = i + 1 end
      elseif c == "#" and (i == 1 or find(sub(t, i - 1, i - 1), "%s")) then
        comments = true
        return ended(sub(t, 1, i - 1))
      -- Blanks inside a plain scalar do not start a quoted scalar.
      elseif not plain and (c == '"' or c == "'") then q = c
      elseif (flowDepth > 0 or not plain) and (c == "[" or c == "{") then
        flowDepth = flowDepth + 1
        plain = false
      elseif flowDepth > 0 and (c == "]" or c == "}") then flowDepth = flowDepth - 1 plain = false
      elseif flowDepth > 0 and c == "," then plain = false
      elseif c == ":" and (not plain or i == #t or find(sub(t, i + 1, i + 1), "%s")) then plain = false
      elseif not plain and c == "&" then i = find(t, "%s", i) or #t
      elseif not plain and c == "-" and find(sub(t, i + 1, i + 1), "%s") then i = i + 1
      elseif not plain and flowDepth == 0 and (c == "|" or c == ">") then
        local off, seqbase = 1, nil
        while true do
          local after = match(t, "^%-%s+()", off)
          if not after then break end
          seqbase, off = ind + off - 1, after
        end
        blockBase = ind + off - 1
        -- A block scalar used directly as an item is indented from the dash, as in block().
        if seqbase and not colon(sub(t, off, i - 1)) then blockBase = seqbase end
        local explicit = match(sub(t, i + 1), "^[+-]?([1-9])")
        blockInd = explicit and blockBase + tonumber(explicit) or nil
        plain = true
      elseif not plain and not find(c, "%s") then plain = true end
      i = i + 1 end
    return ended(t) end
  -- the byte offset of each line in the text as given (span mode: CR LF and a BOM are taken out below)
  local offs
  if span then offs = {} local p = sub(src, 1, 3) == "\239\187\191" and 4 or 1 local k = 0
    while p <= #src + 1 do k = k + 1 offs[k] = p local e = find(src, "\n", p, true) if not e then break end p = e + 1 end end
  src = src:gsub("\r\n", "\n")
  if sub(src, 1, 3) == "\239\187\191" then src = sub(src, 4) end
  for raw in (src .. (sub(src, -1) == "\n" and "" or "\n")):gmatch("([^\n]*)\n") do n = n + 1
    if find(raw, "^%%") then unsup("directives (%)") end
    if find(raw, "^%-%-%-%s") or raw == "---" or find(raw, "^%.%.%.%s*$") then
      if cur and (cur.content or cur.started) then docs[#docs + 1] = cur end
      cur = {started = true}
      newdoc()
      local rest = match(raw, "^%-%-%-%s+(.*)$")
      local t = rest and rtrim((stripcomment(rest, 4)))
      if t and t ~= "" then cur[#cur + 1] = {ind = 4, text = t, raw = "    " .. rest, n = n, doc = true} end
      if find(raw, "^%.%.%.") then cur = nil end
    else
      cur = cur or {}
      local ind = #match(raw, "^ *")
      local t, inside = stripcomment(sub(raw, ind + 1), ind)
      t = rtrim(t)
      if t ~= "" then cur.content = true end
      -- (what goes on with a scalar or a flow collection may begin with a tab)
      if t ~= "" and not inside then
        if byte(t) == 9 then unsup("tabs for indentation") end
        if find(t, "^%-\t") then unsup("a tab after '-' (write a space)") end
      end
      cur[#cur + 1] = {ind = ind, text = t, raw = raw, n = n, cm = rtrim(sub(raw, ind + 1)) ~= t} end
  end
  if cur and (cur.content or cur.started) then docs[#docs + 1] = cur end
  -- the last line has no line end of its own (a block scalar that ends there gets none)
  if sub(src, -1) ~= "\n" and cur and cur[#cur] and cur[#cur].n == n then cur[#cur].noeol = true end

  local function parsedoc(lines)
    local i = 1
    local depth = 0
    local function bad(m) B.bad(m, lines[i] and lines[i].n or n) end
    curln = nil curbad = function(m) if curln then B.bad(m, curln) end bad(m) end
    local function deeper() depth = depth + 1 if depth > MAXDEPTH then bad("nesting deeper than " .. MAXDEPTH) end end
    local function skip() while lines[i] and lines[i].text == "" do i = i + 1 end end
    local block, scalar, multiquoted
    -- &name: the nodes named so far in this document (*name gives the node again: B.alias)
    local anchors = {}
    local function alias(name)
      local a = anchors[name] if a == nil then bad("unknown anchor " .. tostring(name)) end
      return B.alias(a[1], name, a[2]) end
    -- a map r with merge keys (<<: *a or a list of aliases): their entries come in where the map has none of its own
    -- as serde_yaml (nu): merged entries first, later sources first, an earlier source overriding in place; then the map's own keys
    local function merged(r, merges)
      if #merges == 0 then return r end
      local out = B.map()
      for mi = #merges, 1, -1 do
        local m = merges[mi]
        local srcs = B.islist(m) and m or nil
        local cnt = srcs and B.len(m) or 1
        for si = cnt, 1, -1 do
          local s = srcs and B.at(m, si) or m
          if not B.ismap(s) then bad("a merge key (<<) takes a mapping or a list of them") end
          for _, k2 in ipairs(B.each(s)) do B.put(out, k2, B.get(s, k2)) end end end
      for _, k2 in ipairs(B.each(r)) do B.put(out, k2, B.get(r, k2)) end
      return out end

    -- flow collections, possibly over several lines; the lines are scanned once
    -- col (span mode): where text starts on its line (0-based); the scalars inside get spans, quoted or plain
    local function flow(text, col)
      local parts, depth_, q, k = {text}, 0, nil, 1
      local plain = false
      local pmap = span and col and not lines[i].doc and {{1, offs[lines[i].n] + col, lines[i].cm}} or nil
      local function scan(s)
        k = 1
        while k <= #s do local c = sub(s, k, k)
          if q then if c == q then if q == "'" and sub(s, k + 1, k + 1) == "'" then k = k + 1 else q = nil end elseif c == "\\" and q == '"' then k = k + 1 end
          -- Quotes inside a plain scalar are data, even after a space. Match the separators in plain() below.
          elseif not plain and (c == '"' or c == "'") then q = c
          elseif c == "[" or c == "{" then depth_ = depth_ + 1 plain = false
          elseif c == "]" or c == "}" then depth_ = depth_ - 1 plain = false
          elseif c == "," or c == ":" and (not plain or k == #s or find(sub(s, k + 1, k + 1), "%s")) then plain = false
          elseif not plain and not find(c, "%s") then plain = true end
          k = k + 1 end
        return depth_ <= 0 end
      local done = scan(text)
      local at = #text + 2
      while not done do i = i + 1 if not lines[i] then bad("unclosed flow collection") end parts[#parts + 1] = lines[i].text
        if pmap then pmap[#pmap + 1] = {at, offs[lines[i].n] + lines[i].ind, lines[i].cm} at = at + #lines[i].text + 1 end
        done = scan(lines[i].text) end
      -- the lines stay separated by "\n" so the scalars can fold them (a break is a space, an empty line a newline)
      local s, p = concat(parts, "\n"), 1
      -- (a loop over the breaks, not one gsub: a pattern that starts with [ \t]* goes over a long run of blanks once
      -- for each of them)
      local function fold(x)
        if not find(x, "\n", 1, true) then return x end
        local o, p = {}, 1
        while true do
          local a = find(x, "\n", p, true)
          if not a then o[#o + 1] = sub(x, p) break end
          local e = a - 1 while e >= p and (byte(x, e) == 32 or byte(x, e) == 9) do e = e - 1 end
          local q = match(x, "^[ \t\n]*()", a + 1) local n = select(2, sub(x, a, q - 1):gsub("\n", ""))
          o[#o + 1] = sub(x, p, e) o[#o + 1] = n == 1 and " " or string.rep("\n", n - 1) p = q end
        return concat(o) end
      -- a position in s -> its byte offset in the text given
      local function absof(x) local r = pmap[1] for _, m in ipairs(pmap) do if m[1] <= x then r = m end end return r[2] + x - r[1] end
      -- a scalar in a value position: with its span (s0..s1 in s), so yamlSet can rewrite it
      local function wrap(v, s0, s1, style)
        if pmap and s0 then
          -- a scalar over several lines: a comment dropped from one of its lines (not the last) would be lost with the edit, so leave it unspanned (refused)
          local first, last = 1, 1
          for k2, m in ipairs(pmap) do if m[1] <= s0 then first = k2 end if m[1] <= s1 then last = k2 end end
          for k2 = first, last - 1 do if pmap[k2][3] then return v end end
          return span(v, absof(s0), absof(s1), style, true) end
        return v end
      local function ws() p = match(s, "^%s*()", p) end
      local value
      local function quoted()
        local c = sub(s, p, p)
        if c == "'" then local o = {} p = p + 1
          while true do local e = find(s, "'", p, true) if not e then bad("unclosed quote") end o[#o + 1] = fold(sub(s, p, e - 1)) p = e + 1
            if sub(s, p, p) == "'" then o[#o + 1] = "'" p = p + 1 else break end end
          return concat(o) end
        local o = {} p = p + 1
        while true do
          local a, z = find(s, '^[^"\\]+', p) if a then o[#o + 1] = fold(sub(s, a, z)) p = z + 1 end
          local d = sub(s, p, p)
          if d == "" then bad("unclosed quote") end
          if d == '"' then p = p + 1 break end
          local e = sub(s, p + 1, p + 1)
          if DQ[e] then o[#o + 1] = DQ[e] p = p + 2
          elseif e == "\n" then p = match(s, "^[ \t]*()", p + 2)
          elseif e == "x" or e == "u" or e == "U" then
            local ch ch, p = hexescape(s, p, bad) o[#o + 1] = ch
          else bad("bad escape \\" .. e) end end
        return concat(o) end
      local function plain()
        local st = p
        while p <= #s do local c = sub(s, p, p)
          if c == "," or c == "]" or c == "}" or c == "[" or c == "{" then break end
          if c == ":" and find(sub(s, p + 1, p + 1), "^[%s,%]}]?$") then break end
          if c == "#" and find(sub(s, p - 1, p - 1), "%s") then break end
          p = p + 1 end
        local raw = rtrim(sub(s, st, p - 1))
        return fold(raw), st + #raw - 1 end
      -- item() -> value, quoted, plain text, and for a scalar its start, end and style (for wrap)
      local function item()
        ws() local c = sub(s, p, p)
        if c == "[" or c == "{" then return value() end
        if c == "*" then local name = match(s, "^%*([^%s,%]}]+)", p)
          if not name or anchors[name] == nil then bad("unknown anchor " .. tostring(name)) end
          p = p + 1 + #name return alias(name) end
        if c == "&" or c == "!" then unsup(c == "!" and "tags" or "anchors in flow collections") end
        if c == "?" and find(sub(s, p + 1, p + 1), "%s") then unsup("complex keys (?)") end
        if c == '"' or c == "'" then local s0 = p local v = quoted() return v, true, nil, s0, p - 1, c end
        local s0 = p local t, pe = plain() if t == "" then return resolve(t, B), false, t end return resolve(t, B), false, t, s0, pe, "plain" end
      function value()
        ws() local c = sub(s, p, p)
        if c == "[" then p = p + 1 local l = B.list() deeper()
          while true do ws()
            if sub(s, p, p) == "]" then p = p + 1 break end
            local v, vq, vr, s0, s1, sty = item() ws()
            if sub(s, p, p) == ":" then p = p + 1 local r = B.map() local k = B.key(v, not vq and vr or nil, vq)
              ws() local x = B.null if not find(sub(s, p, p), "[,%]]") then local y, _, _, s0, s1, sty = item() x = wrap(y, s0, s1, sty) end
              B.put(r, k, x) v = r ws()
            else v = wrap(v, s0, s1, sty) end
            B.push(l, v)
            if sub(s, p, p) == "," then p = p + 1 elseif sub(s, p, p) ~= "]" then bad("expected , or ]") end end
          depth = depth - 1
          return l
        elseif c == "{" then p = p + 1 local r, merges = B.map(), {} deeper()
          while true do ws()
            if sub(s, p, p) == "}" then p = p + 1 break end
            local k, kq, kr = item() ws() local v = B.null
            if sub(s, p, p) == ":" then
              p = p + 1 ws()
              if not find(sub(s, p, p), "[,}]") then
                local x, _, _, s0, s1, sty = item() v = wrap(x, s0, s1, sty)
              end
            end
            -- a plain << is a merge key; a quoted "<<" is a key like any other
            if k == "<<" and not kq then merges[#merges + 1] = v
            else local kk = B.key(k, not kq and kr or nil, kq) if B.has(r, kk) then bad("duplicate key " .. tostring(kk)) end B.put(r, kk, v) end
            ws()
            if sub(s, p, p) == "," then p = p + 1 elseif sub(s, p, p) ~= "}" then bad("expected , or }") end end
          depth = depth - 1
          return merged(r, merges) end
        return (item()) end
      local v = value() ws()
      if p <= #s then bad("trailing characters after a flow collection") end
      i = i + 1
      return v end

    -- a block scalar: header (| or > with chomping and indentation), lines indented more than ind
    local function blockscalar(head, ind)
      local style, rest = sub(head, 1, 1), sub(head, 2)
      local chomp, explicit = "clip", nil
      for c in rest:gmatch(".") do
        if c == "-" then
          chomp = "strip"
        elseif c == "+" then
          chomp = "keep"
        elseif find(c, "%d") then
          explicit = tonumber(c)
        else
          bad("bad block scalar header")
        end
      end
      i = i + 1
      -- an indentation indicator counts from column 0 at the root (libyaml reads |2 there as two spaces)
      local bi = explicit and math.max(ind, 0) + explicit or nil
      local out = {}
      while lines[i] do local raw = lines[i].raw
        if find(raw, "^ *$") then out[#out + 1] = (bi and #raw > bi) and sub(raw, bi + 1) or "" i = i + 1
        else local li = #match(raw, "^ *")
          if not bi then if li <= ind then break end bi = li end
          if li < bi then break end
          out[#out + 1] = sub(raw, bi + 1) i = i + 1 end end
      -- trailing empty lines: chomping
      local body = #out
      while body > 0 and out[body] == "" do body = body - 1 end
      local text
      if style == "|" then text = concat(out, "\n", 1, body)
      else local o, prev, empty = {}, nil, 0
        -- between two lines: one space, or a newline for each empty line; next to a more indented line the break is kept
        for k = 1, body do local l = out[k]
          if l == "" then empty = empty + 1
          else local more = find(l, "^[ \t]") ~= nil
            if prev == nil then o[#o + 1] = string.rep("\n", empty)
            elseif not more and not prev then o[#o + 1] = empty == 0 and " " or string.rep("\n", empty)
            else o[#o + 1] = string.rep("\n", empty + 1) end
            o[#o + 1] = l prev = more empty = 0 end end
        text = concat(o) end
      if body == 0 then text = "" end
      -- the last line of the text with no line end: its text gets none (yaml-test-suite L24T/01: a line of blanks still does)
      local eof = (lines[i - 1].noeol and lines[i - 1].text ~= "") and 1 or 0
      if chomp == "clip" and body > 0 and not (eof == 1 and body == #out) then text = text .. "\n"
      elseif chomp == "keep" then text = text .. string.rep("\n", #out - body + (body > 0 and 1 or 0) - eof) end
      return text end

    -- where the quoted scalar that opens s (quote q) closes, or nil
    local function qend(s, q, k)
      k = k or 2
      while k <= #s do local ch = sub(s, k, k)
        if q == '"' and ch == "\\" then k = k + 2
        elseif ch == q then if q == "'" and sub(s, k + 1, k + 1) == "'" then k = k + 2 else return k end
        else k = k + 1 end end
      return nil, k end
    -- a quoted scalar over several lines: a line break folds to a space, each empty line is a newline, leading and
    -- trailing blanks of the lines go; in double quotes a backslash at the end of a line joins without a space.
    -- Each line is scanned once for the closing quote (a scan stops where it ran out: an escape may straddle lines).
    function multiquoted(t, q)
      local parts, size = {t}, #t
      local e = qend(t, q)
      while not e do i = i + 1
        if not lines[i] then bad("unclosed quote") end
        local raw = lines[i].raw
        parts[#parts + 1] = "\n" parts[#parts + 1] = raw
        local x = qend(raw, q, 1) if x then e = size + 1 + x end
        size = size + 1 + #raw end
      local s = concat(parts)
      if find(s, "^%s*%S", e + 1) and not find(s, "^%s+#", e + 1) then bad("trailing characters after a quoted scalar") end
      local o, k2, kept = {}, 2, {}
      while k2 < e do local ch = sub(s, k2, k2)
        if ch == "\n" then
          while #o > 0 and not kept[#o] and find(o[#o], "^[ \t]$") do o[#o] = nil end
          local empty = 0
          k2 = k2 + 1
          while true do
            local ws_ = match(s, "^[ \t]*", k2) k2 = k2 + #ws_
            if sub(s, k2, k2) == "\n" then empty = empty + 1 k2 = k2 + 1 else break end end
          if o[#o] == "\0join" then o[#o] = nil
          elseif empty == 0 then o[#o + 1] = " " else o[#o + 1] = string.rep("\n", empty) end
        elseif q == "'" and ch == "'" then o[#o + 1] = "'" k2 = k2 + 2
        elseif q == '"' and ch == "\\" then local x = sub(s, k2 + 1, k2 + 1)
          if x == "\n" then o[#o + 1] = "\0join" k2 = k2 + 1
          elseif DQ[x] then o[#o + 1] = DQ[x] kept[#o] = true k2 = k2 + 2
          elseif x == "x" or x == "u" or x == "U" then
            local ch ch, k2 = hexescape(s, k2, bad) o[#o + 1] = ch
          else bad("bad escape \\" .. x) end
        else o[#o + 1] = ch k2 = k2 + 1 end end
      i = i + 1
      return concat(o) end

    -- the text after an anchor, up to a key: a node has one anchor, and an alias none (it is the other node)
    local function oneanchor(text)
      local c = sub(text, 1, 1)
      if (c == "&" or c == "*") and not colon(text) then
        bad(c == "&" and "a node takes one anchor (&name)" or "an alias (*name) takes no anchor of its own")
      end
    end
    -- the value written after "key:" or "- " on line i (text t), the node's own indentation ind; col: where t starts
    -- on its line (0-based), for the span mode
    function scalar(t, ind, col)
      local c = sub(t, 1, 1)
      local ln = lines[i]
      if c == "&" then
        local name, rest = match(t, "^&(%S+)%s*(.*)$")
        if not name then bad("an anchor needs a name: &name") end
        oneanchor(rest)
        local v
        if rest == "" then i = i + 1 skip()
          if lines[i] and lines[i].ind > ind then
            oneanchor(lines[i].text)
            v = block(lines[i].ind)
          else v = B.null end
        else v = scalar(rest, ind, col and col + #t - #rest) end
        anchors[name] = {v, ln and ln.n}
        return v end
      if c == "*" then
        local name = match(t, "^%*(%S+)$")
        if not name then bad("an alias stands alone") end
        if anchors[name] == nil then bad("unknown anchor " .. name) end
        i = i + 1
        return alias(name) end
      if c == "!" then unsup("tags") end
      if c == "[" or c == "{" then return flow(t, col) end
      if c == "|" or c == ">" then return blockscalar(t, ind) end
      if (c == '"' or c == "'") and not qend(t, c) then return multiquoted(t, c) end
      if c == '"' or c == "'" then
        local s, p = t, 1
        local v
        if c == "'" then local o = {} p = 2
          while true do local e = find(s, "'", p, true) if not e then unsup("multi-line quoted scalars") end o[#o + 1] = sub(s, p, e - 1) p = e + 1
            if sub(s, p, p) == "'" then o[#o + 1] = "'" p = p + 1 else break end end
          if p <= #s then bad("text after the closing quote of a single-quoted scalar; a quote inside one is doubled: 'it''s'") end
          v = concat(o)
        else local saved = i v = flow(t) i = saved end
        i = i + 1
        if span and col and not ln.doc then local e = qend(t, c) v = span(v, offs[ln.n] + col, offs[ln.n] + col + e - 1, c) end
        return v end
      -- plain, possibly continued on more indented lines
      local o = {t} i = i + 1
      while lines[i] and lines[i].text ~= "" and lines[i].ind > ind do
        local tx = lines[i].text
        if not continues(tx) then break end
        o[#o + 1] = tx i = i + 1 end
      local v = concat(o, " ") if colon(v) then i = i - 1 bad("mapping values are not allowed in this context") end
      curln = ln and ln.n local r = resolve(v, B) curln = nil
      if span and col and #o == 1 and not ln.doc then r = span(r, offs[ln.n] + col, offs[ln.n] + col + #t - 1, "plain") end
      return r end

    -- a key at the start of text: key, rest after ": " (or nil when the text is not a key)
    local function key(t)
      local c = sub(t, 1, 1)
      if c == "?" and find(t, "^%?%s") then unsup("complex keys (?)") end
      if c == '"' or c == "'" then
        local e
        if c == "'" then
          e = 2
          while true do
            local x = find(t, "'", e, true)
            if not x then
              return nil
            end
            if sub(t, x + 1, x + 1) == "'" then
              e = x + 2
            else
              e = x
              break
            end
          end
        else e = 2 while true do local x = find(t, '["\\]', e) if not x then return nil end if sub(t, x, x) == "\\" then e = x + 2 else e = x break end end end
        local after = sub(t, e + 1)
        local rest = match(after, "^%s*:%s+(.*)$") or (match(after, "^%s*:$") and "")
        if not rest then return nil end
        local k if c == "'" then k = sub(t, 2, e - 1):gsub("''", "'") else local ii = i k = flow(sub(t, 1, e)) i = ii end
        return B.key(k, nil, true), rest end
      if c == "[" or c == "{" then return nil end
      local q = colon(t)
      if q and (c == "&" or c == "*") then unsup(c == "&" and "anchors on keys" or "aliases as keys") end
      if not q then return nil end
      local k, rest = rtrim(sub(t, 1, q - 1)), sub(t, match(t, "^%s*()", q + 1))
      if k == "" then return nil end
      return B.key(resolve(k, B, true), k, false), rest end

    -- a block node whose lines are indented ind or more
    function block(ind)
      skip()
      local ln = lines[i]
      if not ln or ln.ind < ind then return B.null end
      deeper()
      local t, my = ln.text, ln.ind
      if t == "-" or find(t, "^%- ") or find(t, "^%-$") then
        local l = B.list()
        while lines[i] and lines[i].ind == my and (lines[i].text == "-" or find(lines[i].text, "^%- ")) do
          local x = lines[i] local rest = match(x.text, "^%-%s*(.*)$")
          if rest == "" then i = i + 1 B.push(l, block(my + 1))
          else
            -- the item's content starts on this line: it is indented where it begins
            local off = #x.text - #rest
            x.ind, x.text, x.seqn = my + off, rest, my
            B.push(l, block(my + off))
            if lines[i] == x then i = i + 1 end end
          skip() end
        if lines[i] and lines[i].ind > my then bad("bad indentation of a sequence") end
        depth = depth - 1
        return l end
      local k = key(t)
      if k then
        local r = B.map()
        -- merge keys (<<: *a or a list of aliases): their entries come in where the map has none of its own
        local merges = {}
        while lines[i] and lines[i].ind == my do
          local x = lines[i] local kk, rest = key(x.text)
          if not kk then bad("expected a key") end
          if B.has(r, kk) then bad("duplicate key " .. kk) end
          -- key: &name, with the node on the lines below
          local anchor = match(rest, "^&(%S+)$")
          if anchor then rest = "" end
          local v
          if rest == "" then i = i + 1 skip()
            local nx = lines[i]
            if nx and (nx.ind > my or (nx.ind == my and (nx.text == "-" or find(nx.text, "^%- ")))) then
              if anchor then oneanchor(nx.text) end
              v = block(nx.ind)
            else v = B.null
              -- span mode: an empty value is edited by inserting after the ':'
              if span and not anchor and not x.doc then local at = offs[x.n] + x.ind + #x.text v = span(v, at, at - 1, "empty") end end
          else v = scalar(rest, my, x.ind + #x.text - #rest) end
          if anchor then anchors[anchor] = {v, x.n} end
          if kk == "<<" and x.text:match("^<<%s*:") then merges[#merges + 1] = v else B.put(r, kk, v) end
          skip() end
        if lines[i] and lines[i].ind > my then bad("bad indentation of a mapping") end
        depth = depth - 1
        return merged(r, merges) end
      depth = depth - 1
      return scalar(t, ln.seqn or my - 1, ln.ind) end

    skip()
    if not lines[i] then return B.null end
    local v = block(0) skip()
    if lines[i] then bad("unexpected content") end
    return v end

  local out = {n = #docs}
  for k, d in ipairs(docs) do out[k] = parsedoc(d) end
  return out, comments
end

-- writing ------------------------------------------------------------------------------------------
local AMBIG = {["true"] = 1, ["True"] = 1, ["TRUE"] = 1, ["false"] = 1, ["False"] = 1, ["FALSE"] = 1, ["null"] = 1, ["Null"] = 1, ["NULL"] = 1, ["~"] = 1,
  inf = 1, Inf = 1, INF = 1, NaN = 1, nan = 1, ["-inf"] = 1, ["+inf"] = 1}
-- what a YAML 1.1 reader (PyYAML) resolves to another kind: Booleans, sexagesimal numbers, binary and old octal, '=' (value)
local Y11 = {}
for w in ("y Y yes Yes YES n N no No NO on On ON off Off OFF ="):gmatch("%S+") do Y11[w] = 1 end
local function numeric(s, y11)
  if AMBIG[s] then return true end
  local t = s:gsub("_", "")
  if find(t, "^[-+]?%d+$") or find(t, "^0x%x+$") or find(t, "^0o[0-7]+$") then return true end
  local ip, fr, ex = decparts(t)
  if ip and ip .. fr ~= "" then return true end
  if find(s, "^[-+]?%.[iI][nN][fF]$") or find(s, "^%.[nN][aA][nN]$") then return true end
  if y11 then
    if Y11[s] then return true end
    if find(t, "^[-+]?0b[01]+$") or find(t, "^[-+]?0x%x+$") or find(t, "^[-+]?%d[%d:]*$") or find(t, "^[-+]?%d[%d:]*%.%d*$") then return true end
    if ex or find(t, "^[-+]?%.") then return true end
    -- a date or a date-time (timestamp) and a merge key
    if find(s, "^%d%d%d%d%-%d%d?%-%d%d?") or s == "<<" then return true end end
  return false end
Y.numeric = numeric
-- U+FEFF is escaped too: at the start of a stream a reader takes it for a byte order mark
local function dq(s)
  return '"' .. s:gsub('[%c"\\\127]', function(c)
    if c == '"' then
      return '\\"'
    elseif c == "\\" then
      return "\\\\"
    elseif c == "\t" then
      return "\\t"
    elseif c == "\r" then
      return "\\r"
    elseif c == "\n" then
      return "\\n"
  elseif c == "\0" then
    return "\\0"
  elseif c == "\27" then
    return "\\e"
  else
    return string.format("\\x%02X", c:byte())
  end
end):gsub("\239\187\191", "\\uFEFF") .. '"'
end
Y.dq = dq
-- a string as one scalar on a line (no line break in it)
local function flat(s, y11)
  if s == "-" or s == "#" then return "'" .. s .. "'" end
  if s == "" or numeric(s, y11) or find(s, "^%s") or #rtrim(s) < #s or find(s, "[%c\127]") or find(s, "\239\187\191", 1, true) then return dq(s) end
  local c = sub(s, 1, 1)
  if find(c, "[#,%[%]{}&*!|>'\"%%@`]") then return dq(s) end
  if find(c, "[?:%-]") and (#s == 1 or find(sub(s, 2, 2), "%s")) then return dq(s) end
  if colon(s) or find(s, "%s#") or find(s, "^%-%-%-") or find(s, "^%.%.%.") then return dq(s) end
  return s end
Y.flat = flat
-- a multi-line string as a literal block, indented by ind
local function literal(s, ind, strict, padblank)
  local nl = #match(s, "\n*$")
  local head = nl == 0 and "|-" or nl == 1 and "|" or "|+"
  local body = nl > 0 and sub(s, 1, #s - nl) or s
  local pad = string.rep(" ", ind)
  -- a first line starting with a blank needs the indentation stated
  if strict and find(body, "^[ \t]") then head = head:sub(1, 1) .. "2" .. head:sub(2) end
  local o = {head}
  for l in (body .. "\n"):gmatch("([^\n]*)\n") do
    o[#o + 1] = (strict and not padblank and l == "") and "" or pad .. l end
  for _ = 2, nl do o[#o + 1] = (strict and not padblank) and "" or pad end
  return concat(o, "\n") end

-- A.max (optional): the longest text; the size is kept as the lines are made, so a longer one fails before it is built
function Y.write(v, A)
  local o, y11, size, max = {}, A.y11, 0, A.max
  local function put(s) size = size + #s if max and size > max then A.fail("the result would be longer than " .. max .. " bytes") end o[#o + 1] = s end
  local function str(x) return flat(x, y11) end
  local function one(x) local k = A.kind(x)
    if k == "string" then return str(x) end
    if k == "map" then return "{}" end
    if k == "list" then return "[]" end
    return A.scalar(x) end
  local function block(x) local k = A.kind(x) return (k == "map" and #A.keys(x) > 0) or (k == "list" and A.len(x) > 0) end
  -- a multi-line string: a literal block when its lines allow one (no trailing blanks, no control characters)
  local function multi(x)
    return A.kind(x) == "string" and find(x, "\n") and not (A.strict and (find(x, " \n") or find(x, "[\0-\9\11-\31\127]") or find(x, "^\n")))
  end
  local emit
  function emit(x, ind, ctx, depth)
    if depth > MAXDEPTH then A.fail("the value is nested deeper than " .. MAXDEPTH) end
    local k = A.kind(x)
    if k == "map" and #A.keys(x) > 0 then
      for n, key in ipairs(A.keys(x)) do
        local y = A.get(x, key)
        local pre = (n == 1 and ctx == "seq") and "" or string.rep(" ", ind)
        local kt = (A.keytext or str)(key)
        local yk = A.kind(y)
        if yk == "map" and block(y) then put(pre .. kt .. ":\n") emit(y, ind + 2, "map", depth + 1)
        elseif yk == "list" and block(y) then put(pre .. kt .. ":\n") emit(y, A.indentseq and ind + 2 or ind, "map", depth + 1)
        elseif multi(y) then put(pre .. kt .. ": " .. literal(y, ind + 2, A.strict, A.padblank) .. "\n")
        else put(pre .. kt .. ": " .. one(y) .. "\n") end end
      return end
    if k == "list" and A.len(x) > 0 then
      for n = 1, A.len(x) do local y = A.at(x, n)
        local pre = (n == 1 and ctx == "seq") and "" or string.rep(" ", ind)
        if block(y) then put(pre .. "- ") emit(y, ind + 2, "seq", depth + 1)
        elseif multi(y) then put(pre .. "- " .. literal(y, ind + 2, A.strict, A.padblank) .. "\n")
        else put(pre .. "- " .. one(y) .. "\n") end end
      return end
    if multi(x) then put(literal(x, 2, A.strict, A.padblank) .. "\n") return end
    put(one(x) .. "\n") end
  emit(v, 0, "top", 0)
  return concat(o) end

return setmetatable(Y, {__call = function() return Y end})
