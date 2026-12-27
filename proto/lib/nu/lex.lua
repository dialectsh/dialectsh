-- SPDX-License-Identifier: MIT
-- nu/lex.lua: nu's lexer (tokens with byte spans, one line table per file) and its literal rules: numbers, units,
-- dates, binary, ranges, strings and escapes, as nu 0.117 reads them (crates nu-parser lex.rs, parse_literals.rs). MIT
-- Contract: lib/nu/AST.md section 3. Spans are byte offsets from 1, e exclusive. A classifier returns a node, nil
-- when the text is not of its kind (nu's "expected X", so the caller tries the next shape), or raises the literal's
-- error (E.raise).
local E = require "errors"
local L = {}
local byte, sub, find, match, char = string.byte, string.sub, string.find, string.match, string.char
local concat, tointeger = table.concat, math.tointeger
local MAXI, MINI = math.maxinteger, math.mininteger

-- operators: nu's precedence (nu-protocol ast/operator.rs); `=~`/`like` and `!~`/`not-like` are one operator each
L.BINPREC = {
  ["**"]=100, ["*"]=95, ["/"]=95, ["//"]=95, mod=95, ["+"]=90, ["-"]=90, ["bit-shl"]=85, ["bit-shr"]=85,
  ["=~"]=80, ["!~"]=80, like=80, ["not-like"]=80, ["starts-with"]=80, ["not-starts-with"]=80, ["ends-with"]=80,
  ["not-ends-with"]=80, ["<"]=80, ["<="]=80, [">"]=80, [">="]=80, ["=="]=80, ["!="]=80, ["in"]=80, ["not-in"]=80,
  has=80, ["not-has"]=80, ["older-than"]=80, ["newer-than"]=80, ["++"]=80,
  ["bit-and"]=75, ["bit-xor"]=70, ["bit-or"]=60, ["and"]=50, xor=45, ["or"]=40,
}
L.SYMOPS = {"**", "//", "++", "==", "!=", "<=", ">=", "=~", "!~", "*", "/", "+", "-", "<", ">"}
L.WORDOPS = {}
for k in pairs(L.BINPREC) do if match(k, "^%a") then L.WORDOPS[k] = 1 end end
-- words nu refuses as operators (nu::parser::unknown_operator), with its help
L.BADOPS = {["^"]="Use '**' for exponentiation or 'bit-xor' for bitwise XOR.", pow="Use '**' for exponentiation or 'bit-xor' for bitwise XOR.",
  is="Did you mean '=='?", ["==="]="Did you mean '=='?", contains="Did you mean 'has'?", ["%"]="Did you mean 'mod'?",
  ["&"]="Did you mean 'bit-and'?", ["<<"]="Did you mean 'bit-shl'?", [">>"]="Did you mean 'bit-shr'?",
  ["bits-and"]="Did you mean 'bit-and'?", ["bits-xor"]="Did you mean 'bit-xor'?", ["bits-or"]="Did you mean 'bit-or'?",
  ["bits-shl"]="Did you mean 'bit-shl'?", ["bits-shr"]="Did you mean 'bit-shr'?"}
L.ASSIGN = {["="]="", ["+="]="+", ["-="]="-", ["*="]="*", ["/="]="/", ["++="]="++"}

-- units: lower-case names to nanoseconds and bytes (as lib/pure/units.lua); the literal rules below use nu's groups
L.UNITS = {ns=1, us=1000, ms=1000000, sec=1000000000, min=60000000000, hr=3600000000000, day=86400000000000, wk=604800000000000}
L.SIZES = {b=1, kb=1000, mb=1000^2, gb=1000^3, tb=1000^4, pb=1000^5, eb=1000^6, kib=1024, mib=1024^2, gib=1024^3,
  tib=1024^4, pib=1024^5, eib=1024^6}
for k, v in pairs(L.SIZES) do L.SIZES[k] = tointeger(v) end
-- {suffix, conversion factor or nil, base factor of the converted unit}: the first suffix that ends the word wins
local DUR = {{"ns"}, {"us", 1000, 1}, {"\u{b5}s", 1000, 1}, {"\u{3bc}s", 1000, 1}, {"ms", 1000, 1000}, {"sec", 1000, 1000000},
  {"min", 60, 1000000000}, {"hr", 60, 60000000000}, {"day", 1440, 60000000000}, {"wk", 7, 86400000000000}}
local FS = {{"KB", 1000, 1}, {"MB", 1000, 1000}, {"GB", 1000, 1000^2}, {"TB", 1000, 1000^3}, {"PB", 1000, 1000^4},
  {"EB", 1000, 1000^5}, {"KIB", 1024, 1}, {"MIB", 1024, 1024}, {"GIB", 1024, 1024^2}, {"TIB", 1024, 1024^3},
  {"PIB", 1024, 1024^4}, {"EIB", 1024, 1024^5}, {"B"}}
for _, g in ipairs(FS) do if g[3] then g[3] = tointeger(g[3]) end end

-- sources by file id (E.source), and the line table
local function srcof(fid) local s = E.source(fid) if not s then error("lex: unknown file "..tostring(fid), 2) end return s end
local LINES, NL = {}, 0
function L.line(fid, pos)
  local t = LINES[fid]
  local src = srcof(fid)
  if not t or t.src ~= src then
    t = {src=src, 1}
    local p = 1
    while true do local q = find(src, "\n", p, true) if not q then break end t[#t + 1] = q + 1 p = q + 1 end
    LINES[fid] = t NL = NL + 1
    if NL > 64 then for k in pairs(LINES) do if k < fid - 64 then LINES[k] = nil end end NL = 0 end
  end
  local lo, hi = 1, #t
  while lo < hi do local mid = (lo + hi + 1) // 2 if t[mid] <= pos then lo = mid else hi = mid - 1 end end
  local pre = sub(src, t[lo], pos - 1)
  return lo, (utf8.len(pre) or #pre) + 1
end

local function err(code, msg, fid, s, e, help, label) return E.err(code, msg, E.span(fid, s, e), help, label) end
local function lit_error(fid, s, e, problem, entity)
  E.raise("nu::parser::error", "Invalid literal", E.span(fid, s, e), false, problem.." in "..entity)
end

-- the lexer -------------------------------------------------------------------------------------------------
local B = string.byte
local SP, TAB, LF, CR, PIPE, SEMI, HASH = B" ", B"\t", B"\n", B"\r", B"|", B";", B"#"
local DQ, SQ, BT, BSL, DOLLAR, R = B'"', B"'", B"`", B"\\", B"$", B"r"
local LP, RP, LB, RB, LC, RC, LT, GT = B"(", B")", B"[", B"]", B"{", B"}", B"<", B">"
local CLOSER = {[LP]=RP, [LB]=RB, [LC]=RC, [LT]=GT}
local OPENER = {[RP]="(", [RB]="[", [RC]="{", [GT]="<"}
-- ASCII bytes Rust's char::is_whitespace accepts: a `#` after one starts a comment inside a group
local WS = {[9]=1, [10]=1, [11]=1, [12]=1, [13]=1, [32]=1}
local REDIRS = {["o>"]=1, ["out>"]=1, ["e>"]=1, ["err>"]=1, ["o+e>"]=1, ["e+o>"]=1, ["out+err>"]=1, ["err+out>"]=1}
local SRC = {o="o", out="o", e="e", err="e", ["o+e"]="oe", ["e+o"]="oe", ["out+err"]="oe", ["err+out"]="oe"}

local function set(chars) local t = {} for i = 1, #(chars or "") do t[byte(chars, i)] = true end return t end
local function pclass(chars) return (chars or ""):gsub("[%^%]%%%-]", "%%%0") end

-- a raw string from the `r` at i: returns the index after its closer, or nil and an error
local function rawstr(src, i, e, fid)
  local h = i + 1
  while byte(src, h) == HASH and h < e do h = h + 1 end
  local n = h - i - 1
  if byte(src, h) ~= SQ or h >= e then
    return nil, err("nu::parser::parse_mismatch", "Parse mismatch: expected '.", fid, h, h + 1, nil, "expected '")
  end
  local close = "'"..("#"):rep(n)
  local q = find(src, close, h + 1, true)
  if not q or q + #close > e then
    local cl = "'"..("#"):rep(n)
    return nil, err("nu::parser::unclosed_delimiter", nil, fid, i, h + 1, "expected `"..cl.."`", "unclosed")
  end
  return q + #close
end

-- one item from i (nu's lex_item): returns its end and an error or nil. The bracket stack (closers and opener
-- positions) and the stack of an interpolation's subexpression are shared scratch arrays with counts ns and ni
local stack, spos, istack, ipos = {}, {}, {}, {}
local function item(src, i, e, fid, o)
  local start = i
  local ns, ni = 0, 0
  local quote, qpos, qinterp = nil, nil, false
  local incomment, cstart = false, nil
  local prev = nil
  local cmts
  local wsx, special, mode = o.wsx, o.specialx, o.mode
  while i < e do
    local c = byte(src, i)
    if quote then
      if ni > 0 then
        local top = istack[ni]
        if top ~= RP then
          if top == DQ and c == BSL then if i + 1 < e then i = i + 2 prev = c goto next end
          elseif c == top then ni = ni - 1 end
        elseif c == SQ or c == DQ or c == BT then ni = ni + 1 istack[ni] = c ipos[ni] = i
        elseif c == LP then ni = ni + 1 istack[ni] = RP ipos[ni] = i
        elseif c == RP then ni = ni - 1 end
      elseif c == BSL and quote == DQ then
        if i + 1 < e then i = i + 2 prev = c goto next end
        return e, err("nu::parser::unclosed_delimiter", nil, fid, qpos, qpos + 1, "expected `\"`", "unclosed")
      elseif c == quote then quote = nil
      elseif qinterp and c == LP then ni = 1 istack[1] = RP ipos[1] = i
      else
        -- the plain run of a string body
        local q = find(src, quote == DQ and (qinterp and '["\\(]' or '["\\]') or (qinterp and (quote == SQ and "['(]" or "[`(]") or (quote == SQ and "'" or "`")), i + 1)
        if not q or q > e then q = e end
        prev = byte(src, q - 1) i = q goto next
      end
    elseif c == HASH and not incomment then
      incomment = prev == nil or WS[prev] ~= nil
      if incomment then cstart = i end
    elseif c == LF or c == CR then
      if incomment then cmts = cmts or {} cmts[#cmts + 1] = cstart cmts[#cmts + 1] = i incomment = false end
      if ns == 0 then break end
    elseif incomment then
      if ns == 0 then
        if c == SP or c == TAB or c == PIPE or c == SEMI or wsx[c] or special[c] then break end
      else
        local q = find(src, "[\n\r]", i + 1)
        if not q or q > e then q = e end
        prev = byte(src, q - 1) i = q goto next
      end
    elseif special[c] and ns == 0 and i == start then i = i + 1 break
    elseif c == DQ or c == SQ or c == BT then quote = c qpos = i qinterp = c ~= BT and prev == DOLLAR
    elseif c == LB or c == LC or c == LP or (c == LT and mode == "sig") then ns = ns + 1 stack[ns] = CLOSER[c] spos[ns] = i
    elseif c == GT and mode == "sig" then if ns > 0 and stack[ns] == GT then ns = ns - 1 end
    elseif c == RB or c == RC or c == RP then
      if ns > 0 and stack[ns] == c then ns = ns - 1
      elseif c ~= RB or ns > 0 or mode == "list" then
        local op = ns > 0 and OPENER[stack[ns]] or OPENER[c]
        return i + 1, err("nu::parser::unbalanced_delimiter", nil, fid, i, i + 1, nil, "unexpected `"..char(c).."` (unbalanced with `"..op.."`)")
      end
    elseif c == R and byte(src, i + 1) == HASH then
      local ne, er = rawstr(src, i, e, fid)
      if not ne then return e, er end
      i = ne prev = R goto next
    elseif c == PIPE and i - start <= 8 and REDIRS[sub(src, start, i - 1)] then i = i + 1 break
    elseif ns == 0 and (c == SP or c == TAB or c == PIPE or c == SEMI or wsx[c] or special[c]) then break
    else
      -- a run of bytes that change nothing: inside a group only quotes, comments, brackets and raw strings matter
      local q = find(src, ns > 0 and o.nested or o.plain, i + 1)
      if not q or q > e then q = e end
      prev = byte(src, q - 1) i = q goto next
    end
    prev = c i = i + 1
    ::next::
  end
  if incomment then cmts = cmts or {} cmts[#cmts + 1] = cstart cmts[#cmts + 1] = i end
  if ni > 0 then
    local cl = istack[1] == RP and ")" or char(istack[1])
    return i, err("nu::parser::unclosed_delimiter", nil, fid, ipos[1], ipos[1] + 1, "expected `"..cl.."`", "unclosed")
  end
  if quote then return i, err("nu::parser::unclosed_delimiter", nil, fid, qpos, qpos + 1, "expected `"..char(quote).."`", "unclosed") end
  if ns > 0 then return i, err("nu::parser::unclosed_delimiter", nil, fid, spos[ns], spos[ns] + 1, "expected `"..char(stack[ns]).."`", "unclosed") end
  if i == start then return i, err("nu::parser::unexpected_eof", "Unexpected end of code.", fid, i, i) end
  -- UTF-8 of the item outside its comments (a comment may hold any bytes)
  local a = start
  for k = 1, (cmts and #cmts or 0) + 1, 2 do
    local b = cmts and cmts[k] or i
    if b > a then
      local ok, bad = utf8.len(src, a, b - 1)
      if not ok then return i, err("nu::parser::non_utf8", "Non-UTF8 string.", fid, bad, bad + 1, nil, "non-UTF8 string") end
    end
    a = cmts and cmts[k + 1] or i
  end
  return i
end

local OPSTART = set("=+-*/oe2&")
-- the kind of a finished item: tokens other than `item` and the shell spellings nu records as errors
local function classify(t, tok, fid)
  if L.ASSIGN[t] then tok.k = "assign" tok.op = L.ASSIGN[t] return end
  local s, ap = match(t, "^([%a+]+)>(>?)$")
  if s and SRC[s] then tok.k = "redir" tok.src = SRC[s] tok.append = ap == ">" return end
  s = match(t, "^([%a+]+)>|$")
  if s and SRC[s] then
    tok.k = "pipe"
    if SRC[s] == "o" then
      return err("nu::parser::parse_mismatch", "Parse mismatch: expected `|`.  Redirecting stdout to a pipe is the same as normal piping..", fid, tok.s, tok.e)
    end
    tok.src = SRC[s] return
  end
  if t == "&&" then tok.k = "pipe" return err("nu::parser::shell_andand", nil, fid, tok.s, tok.e) end
  if t == "2>" then tok.k = "redir" tok.src = "e" tok.append = false return err("nu::parser::shell_err", nil, fid, tok.s, tok.e) end
  if t == "2>&1" then tok.k = "pipe" return err("nu::parser::shell_outerr", nil, fid, tok.s, tok.e) end
end

-- L.lex(src, fid[, s, e[, opts]]) -> tokens, errors. opts (nu's lex arguments): ws = bytes that also separate items
-- (as `,` in lists), special = bytes that stand alone as one-byte items (`:` in records), mode = "list" (a stray
-- `]` is an error) or "sig" (`<` `>` nest), nocomments = drop comment tokens
function L.lex(src, fid, s, e, opts)
  s = s or 1
  e = e or #src + 1
  opts = opts or {}
  if s == 1 and sub(src, 1, 3) == "\239\187\191" then s = 4 end
  local o = {wsx=set(opts.ws), specialx=set(opts.special), mode=opts.mode}
  local sig = opts.mode == "sig" and "<>" or ""
  o.plain = "[ \t\n\r|;\"'`#%[%]{}()r"..sig..pclass(opts.ws)..pclass(opts.special).."]"
  o.nested = "[\"'`#%[%]{}()r\n\r"..sig.."]"
  local toks, errs = {}, {}
  local wsx = o.wsx
  local complete = true
  local i = s
  while i < e do
    local c = byte(src, i)
    if c == PIPE then
      if byte(src, i + 1) == PIPE and i + 1 < e then toks[#toks + 1] = {k="pipepipe", s=i, e=i + 2} i = i + 2 goto next end
      local n = #toks
      if n > 0 and toks[n].k == "eol" then
        -- a `|` that starts a line continues the pipeline above, past comment lines
        toks[n] = {k="pipe", s=i, e=i + 1}
        local off = 2
        while #toks > off do
          local j = #toks - off + 1
          if toks[j].k == "comment" and toks[j - 1].k == "eol" then table.remove(toks, j - 1) off = off + 1 else break end
        end
      else toks[n + 1] = {k="pipe", s=i, e=i + 1} end
      complete = false i = i + 1
    elseif c == SEMI then
      if not complete then errs[#errs + 1] = err("nu::parser::extra_tokens", "Extra tokens in code.", fid, i, i + 1) end
      toks[#toks + 1] = {k="semi", s=i, e=i + 1} i = i + 1
    elseif c == CR then i = i + 1
    elseif c == LF then
      if not wsx[c] then toks[#toks + 1] = {k="eol", s=i, e=i + 1} end
      i = i + 1
    elseif c == HASH then
      local q = find(src, "\n", i, true)
      if not q or q > e then q = e end
      if not opts.nocomments then toks[#toks + 1] = {k="comment", s=i, e=q} end
      i = q
    elseif c == SP or c == TAB or wsx[c] then i = i + 1
    else
      local ie, er = item(src, i, e, fid, o)
      local tok = {k="item", s=i, e=ie}
      if not er and OPSTART[c] and ie - i <= 9 then er = classify(sub(src, i, ie - 1), tok, fid) end
      if er then errs[#errs + 1] = er end
      toks[#toks + 1] = tok
      complete = true i = ie
    end
    ::next::
  end
  return toks, errs
end

-- numbers ---------------------------------------------------------------------------------------------------
local DIG = {[2]="^[01]+$", [8]="^[0-7]+$", [10]="^%d+$", [16]="^%x+$"}
-- digits (already checked) to the u64 bit pattern as a Lua integer, or nil when they need more than 64 bits
local function u64(d, radix)
  d = d:gsub("^0+", "")
  local n = #d
  if radix == 16 and n > 16 or radix == 2 and n > 64 or radix == 8 and (n > 22 or n == 22 and sub(d, 1, 1) > "1")
    or radix == 10 and (n > 20 or n == 20 and d > "18446744073709551615") then return nil end
  local v = 0
  for k = 1, n do v = v * radix + tonumber(sub(d, k, k), 16) end
  return v
end
-- nu's read_int: an integer, or "not" (not an int), "digits" (bad digits for its radix), "range" (beyond i64)
local function read_int(t)
  local f = match(t, "^_*(.)")
  if not f or not match(f, "[%d+-]") then return "not" end
  t = t:gsub("_", "")
  if t == "" then return "not" end
  local sign = match(t, "^[+-]")
  local u = sign and sub(t, 2) or t
  local pre = sub(u, 1, 2)
  local radix = pre == "0b" and 2 or pre == "0o" and 8 or pre == "0x" and 16
  local d = radix and sub(u, 3) or u
  if radix then
    if #d > 1 and sub(d, 1, 1) == "+" then d = sub(d, 2) end
    if not match(d, DIG[radix]) then return "digits", radix end
  elseif not match(d, "^%d+$") then return "not" end
  local v = u64(d, radix or 10)
  if not v then return "range", radix or 10 end
  if sign == "-" then if v < 0 and v ~= MINI then return "range", radix or 10 end return -v end
  if (sign or not radix) and v < 0 then return "range", radix or 10 end
  return v
end
local SPECIAL = {inf=1/0, nan=0/0, NaN=0/0}
-- nu's read_float (Rust's f64 grammar, `_` separators, only the special names inf, nan and NaN)
local function read_float(t)
  local f = match(t, "^_*(.)")
  if not f or not match(f, "[%d+.inN-]") then return nil end
  local x = t:gsub("_", "")
  local sign, u = match(x, "^([+-]?)(.*)$")
  if match(u, "^%a") then
    local sp = SPECIAL[match(t, "^[+-]?(.*)$")]
    if not sp then return nil end
    if sign == "-" then return -sp end
    return sp
  end
  if not (match(u, "^%d+%.?%d*$") or match(u, "^%.%d+$") or match(u, "^%d+%.?%d*[eE][+-]?%d+$") or match(u, "^%.%d+[eE][+-]?%d+$")) then return nil end
  local v = tonumber(x)
  if math.type(v) == "integer" then v = tonumber(x..".") or v + 0.0 end
  return v
end

local function text(fid, s, e) return sub(srcof(fid), s, e - 1) end

-- the Int shape: a node, nil, or the literal's error
function L.int(fid, s, e)
  local t = text(fid, s, e)
  local v, radix = read_int(t)
  if math.type(v) == "integer" then return {t="lit", v=v, raw=t, s=s, e=e} end
  if v == "digits" then lit_error(fid, s, e, "invalid digits for radix "..radix, "int") end
  if v == "range" then lit_error(fid, s, e, radix == 10 and "number too large (add `.0` for a float)" or "number too large for 64 bits", "int") end
end
function L.float(fid, s, e)
  local t = text(fid, s, e)
  local v = read_float(t)
  if v then return {t="lit", v=v, raw=t, s=s, e=e} end
end
-- the Number shape: an int, else a float; only an int beyond 64 bits is an error
function L.number(fid, s, e)
  local t = text(fid, s, e)
  local v = read_int(t)
  if v == "range" then return L.int(fid, s, e) end
  if math.type(v) == "integer" then return {t="lit", v=v, raw=t, s=s, e=e} end
  return L.float(fid, s, e)
end

-- units: kind "duration" or "filesize"
function L.unit(fid, s, e, kind)
  local raw = text(fid, s, e)
  local f, f2 = byte(raw, 1, 2)
  if #raw < 2 or not (match(raw, "^%d") or (f == 46 or f == 43 or f == 45) and f2 and f2 >= 48 and f2 <= 57) then return nil end
  local fs = kind == "filesize"
  if fs and match(raw, "^[+-]?0x") then return nil end
  local t = fs and raw:upper() or raw
  local g
  for _, u in ipairs(fs and FS or DUR) do if sub(t, -#u[1]) == u[1] then g = u break end end
  if not g then return nil end
  local ls = #t - #g[1]
  local lhs = sub(t, 1, ls):gsub("_", "")
  if sub(lhs, -1) == "$" then return nil end
  local x = read_float(lhs)
  if not x then
    E.raise("nu::parser::error", kind.." value must be a number", E.span(fid, s, s + ls), false, "not a number")
  end
  local conv, base = g[2], g[3] or 1
  local n
  local sign, digits = match(lhs, "^([+-]?)0*(%d+)$")
  if digits then
    -- an integer scales exactly: the largest value fits and the next one does not
    local scale = (conv or 1) * base
    local m
    if digits == "9223372036854775808" then m = MINI
    elseif #digits < 19 or #digits == 19 and digits < "9223372036854775808" then m = tointeger(tonumber(digits)) end
    if m == MINI then n = sign == "-" and scale == 1 and MINI or nil
    elseif m then
      local lim = MAXI // scale
      if m <= lim then n = sign == "-" and -m * scale or m * scale
      elseif sign == "-" and m == lim + 1 and m * scale == MINI then n = MINI end
    end
  else
    local ip, fp = math.modf(x)
    local v = (conv and (ip * conv + fp * conv) or ip) * base
    if v >= -2.0^63 and v < 2.0^63 then n = tointeger(v >= 0 and math.floor(v) or math.ceil(v)) end
  end
  if not n then E.raise("nu::parser::literal_too_large", nil, E.span(fid, s, e), nil, kind.." too large") end
  if fs then return {t="fs", b=n, raw=raw, s=s, e=e} end
  return {t="dur", ns=n, raw=raw, s=s, e=e}
end
function L.duration(fid, s, e) return L.unit(fid, s, e, "duration") end
function L.filesize(fid, s, e) return L.unit(fid, s, e, "filesize") end

-- dates: RFC 3339, a bare date, or a date and time without offset (UTC); v is the normalized RFC 3339 text
local MDAYS = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
local function validday(y, m, d)
  if m < 1 or m > 12 or d < 1 then return false end
  local leap = y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0)
  return d <= (m == 2 and leap and 29 or MDAYS[m])
end
local function rfc3339(t)
  local y, mo, d, h, mi, se, fr, z = match(t, "^(%d%d%d%d)%-(%d%d)%-(%d%d)[Tt ](%d%d):(%d%d):(%d%d)(%.?%d*)(.*)$")
  if not y or fr == "." or fr ~= "" and sub(fr, 1, 1) ~= "." then return nil end
  if not validday(tonumber(y), tonumber(mo), tonumber(d)) or tonumber(h) > 23 or tonumber(mi) > 59 or tonumber(se) > 60 then return nil end
  local off
  if z == "Z" or z == "z" then off = "+00:00"
  else
    local sg, zh, zm = match(z, "^([+-])(%d%d):(%d%d)$")
    if not sg or tonumber(zh) > 23 or tonumber(zm) > 59 then return nil end
    off = (zh == "00" and zm == "00") and "+00:00" or z
  end
  return y.."-"..mo.."-"..d.."T"..h..":"..mi..":"..se..sub(fr, 1, 10)..off
end
function L.date(fid, s, e)
  local t = text(fid, s, e)
  if #t < 6 or not match(t, "^%d%d%d%d%-") then return nil end
  local v = rfc3339(t) or rfc3339(t.."T00:00:00+00:00") or rfc3339(t.."+00:00")
  if v then return {t="datelit", v=v, raw=t, s=s, e=e} end
  -- a word shaped like a date (and maybe a time) that names no real day is a typo, not a string
  local y, mo, d, rest = match(t, "^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
  if y and (rest == "" or match(rest, "^[Tt]%d%d:%d%d")) and not validday(tonumber(y), tonumber(mo), tonumber(d)) then
    lit_error(fid, s, e, "not a valid date", "datetime")
  end
end

-- binary 0x[..], 0o[..], 0b[..]
local BIN = {["0x["]={16, 2, "hexadecimal strings may contain only the characters 0–9 and A–F."},
  ["0o["]={8, 3, "octal strings must have a length that is a multiple of three and contain values between 0o000 and 0o377."},
  ["0b["]={2, 8, "binary strings may contain only 0 or 1."}}
function L.binary(fid, s, e)
  local src = srcof(fid)
  local b = BIN[sub(src, s, s + 2)]
  if not b or e - s < 4 or byte(src, e - 1) ~= RB then return nil end
  local toks, errs = L.lex(src, fid, s + 3, e - 1, {ws=",\r\n", nocomments=true})
  if errs[1] then error(errs[1], 0) end
  local d = {}
  for _, tk in ipairs(toks) do
    if tk.k == "item" then d[#d + 1] = sub(src, tk.s, tk.e - 1)
    elseif tk.k ~= "semi" and tk.k ~= "eol" then return nil end
  end
  d = concat(d)
  local radix, per = b[1], b[2]
  d = ("0"):rep((per - #d % per) % per)..d
  local out = {}
  for k = 1, #d, per do
    local c = sub(d, k, k + per - 1)
    if #c > 1 and sub(c, 1, 1) == "+" then c = sub(c, 2) end
    local v = match(c, DIG[radix]) and tonumber(c, radix)
    if not v or v > 255 then E.raise("nu::parser::invalid_binary_string", nil, E.span(fid, s, e), b[3], "invalid binary string") end
    out[#out + 1] = char(v)
  end
  return {t="binlit", v=concat(out), s=s, e=e}
end

-- strings ---------------------------------------------------------------------------------------------------
local ESC = {['"']='"', ["'"]="'", ["\\"]="\\", ["/"]="/", ["("]="(", [")"]=")", ["{"]="{", ["}"]="}", ["$"]="$",
  ["^"]="^", ["#"]="#", ["|"]="|", ["~"]="~", [" "]=" ", a="\a", b="\b", e="\27", f="\f", n="\n", r="\r", t="\t", ["0"]="\0"}
local UBAD = "invalid unicode escape '\\u{...}', must be 1-6 hex digits, max codepoint 0x10FFFF"
-- nu's unescape_string over src[a, b): the bytes, or raises at the bad escape
local function unescape(src, a, b, fid, e)
  local out, i = {}, a
  -- up to the last backslash, so that no search goes past the string
  local last = a - 1 + #(match(sub(src, a, b - 1), "^.*\\") or "")
  while i < b do
    local q = i <= last and find(src, "\\", i, true)
    if not q then out[#out + 1] = sub(src, i, b - 1) break end
    out[#out + 1] = sub(src, i, q - 1)
    local c = sub(src, q + 1, q + 1)
    if q + 1 >= b then lit_error(fid, q, e, "incomplete escape sequence after '\\'", "string") end
    if ESC[c] then out[#out + 1] = ESC[c] i = q + 2
    elseif c == "x" then
      if q + 3 >= b then lit_error(fid, q + 1, e, "incomplete hex escape '\\xHH', expected 2 hex digits", "string") end
      local h = sub(src, q + 2, q + 3)
      if not match(h, "^%x%x$") then lit_error(fid, q + 1, e, "invalid hex escape '\\xHH', expected exactly 2 hex digits", "string") end
      out[#out + 1] = char(tonumber(h, 16)) i = q + 4
    elseif c == "u" then
      if byte(src, q + 2) ~= LC or q + 2 >= b then lit_error(fid, q + 1, e, UBAD, "string") end
      local z = find(src, "}", q + 3, true)
      if not z or z >= b then lit_error(fid, q + 1, e, "incomplete unicode escape '\\u{...}', missing closing '}'", "string") end
      local h = sub(src, q + 3, z - 1)
      if #h > 1 and sub(h, 1, 1) == "+" and #h <= 6 then h = sub(h, 2) end
      local cp = #h >= 1 and #h <= 6 and match(h, "^%x+$") and tonumber(h, 16)
      if not cp or cp > 0x10FFFF or cp >= 0xD800 and cp <= 0xDFFF then lit_error(fid, q + 1, e, UBAD, "string") end
      out[#out + 1] = utf8.char(cp) i = z + 1
    else lit_error(fid, q + 1, e, "unrecognized escape sequence '\\"..c.."'", "string") end
  end
  return concat(out)
end
-- Rust's from_utf8_lossy: each bad byte becomes U+FFFD
local function lossy(s)
  if utf8.len(s) then return s end
  local out, i = {}, 1
  while i <= #s do
    local ok, bad = utf8.len(s, i)
    if ok then out[#out + 1] = sub(s, i) break end
    out[#out + 1] = sub(s, i, bad - 1) out[#out + 1] = "\u{FFFD}" i = bad + 1
  end
  return concat(out)
end

-- a quoted word runs to the last quote of its kind; text after that is an error
local function trailing(src, s, e, q, fid)
  local last = s
  local p = s
  while true do local k = find(src, q, p, true) if not k or k >= e then break end last = k p = k + 1 end
  if last ~= e - 1 and last ~= s then
    E.raise("nu::parser::extra_token_after_closing_delimiter", nil, E.span(fid, last + 1, e), nil, "invalid characters")
  end
end

-- nu's parse_string_interpolation: $"..", $'..' or a bare word with `(`; parts are strings and {s=, e=} spans of
-- the `(..)` subexpressions, parens included
local function interp(fid, s, e)
  local src = srcof(fid)
  local q = byte(src, s + 1)
  local a, b, dq = s, e, false
  if byte(src, s) == DOLLAR and (q == DQ or q == SQ) then
    trailing(src, s + 1, e, char(q), fid)
    dq = q == DQ
    a = s + 2
    b = (byte(src, e - 1) == q and e - s > 2) and e - 1 or e
  end
  local parts, from = {}, a
  local expr, stack, bs = false, {}, 0
  local function str(x, y)
    if dq then parts[#parts + 1] = lossy(unescape(src, x, y, fid, e)) else parts[#parts + 1] = sub(src, x, y - 1) end
  end
  local i = a
  while i < b do
    local c = byte(src, i)
    if not expr then
      local pre = bs
      bs = c == BSL and bs + 1 or 0
      if c == LP and (not dq or pre % 2 == 0) then
        expr = true
        if from < i then str(from, i) from = i end
      end
    end
    if expr then
      local n = #stack
      local top = stack[n]
      if top and top ~= RP then
        if top == DQ and c == BSL and i + 1 < b then i = i + 2 goto next end
        if c == top then stack[n] = nil end
      elseif c == SQ or c == DQ or c == BT then stack[n + 1] = c
      elseif c == LP then stack[n + 1] = RP
      elseif c == RP then stack[n] = nil end
      if c == RP and #stack == 0 then
        expr = false
        if from < i then parts[#parts + 1] = {s=from, e=i + 1} end
        from = i + 1
      end
    end
    i = i + 1
    ::next::
  end
  if from < b then if expr then parts[#parts + 1] = {s=from, e=b} else str(from, b) end end
  return {t="interp", parts=parts, quoted=a ~= s, s=s, e=e}
end

-- a raw string r#'..'#: the text between, or raises (nu's parse_raw_string)
local function raw(src, s, e, fid)
  local n = 0
  while byte(src, s + 1 + n) == HASH and s + 1 + n < e do n = n + 1 end
  local len = e - s
  if len < 2 * n + 3 then E.raise("nu::parser::unclosed_delimiter", nil, E.span(fid, s, s + 1), "expected `'`", "unclosed") end
  if find(sub(src, e - n, e - 1), "[^#]") then
    E.raise("nu::parser::unbalanced_delimiter", nil, E.span(fid, s, e), nil, "unexpected `postfix #` (unbalanced with `prefix #`)")
  end
  if byte(src, s + 1 + n) ~= SQ or byte(src, e - n - 1) ~= SQ then
    E.raise("nu::parser::unclosed_delimiter", nil, E.span(fid, s, s + 1), "expected `'`", "unclosed")
  end
  return sub(src, s + n + 2, e - n - 2)
end

-- a bare word as a string: a glob when it has glob characters; `(` makes it an interpolation
function L.bare(fid, s, e)
  local t = text(fid, s, e)
  if find(t, "(", 1, true) then return interp(fid, s, e) end
  return {t="str", v=t, bare=true, glob=find(t, "[%*%?%[]") ~= nil, s=s, e=e}
end

-- the String shape (nu's parse_string): every quote form, raw strings, interpolations and bare words
function L.string(fid, s, e)
  local src = srcof(fid)
  local c, c2 = byte(src, s, s + 1)
  if c == DOLLAR and (c2 == DQ or c2 == SQ) then return interp(fid, s, e) end
  if c == R and c2 == HASH then return {t="str", v=raw(src, s, e, fid), quoted=true, s=s, e=e} end
  if c == DQ or c == SQ then
    trailing(src, s, e, char(c), fid)
    local b = (e - s > 1 and byte(src, e - 1) == c) and e - 1 or e
    if c == SQ then return {t="str", v=sub(src, s + 1, b - 1), quoted=true, s=s, e=e} end
    local v = unescape(src, s + 1, b, fid, e)
    if not utf8.len(v) then lit_error(fid, s, e, "invalid UTF-8 from `\\x` escapes", "string") end
    return {t="str", v=v, quoted=true, s=s, e=e}
  end
  if c == BT then
    if e - s > 1 and byte(src, e - 1) == BT then return {t="str", v=sub(src, s + 1, e - 2), quoted=true, glob=true, s=s, e=e} end
    return {t="str", v=sub(src, s, e - 1), bare=true, s=s, e=e}
  end
  return L.bare(fid, s, e)
end

-- ranges [from][..next]..[=|<][to]; a bound that starts with `$`, `(`, `-$` or `-(` is parsed by sub(s, e), the
-- parser's expression parser (without it such a range is not a literal: nil)
function L.range(fid, s, e, subexpr)
  local src = srcof(fid)
  local t = sub(src, s, e - 1)
  if sub(t, 1, 3) == "..." then return nil end
  local dots, depth, p, counted = {}, 0, 1, 1
  while true do
    local k = find(t, "..", p, true)
    if not k then break end
    for j = counted, k - 1 do local c = byte(t, j) if c == LP then depth = depth + 1 elseif c == RP then depth = depth - 1 end end
    counted = k
    if depth == 0 then dots[#dots + 1] = k end
    p = k + 2
  end
  if #dots == 0 or #dots > 2 then return nil end
  local nextop, rop = dots[#dots - 1], dots[#dots]
  if dots[1] > 1 then local _, errs = L.lex(src, fid, s, s + dots[1] - 1, {special=".?!"}) if errs[1] then return nil end end
  local op = ".."
  local lt = find(t, "..<", 1, true)
  if lt then if lt ~= rop then return nil end op = "..<"
  elseif sub(t, rop, rop + 2) == "..=" then op = "..=" end
  local function bound(a, b)
    if a >= b then return nil end
    local c, c2 = byte(src, a, a + 1)
    if c == DOLLAR or c == LP or c == LC or (c == 45 and (c2 == DOLLAR or c2 == LP)) then return subexpr and subexpr(a, b) end
    if c == LB or (c == R and c2 == HASH) then return nil end
    return L.number(fid, a, b)
  end
  local from, to
  if dots[1] > 1 then from = bound(s, s + dots[1] - 1) if not from then return nil end end
  if sub(t, -#op) ~= op then to = bound(s + rop - 1 + #op, e) if not to then return nil end end
  if not from and not to then return nil end
  local step
  if nextop then step = bound(s + nextop + 1, s + rop - 1) if not step then return nil end end
  return {t="range", from=from, step=step, to=to, excl=op == "..<", s=s, e=e}
end

-- the Any shape for an item that is not `$..`, `(..)`, `{..}`, `[..]`, `-$..` or `-(..)` (the parser's): nu tries
-- binary, range, filesize, duration, date, int, number, then string; the first that fits or fails loudly wins
function L.value(fid, s, e, subexpr)
  local t = text(fid, s, e)
  if t == "true" then return {t="lit", v=true, raw=t, s=s, e=e} end
  if t == "false" then return {t="lit", v=false, raw=t, s=s, e=e} end
  if t == "null" then return {t="null", raw=t, s=s, e=e} end
  if match(t, "^r#") then return L.string(fid, s, e) end
  return L.binary(fid, s, e) or (find(t, "..", 1, true) and L.range(fid, s, e, subexpr)) or L.unit(fid, s, e, "filesize")
    or L.unit(fid, s, e, "duration") or L.date(fid, s, e) or L.int(fid, s, e) or L.number(fid, s, e) or L.string(fid, s, e)
end

return L
