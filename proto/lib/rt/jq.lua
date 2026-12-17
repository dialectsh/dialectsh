-- SPDX-License-Identifier: MIT
-- jq engine of dialectsh: the jq language (target: jq 1.8), used by the `jq` command (lib/cmd/jq.lua) and by dsh
-- `jq { }` blocks (lib/rt/dsh_jq.lua). Originally written by Jan Kotek for
-- Appubox (a jq 1.7 subset).
-- The prelude (PRELUDE below: map, paths, walk, INDEX, the regex builtins, ...) is taken or adapted from
-- jq's src/builtin.jq. jq is copyright (C) 2012 Stephen Dolan, MIT licence (licenses/jq.txt).
--   local jq = R.need("jq")
--   jq.compile(src [, {named = {{k, v}...}, positional = {...}}]) -> prog | error {compile_errors=} / {unsupported=msg}
--   jq.exec(prog, value, emit [, ctx]) calls emit(v) for each output; ctx: next_input, filename(), debug_opts, stderr
--   jq.parse_json_stream, jq.dump, jq.to_lua, jq.from_lua
-- Values inside the engine: jq.null, booleans, numbers (floats, or LNUM boxes that keep a number literal the
-- way jq does), strings, arrays (ARR metatable, no holes), objects (OBJ: {k = {keys in order}, v = {key = value}}).
-- Unsupported syntax or builtins raise {unsupported = msg}; the jq command turns that into exit 3 (never a silent
-- difference).
-- the running program's context (jq.exec sets it, and restores the caller's afterwards)
local function stderr_write(s) io.stderr:write(s) end
local CTX = { err = stderr_write }
local NULL = setmetatable({}, { __name = "jq.null", __tostring = function() return "null" end })
local M = {}

local ARR = { __name = "jq.array" }
local OBJ = { __name = "jq.object" }
local LNUM = { __name = "jq.lnum" }
M.ARR, M.OBJ, M.LNUM, M.null = ARR, OBJ, LNUM, NULL

local floor, huge, fmt, concat, unpack = math.floor, math.huge, string.format, table.concat, table.unpack

local function newarr(t) return setmetatable(t or {}, ARR) end
local function newobj() return setmetatable({ k = {}, v = {} }, OBJ) end
local function oset(o, key, val)
  if o.v[key] == nil then o.k[#o.k + 1] = key end
  o.v[key] = val
end
local function odel(o, key)
  if o.v[key] == nil then return end
  o.v[key] = nil
  for i, k in ipairs(o.k) do if k == key then table.remove(o.k, i) break end end
end
local function ocopy(o)
  local n = newobj()
  for i, k in ipairs(o.k) do n.k[i] = k; n.v[k] = o.v[k] end
  return n
end
local function acopy(a) local n = newarr(); for i = 1, #a do n[i] = a[i] end; return n end

local function err(v) error({ jqerr = v }, 0) end
local function unsupported(msg) error({ unsupported = msg }, 0) end
M.unsupported = unsupported

local function kind(v)
  if v == NULL then return "null" end
  local t = type(v)
  if t == "boolean" or t == "string" or t == "number" then return t end
  local mt = getmetatable(v)
  if mt == ARR then return "array" elseif mt == OBJ then return "object" elseif mt == LNUM then return "number" end
  error("jq internal: bad value " .. tostring(v))
end
M.kind = kind
-- v must be a number kind
local function num(v) if type(v) == "number" then return v end return v.v end
local function truthy(v) return not (v == NULL or v == false) end

---------------------------------------------------------------------------------------------------------------
-- number formatting: jq 1.7 jvp_dtoa_fmt (shortest round-trip digits) and decNumber literal canonicalisation
---------------------------------------------------------------------------------------------------------------
-- shortest digit string that reads back as x (jq 1.7.1 jvp_dtoa mode 0): x > 0 finite -> digits, decpt
-- (value = 0.DIGITS * 10^decpt). The correctly rounded p-digit string is the nearest one; when it misses, its
-- neighbour on the other side of x can still read back (x a power of two: the gap below is half the gap above).
local function digits_at(x, p)
  local s = fmt("%." .. (p - 1) .. "e", x)
  local m, e = s:match("^(%d[%.%d]*)e([-+]%d+)$")
  local d, ex = m:gsub("%.", ""), tonumber(e)
  if tonumber(s) == x then return d, ex end
  local c = tonumber(s)
  -- neighbour: one unit in the last digit towards x
  local n = tonumber(d)
  n = (c < x) and n + 1 or n - 1
  if n <= 0 then return nil end
  local nd = tostring(math.tointeger(n) or n)
  local nex = ex
  if #nd > p then nd = nd:sub(1, p); nex = ex + 1 elseif #nd < p then nd = nd .. "0"; nex = ex - 1 end
  local alt = nd:sub(1, 1) .. "." .. nd:sub(2) .. "e" .. nex
  if tonumber(alt) == x then return nd, nex end
  return nil
end
local function shortest_digits(x)
  local lo, hi = 1, 17
  local best_d, best_e = digits_at(x, 17)
  while lo < hi do
    local mid = (lo + hi) // 2
    local d, e = digits_at(x, mid)
    if d then hi = mid; best_d, best_e = d, e else lo = mid + 1 end
  end
  if lo ~= hi or not best_d then best_d, best_e = digits_at(x, lo) end
  local d = best_d:gsub("0+$", "")
  if d == "" then d = "0" end
  return d, best_e + 1
end
local function fmt_double(x)
  if x ~= x then return "null" end
  if x == huge then return "1.7976931348623157e+308" end
  if x == -huge then return "-1.7976931348623157e+308" end
  if math.type(x) == "integer" then
    if x > -2^53 and x < 2^53 then return tostring(x) end
    x = x + 0.0
  end
  if x == 0 then return (1 / x < 0) and "-0" or "0" end
  if x < 1e15 and x > -1e15 and x == floor(x) then return fmt("%d", x) end
  local sign = ""
  if x < 0 then sign = "-"; x = -x end
  local d, decpt = shortest_digits(x)
  local nd = #d
  if decpt <= -4 or decpt > nd + 15 then
    local r = d:sub(1, 1)
    if nd > 1 then r = r .. "." .. d:sub(2) end
    local e = decpt - 1
    return sign .. r .. "e" .. (e < 0 and "-" or "+") .. fmt("%02d", math.abs(e))
  elseif decpt <= 0 then
    return sign .. "0." .. string.rep("0", -decpt) .. d
  else
    if nd <= decpt then return sign .. d .. string.rep("0", decpt - nd) end
    return sign .. d:sub(1, decpt) .. "." .. d:sub(decpt + 1)
  end
end
M.fmt_double = fmt_double

-- Number literals (JSON input, program text, --argjson, fromjson, tonumber) keep their decimal like jq 1.7.1's
-- decNumber literals: an LNUM box {v = double, lit = decNumberToString form (false: infinite or NaN)}. Plain Lua
-- numbers are computed values (jq's native doubles). Only two literals compare by their decimals (jvp_number_cmp).
-- decNumber DEC_INIT_BASE: larger adjusted exponents overflow to Infinity
local DEC_EMAX = 999999999
-- decimal parts of a decNumber string: sign ("" or "-"), coefficient digits (no leading zeros), exponent; nil when
-- decNumberFromString would report a syntax error; "inf"/"nan" for the special values
local function dec_parse(lit)
  local sign, body = lit:match("^([-+]?)(.*)$")
  sign = sign == "-" and "-" or ""
  local m, exp = body:match("^([%d.]+)[eE]([-+]?%d+)$")
  if not m then m = body:match("^[%d.]+$"); exp = "0" end
  if m then
    local int, frac = m:match("^(%d*)%.(%d*)$")
    if not int then
      if not m:match("^%d+$") then return nil end
      int, frac = m, ""
    end
    if int == "" and frac == "" then return nil end
    local coef = (int .. frac):gsub("^0+", "")
    local e = math.tointeger(tonumber(exp))
    if not e then e = exp:sub(1, 1) == "-" and -(1 << 62) or (1 << 62) end
    return sign, coef, e - #frac
  end
  local w = body:lower()
  if w == "inf" or w == "infinity" then return sign, "inf" end
  if w == "nan" or w == "snan" then return sign, "nan" end
  return nil
end
-- decNumberToString (to-scientific-string)
local function dec_tostring(sign, coef, e)
  if coef == "" then coef = "0" end
  local adj = e + #coef - 1
  if e <= 0 and adj >= -6 then
    if e == 0 then return sign .. coef end
    local nfrac = -e
    if #coef > nfrac then return sign .. coef:sub(1, #coef - nfrac) .. "." .. coef:sub(#coef - nfrac + 1) end
    return sign .. "0." .. string.rep("0", nfrac - #coef) .. coef
  end
  local r = coef:sub(1, 1)
  if #coef > 1 then r = r .. "." .. coef:sub(2) end
  return sign .. r .. "E" .. (adj >= 0 and "+" or "-") .. math.abs(adj)
end
-- jvp_literal_number_to_double: the decimal rounded (half even) to 17 digits, then strtod
local function dec_todouble(sign, coef, e)
  if coef == "" then return tonumber(sign .. "0e0") end
  if #coef > 17 then
    local keep, rest = coef:sub(1, 17), coef:sub(18)
    local up = false
    local r1 = rest:byte(1) - 48
    if r1 > 5 then up = true
    elseif r1 == 5 then
      if rest:find("[1-9]", 2) then up = true else up = (keep:byte(17) - 48) % 2 == 1 end
    end
    e = e + #rest
    if up then
      local digits = { keep:byte(1, -1) }
      local i = #digits
      while i >= 1 do
        if digits[i] == 57 then digits[i] = 48; i = i - 1 else digits[i] = digits[i] + 1; break end
      end
      keep = string.char(table.unpack(digits))
      if i == 0 then keep = "1" .. keep:sub(1, 16); e = e + 1 end
    end
    coef = keep
  end
  -- decimal64 context overflow
  if e + #coef - 1 > 384 then return sign == "-" and -huge or huge end
  return tonumber(sign .. coef .. "e" .. e)
end
-- from a JSON or program literal; nil if decNumber rejects it
local function make_number(lit)
  local sign, coef, e = dec_parse(lit)
  if not sign then return nil end
  if coef == "inf" then return setmetatable({ v = sign == "-" and -huge or huge, lit = false }, LNUM) end
  if coef == "nan" then return setmetatable({ v = 0 / 0, lit = false }, LNUM) end
  if coef ~= "" and e + #coef - 1 > DEC_EMAX then
    return setmetatable({ v = sign == "-" and -huge or huge, lit = false }, LNUM)
  end
  if coef == "" and (e > DEC_EMAX or e < -DEC_EMAX) then e = e > 0 and DEC_EMAX or -DEC_EMAX end
  return setmetatable({ v = dec_todouble(sign, coef, e), lit = dec_tostring(sign, coef, e) }, LNUM)
end
M.make_number = make_number
local function numstr(v)
  if type(v) == "number" then return fmt_double(v) end
  return v.lit or fmt_double(v.v)
end

---------------------------------------------------------------------------------------------------------------
-- JSON text -> values (ordered objects, literal numbers, several values per text)
---------------------------------------------------------------------------------------------------------------
-- jvp_string_copy_replace_bad / jvp_utf8_next: each malformed sequence becomes one U+FFFD. A bad lead byte or a
-- stray continuation byte is one sequence; a lead byte with too few continuation bytes takes those it has; a
-- sequence cut by the end of the string takes the rest; overlong, surrogate and >U+10FFFF sequences are whole.
local function sanitize_utf8(s)
  if utf8.len(s) then return s end
  local out, i, n = {}, 1, #s
  while i <= n do
    local c = s:byte(i)
    if c < 0x80 then
      local j = s:find("[\128-\255]", i) or n + 1
      out[#out + 1] = s:sub(i, j - 1); i = j
    else
      local len = (c >= 0xC2 and c <= 0xDF) and 2 or (c >= 0xE0 and c <= 0xEF) and 3 or (c >= 0xF0 and c <= 0xF4) and 4 or 0
      if len == 0 then out[#out + 1] = "\239\191\189"; i = i + 1
      elseif i + len - 1 > n then out[#out + 1] = "\239\191\189"; i = n + 1
      else
        local cp, ok = c & (len == 2 and 0x1F or len == 3 and 0x0F or 0x07), true
        for k = 1, len - 1 do
          local d = s:byte(i + k)
          if d < 0x80 or d > 0xBF then ok = false; len = k; break end
          cp = (cp << 6) | (d & 0x3F)
        end
        if ok and (cp < ({ 0, 0x80, 0x800, 0x10000 })[len] or (cp >= 0xD800 and cp <= 0xDFFF) or cp > 0x10FFFF) then ok = false end
        out[#out + 1] = ok and s:sub(i, i + len - 1) or "\239\191\189"
        i = i + len
      end
    end
  end
  return concat(out)
end
M.sanitize_utf8 = sanitize_utf8

local esc_in = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
local function perr(msg) error({ parse = msg }, 0) end

-- JSON text -> values: a port of jq 1.7.1's jv_parse.c state machine (non-streaming, no --seq), so that values,
-- error messages and their "at line L, column C" positions are jq's. A parser is fed buffers (set_buf) and asked
-- for values (next): next() -> value | nil (needs another buffer, or EOF), and raises {parse = msg} on an error,
-- after which the rest of the current buffer is dropped (as jq does).
local MAX_PARSING_DEPTH = 10000
local NORMAL, STRING, ESCAPE, WAITING = 0, 1, 2, 3
local Parser = {}
Parser.__index = Parser
function M.new_parser(opts)
  return setmetatable({ seq = opts and opts.seq, stack = {}, sp = 0, has_next = false, nxt = nil, tok = {}, toklen = 0, line = 1, col = 0,
    st = (opts and opts.seq) and WAITING or NORMAL, buf = nil, pos = 1, blen = 0, partial = false, eof = false, bom = 0 },
    Parser)
end
local BOM = { 0xEF, 0xBB, 0xBF }
function Parser:set_buf(s, partial)
  local i = 1
  while i <= #s and self.bom < 3 do
    if s:byte(i) == BOM[self.bom + 1] then self.bom = self.bom + 1; i = i + 1
    else self.bom = (self.bom == 0) and 3 or 0xff; break end
  end
  self.buf, self.pos, self.blen, self.partial = s, i, #s, partial
end
function Parser:remaining() if not self.buf then return 0 end return self.blen - self.pos + 1 end
local function reset(p)
  p.has_next, p.nxt, p.sp, p.stack, p.tok, p.toklen, p.st = false, nil, 0, {}, {}, 0, NORMAL
end
local function value(p, v)
  if p.has_next then return "Expected separator between values" end
  p.has_next, p.nxt = true, v
end
local function unhex4(s, i)
  local h = s:sub(i, i + 3)
  if #h < 4 or not h:match("^%x%x%x%x$") then return -1 end
  return tonumber(h, 16)
end
-- the body of a JSON string (between the quotes) -> the string | nil, jq's message
local function decode_jstr(s)
  if not s:find("[\\%z\1-\31]") then return utf8.len(s) and s or sanitize_utf8(s) end
  local out, i, n = {}, 1, #s
  while i <= n do
    local j = s:find("[\\%z\1-\31]", i)
    if not j then out[#out + 1] = s:sub(i); break end
    if j > i then out[#out + 1] = s:sub(i, j - 1) end
    if s:byte(j) ~= 92 then
      return nil, "Invalid string: control characters from U+0000 through U+001F must be escaped"
    end
    if j >= n then return nil, "Expected escape character at end of string" end
    local c = s:sub(j + 1, j + 1)
    i = j + 2
    if esc_in[c] then out[#out + 1] = esc_in[c]
    elseif c == "u" then
      if i + 4 > n + 1 then return nil, "Invalid \\uXXXX escape" end
      local cp = unhex4(s, i)
      if cp < 0 then return nil, "Invalid characters in \\uXXXX escape" end
      i = i + 4
      if cp >= 0xD800 and cp <= 0xDBFF then
        if i + 6 > n + 1 or s:sub(i, i + 1) ~= "\\u" then return nil, "Invalid \\uXXXX\\uXXXX surrogate pair escape" end
        local lo = unhex4(s, i + 2)
        if not (lo >= 0xDC00 and lo <= 0xDFFF) then return nil, "Invalid \\uXXXX\\uXXXX surrogate pair escape" end
        i = i + 6
        cp = 0x10000 + (((cp - 0xD800) << 10) | (lo - 0xDC00))
      end
      -- encoded, then replaced as bad UTF-8
      if cp >= 0xDC00 and cp <= 0xDFFF then out[#out + 1] = "\239\191\189"
      else out[#out + 1] = utf8.char(cp) end
    else return nil, "Invalid escape" end
  end
  return sanitize_utf8(concat(out))
end
local function found_string(p)
  local str, emsg = decode_jstr(concat(p.tok, "", 1, #p.tok))
  if not str then return emsg end
  local msg = value(p, str)
  if msg then return msg end
  p.tok, p.toklen = {}, 0
end
-- a literal token (true, false, null, a number) -> value | nil, jq's message
local function literal_value(t)
  local c = t:sub(1, 1)
  if c == "t" then if t == "true" then return true end return nil, "Invalid literal" end
  if c == "f" then if t == "false" then return false end return nil, "Invalid literal" end
  if c == "n" and t:sub(2, 2) == "u" then if t == "null" then return NULL end return nil, "Invalid literal" end
  -- (a number is read as jq's C string: a NUL ends it, 1<NUL> is 1 and a lone NUL is an invalid numeric literal)
  t = t:match("^[^%z]*")
  -- Keep the literal even for short integers: a distinct decimal may round to the same double.
  if t == "0" or (#t <= 16 and t:match("^%-?[1-9]%d*%.?%d*$") and t:sub(-1) ~= ".") then
    return setmetatable({ v = tonumber(t) + 0.0, lit = t }, LNUM)
  end
  local num = make_number(t)
  if not num or t:match("^[-+]?[sS]?[nN][aA][nN]%d") then return nil, "Invalid numeric literal" end
  return num
end
local function check_literal(p)
  if p.toklen == 0 then return end
  local v, emsg = literal_value(concat(p.tok, "", 1, #p.tok))
  if emsg then return emsg end
  local msg = value(p, v)
  if msg then return msg end
  p.tok, p.toklen = {}, 0
end
local function check_done(p)
  if p.sp == 0 and p.has_next then
    local v = p.nxt; p.has_next, p.nxt = false, nil; return true, v
  end
  return false
end
local function token(p, ch)
  local top = p.stack[p.sp]
  if ch == "[" or ch == "{" then
    if p.sp >= MAX_PARSING_DEPTH then return "Exceeds depth limit for parsing" end
    if p.has_next then return "Expected separator between values" end
    p.sp = p.sp + 1; p.stack[p.sp] = (ch == "[") and newarr() or newobj()
  elseif ch == ":" then
    if not p.has_next then return "Expected string key before ':'" end
    if p.sp == 0 or kind(top) ~= "object" then return "':' not as part of an object" end
    if type(p.nxt) ~= "string" then return "Object keys must be strings" end
    p.sp = p.sp + 1; p.stack[p.sp] = p.nxt; p.has_next, p.nxt = false, nil
  elseif ch == "," then
    if not p.has_next then return "Expected value before ','" end
    if p.sp == 0 then return "',' not as part of an object or array" end
    local kt = kind(top)
    if kt == "array" then top[#top + 1] = p.nxt; p.has_next, p.nxt = false, nil
    elseif kt == "string" then
      oset(p.stack[p.sp - 1], top, p.nxt); p.stack[p.sp] = nil; p.sp = p.sp - 1; p.has_next, p.nxt = false, nil
    else return "Objects must consist of key:value pairs" end
  elseif ch == "]" then
    if p.sp == 0 or kind(top) ~= "array" then return "Unmatched ']'" end
    if p.has_next then top[#top + 1] = p.nxt; p.has_next, p.nxt = false, nil
    elseif #top ~= 0 then return "Expected another array element" end
    p.stack[p.sp] = nil; p.sp = p.sp - 1; p.has_next, p.nxt = true, top
  elseif ch == "}" then
    if p.sp == 0 then return "Unmatched '}'" end
    if p.has_next then
      if kind(top) ~= "string" then return "Objects must consist of key:value pairs" end
      oset(p.stack[p.sp - 1], top, p.nxt); p.stack[p.sp] = nil; p.sp = p.sp - 1; p.has_next, p.nxt = false, nil
    else
      if kind(top) ~= "object" then return "Unmatched '}'" end
      if #top.k ~= 0 then return "Expected another key-value pair" end
    end
    local o = p.stack[p.sp]; p.stack[p.sp] = nil; p.sp = p.sp - 1; p.has_next, p.nxt = true, o
  end
end
-- advance line/column over s[a..b] (scan(): column++, a newline starts line+1 at column 0)
local function adv(p, s, a, b)
  if a == b then
    if s:byte(a) == 10 then p.line = p.line + 1; p.col = 0 else p.col = p.col + 1 end
    return
  end
  -- (only s[a..b] is searched: a find to the end of a long one-line text would make parsing quadratic)
  local seg = s:sub(a, b)
  local q, lastnl = 1, nil
  while true do
    local nl = seg:find("\n", q, true)
    if not nl then break end
    p.line = p.line + 1; lastnl = nl; q = nl + 1
  end
  if lastnl then p.col = #seg - lastnl else p.col = p.col + #seg end
end
local STRUCT = { [91] = true, [44] = true, [93] = true, [123] = true, [58] = true, [125] = true }
local WS = { [32] = true, [9] = true, [13] = true, [10] = true }
-- one scan() step at position i: -> new position, msg ("OK" or an error) , value
local function scan_at(p, s, i, n)
  local st = p.st
  -- An RS starts a new text. After whitespace jq silently drops an unfinished container.
  if p.seq and s:byte(i) == 30 then
    adv(p, s, i, i)
    if p.sp > 0 and p.last_ws then reset(p) end
    local numeric = p.sp == 0 and p.toklen > 0 and st == NORMAL and not concat(p.tok):match("^[tfn]")
    if numeric then return i + 1, "Potentially truncated top-level numeric value", nil, true end
    if p.sp > 0 or p.toklen > 0 then return i + 1, "Truncated value", nil, true end
    if st ~= NORMAL then reset(p) end
    return i + 1
  end
  if st == STRING or st == ESCAPE then
    if st == ESCAPE then
      adv(p, s, i, i); p.tok[#p.tok + 1] = s:sub(i, i); p.toklen = p.toklen + 1; p.st = STRING
      return i + 1
    end
    local j = s:find(p.seq and '["\\\30]' or '["\\]', i)
    if not j then
      adv(p, s, i, n); p.tok[#p.tok + 1] = s:sub(i, n); p.toklen = p.toklen + (n - i + 1); return n + 1
    end
    if j > i then adv(p, s, i, j - 1); p.tok[#p.tok + 1] = s:sub(i, j - 1); p.toklen = p.toklen + (j - i) end
    if s:byte(j) == 30 then return j end
    adv(p, s, j, j)
    if s:byte(j) == 92 then p.tok[#p.tok + 1] = "\\"; p.toklen = p.toklen + 1; p.st = ESCAPE; return j + 1 end
    local msg = found_string(p)
    if msg then return j + 1, msg end
    p.st = NORMAL
    local done, v = check_done(p)
    if done then return j + 1, "OK", v end
    return j + 1
  end
  local c = s:byte(i)
  if not WS[c] and not STRUCT[c] and c ~= 34 then
    -- a run of literal characters (none of them a newline)
    local j = s:find(p.seq and '[ \t\r\n"%[%]{}:,\30]' or '[ \t\r\n"%[%]{}:,]', i) or n + 1
    adv(p, s, i, j - 1); p.tok[#p.tok + 1] = s:sub(i, j - 1); p.toklen = p.toklen + (j - i)
    p.last_ws = false
    return j
  end
  adv(p, s, i, i)
  p.last_ws = WS[c] or false
  local answer, out
  local msg = check_literal(p)
  if msg then return i + 1, msg end
  local done, v = check_done(p)
  if done then answer, out = "OK", v end
  if c == 34 then p.st = STRING
  elseif STRUCT[c] then
    msg = token(p, string.char(c))
    if msg then return i + 1, msg end
  end
  done, v = check_done(p)
  if done then answer, out = "OK", v end
  return i + 1, answer, out
end
-- Recursive descent for a complete array or object. The state machine handles incomplete input
-- (FAST_SHORT) and supplies the diagnostic for invalid input (FAST_BAD).
local FAST_SHORT, FAST_BAD = {}, {}
-- the first non-blank at or after j (a byte above 32 is its own answer: compact JSON has no blanks)
local function skip(s, j)
  local b = s:byte(j)
  if b == 32 then j = j + 1; b = s:byte(j) end
  if not b then error(FAST_SHORT, 0) end
  if b > 32 then return j, b end
  j = s:find("[^ \t\r\n]", j)
  if not j then error(FAST_SHORT, 0) end
  return j, s:byte(j)
end
local function fast_value(s, i, depth)
  local c
  i, c = skip(s, i)
  if c == 34 then
    -- (a body without escapes or control characters is the string itself)
    local body, q = s:match('^"([^"\\\0-\31]*)"()', i)
    if body then return sanitize_utf8(body), q end
    local j = i + 1
    while true do
      q = s:find('["\\]', j)
      if not q then error(FAST_SHORT, 0) end
      if s:byte(q) == 34 then
        local str = decode_jstr(s:sub(i + 1, q - 1))
        if not str then error(FAST_BAD, 0) end
        return str, q + 1
      end
      j = q + 2
    end
  elseif c == 91 then
    if depth >= MAX_PARSING_DEPTH then error(FAST_BAD, 0) end
    local arr = newarr()
    local j, d = skip(s, i + 1)
    if d == 93 then return arr, j + 1 end
    local na = 0
    while true do
      local v
      v, j = fast_value(s, j, depth + 1)
      na = na + 1; arr[na] = v
      j, d = skip(s, j)
      if d == 93 then return arr, j + 1 end
      if d ~= 44 then error(FAST_BAD, 0) end
      j = j + 1
    end
  elseif c == 123 then
    if depth >= MAX_PARSING_DEPTH then error(FAST_BAD, 0) end
    local obj = newobj()
    local ok_, ov, nk = obj.k, obj.v, 0
    local j, d = skip(s, i + 1)
    if d == 125 then return obj, j + 1 end
    while true do
      if d ~= 34 then error(FAST_BAD, 0) end
      -- Read a simple ASCII key and the following colon together.
      local key, colon = s:match('^"([a-zA-Z0-9_]+)"():', j)
      if key then j = colon
      else
        key, j = fast_value(s, j, depth + 1)
        j, d = skip(s, j)
        if d ~= 58 then error(FAST_BAD, 0) end
      end
      local v
      v, j = fast_value(s, j + 1, depth + 1)
      -- (oset: a repeated key keeps its first place)
      if ov[key] == nil then nk = nk + 1; ok_[nk] = key end
      ov[key] = v
      j, d = skip(s, j)
      if d == 125 then return obj, j + 1 end
      if d ~= 44 then error(FAST_BAD, 0) end
      j, d = skip(s, j + 1)
    end
  elseif c == 93 or c == 125 or c == 44 or c == 58 then error(FAST_BAD, 0)
  else
    -- A delimiter confirms that these digits are the entire token.
    if c >= 48 and c <= 57 then
      local digits, stop = s:match("^(%d+)()[,}%]]", i)
      if digits and #digits <= 15 and (c ~= 48 or #digits == 1) then
        return setmetatable({ v = tonumber(digits) + 0.0, lit = digits }, LNUM), stop
      end
    end
    local j = s:find('[ \t\r\n"%[%]{}:,]', i)
    if not j then error(FAST_SHORT, 0) end
    local v = literal_value(s:sub(i, j - 1))
    if v == nil then error(FAST_BAD, 0) end
    return v, j
  end
end
function Parser:next()
  if self.eof or not self.buf then return nil end
  if self.st == NORMAL and self.sp == 0 and self.toklen == 0 and not self.has_next and self.bom ~= 0xff and not self.seq then
    local s, i = self.buf, self.pos
    local j = s:find("[^ \t\r\n]", i)
    local c = j and s:byte(j)
    if c == 91 or c == 123 then
      local ok, v, e = pcall(fast_value, s, j, 0)
      if ok then
        -- Consume a final newline with its record to avoid a second parser call per JSON line.
        if e == #s and s:byte(e) == 10 then
          adv(self, s, i, e); self.pos = e + 1; self.last_ws = true
        else
          adv(self, s, i, e - 1); self.pos = e; self.last_ws = false
        end
        return v
      end
      if v ~= FAST_SHORT and v ~= FAST_BAD then error(v, 0) end
    end
  end
  if self.bom == 0xff then perr("Malformed BOM") end
  local s, n = self.buf, self.blen
  local i = self.pos
  local nested = not self.seq
  while i <= n do
    if self.st == WAITING then
      -- (--seq: text before the first RS is abandoned)
      if self.seq and s:byte(i) == 30 then self.st = NORMAL end
      adv(self, s, i, i); i = i + 1
    else
      -- Complete containers within a large value can still use recursive descent.
      -- After a short read, avoid retrying at each deeper level of the same piece.
      if nested and self.sp > 0 and self.st == NORMAL and not self.has_next and self.toklen == 0 then
        local c = s:byte(i)
        if c == 91 or c == 123 then
          local ok, v, e = pcall(fast_value, s, i, self.sp)
          if ok then
            adv(self, s, i, e - 1); i = e
            self.has_next, self.nxt, self.last_ws = true, v, false
            goto continue
          end
          if v ~= FAST_SHORT and v ~= FAST_BAD then error(v, 0) end
          nested = false
        end
      end
      local ni, msg, v, seqwarn = scan_at(self, s, i, n)
      i = ni
      if msg == "OK" then self.pos = i; return v end
      if seqwarn then
        local e = msg .. " at line " .. self.line .. ", column " .. self.col
        reset(self)
        self.pos = i
        error({ parse = e, seqwarn = true }, 0)
      end
      if msg then
        local e = msg .. " at line " .. self.line .. ", column " .. self.col
        reset(self)
        -- (--seq: no error is fatal; jq's message says it waits for an RS, but its reset after the message takes
        -- parsing back up at the next character)
        if self.seq then
          self.pos = i
          error({ parse = e .. " (need RS to resync)", seqwarn = true }, 0)
        end
        -- jq throws the rest of this buffer away
        self.buf, self.pos, self.blen = nil, 1, 0
        perr(e)
      end
    end
    ::continue::
  end
  self.pos = i
  if self.partial then return nil end
  -- at EOF
  self.eof = true
  local function fail(fmt_msg)
    local e = fmt_msg .. " at line " .. self.line .. ", column " .. self.col
    reset(self); self.st = WAITING
    -- (--seq: a truncated last text is a warning)
    if self.seq then error({ parse = e, seqwarn = true }, 0) end
    perr(e)
  end
  if self.st == WAITING then
    error({ parse = "Unfinished abandoned text at EOF at line " .. self.line .. ", column " .. self.col, seqwarn = self.seq }, 0)
  end
  if self.st ~= NORMAL then fail("Unfinished string at EOF") end
  -- (--seq: a number at the very end may be cut short; a bad literal is reported first)
  local num = self.seq and self.sp == 0 and self.toklen > 0 and not concat(self.tok):match("^[tfn]")
  local msg = check_literal(self)
  if msg then fail(msg .. " at EOF") end
  if num then
    local e = "Potentially truncated top-level numeric value at EOF at line " .. self.line .. ", column " .. self.col
    reset(self)
    error({ parse = e, seqwarn = true }, 0)
  end
  if self.sp ~= 0 then fail("Unfinished JSON term at EOF") end
  if self.has_next then local v = self.nxt; self.has_next, self.nxt = false, nil; return v end
  return nil
end
-- iterator over the values in a whole text: for v in jq.parse_json_stream(text) do ... end (raises {parse=})
function M.parse_json_stream(s)
  local p = M.new_parser()
  p:set_buf(s, false)
  return function() return p:next() end
end
-- jv_parse_sized: exactly one value; errors carry " (while parsing '...')"
function M.parse_json(s)
  local p = M.new_parser()
  p:set_buf(s, false)
  local ok, v = pcall(p.next, p)
  local msg
  if not ok then msg = type(v) == "table" and v.parse or tostring(v)
  elseif v == nil then msg = "Expected JSON value"
  else
    local ok2, v2 = pcall(p.next, p)
    if not ok2 then msg = type(v2) == "table" and v2.parse or tostring(v2)
    elseif v2 ~= nil then msg = "Unexpected extra JSON values" end
  end
  if msg then perr(msg .. " (while parsing '" .. s:match("^[^%z]*") .. "')") end
  return v
end
---------------------------------------------------------------------------------------------------------------
-- values -> JSON text
---------------------------------------------------------------------------------------------------------------
local esc_out = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t", ["\r"] = "\\r", ["\b"] = "\\b", ["\f"] = "\\f" }
local function esc_char(c) return esc_out[c] or fmt("\\u%04x", c:byte()) end
local function quote(s, ascii)
  s = s:gsub('[%z\1-\31"\\\127]', esc_char)
  if ascii and s:find("[\128-\255]") then
    s = s:gsub(utf8.charpattern, function(ch)
      local cp = utf8.codepoint(ch)
      if cp < 0x80 then return ch end
      if cp >= 0x10000 then
        cp = cp - 0x10000
        return fmt("\\u%04x\\u%04x", 0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF))
      end
      return fmt("\\u%04x", cp)
    end)
  end
  return '"' .. s .. '"'
end
M.quote = quote

local function sorted_keys(o)
  local ks = {}
  for i, k in ipairs(o.k) do ks[i] = k end
  table.sort(ks)
  return ks
end

-- opts.color: escape sequences from M.colors; jq's layout: each token is coloured and reset on its own
local RESET = "\27[0m"
local function cdump(v, opts, out, level)
  local k, col = kind(v), opts.color
  if k == "null" then out[#out + 1] = col[1] .. "null" .. RESET
  elseif k == "boolean" then out[#out + 1] = (v and col[3] .. "true" or col[2] .. "false") .. RESET
  elseif k == "number" then out[#out + 1] = col[4] .. numstr(v) .. RESET
  elseif k == "string" then out[#out + 1] = col[5] .. quote(v, opts.ascii) .. RESET
  else
    local c = k == "array" and col[6] or col[7]
    local pretty = opts.pretty or opts.tab or (opts.indent or 2) > 0
    local unit = opts.tab and "\t" or string.rep(" ", opts.indent or 2)
    local items = (k == "array") and v or (opts.sort and sorted_keys(v) or v.k)
    if #items == 0 then out[#out + 1] = c .. ((k == "array") and "[]" or "{}") .. RESET; return end
    out[#out + 1] = c .. ((k == "array") and "[" or "{") .. RESET
    for i = 1, #items do
      if i > 1 then out[#out + 1] = c .. "," .. RESET end
      if pretty then out[#out + 1] = "\n" .. string.rep(unit, level + 1) end
      if k == "array" then cdump(items[i], opts, out, level + 1)
      else
        out[#out + 1] = col[8] .. quote(items[i], opts.ascii) .. RESET .. c .. ":" .. RESET .. (pretty and " " or "")
        cdump(v.v[items[i]], opts, out, level + 1)
      end
    end
    if pretty then out[#out + 1] = "\n" .. string.rep(unit, level) end
    out[#out + 1] = c .. ((k == "array") and "]" or "}") .. RESET
  end
end
-- opts: indent (number of spaces, 0 = compact), pretty (line breaks even with indent 0), tab, sort, ascii (bools)
function M.dump(v, opts)
  opts = opts or { indent = 0 }
  local out, n = {}, 0
  if opts.color then cdump(v, opts, out, 0); return concat(out) end
  local ascii, sort = opts.ascii, opts.sort
  local pretty = opts.pretty or opts.tab or (opts.indent or 2) > 0
  local unit = opts.tab and "\t" or string.rep(" ", opts.indent or 2)
  local colon = pretty and ": " or ":"
  -- line starts per level, and quoted keys with their colon: built once per dump
  local nl, kq = {}, {}
  local function rec(v, level)
    local t = type(v)
    if t == "string" then n = n + 1; out[n] = quote(v, ascii); return end
    if t == "number" then n = n + 1; out[n] = fmt_double(v); return end
    if t == "boolean" then n = n + 1; out[n] = v and "true" or "false"; return end
    if v == NULL then n = n + 1; out[n] = "null"; return end
    local mt = getmetatable(v)
    if mt == LNUM then n = n + 1; out[n] = v.lit or fmt_double(v.v); return end
    local isarr = mt == ARR
    if not isarr and mt ~= OBJ then error("jq internal: bad value " .. tostring(v)) end
    local items = isarr and v or (sort and sorted_keys(v) or v.k)
    local cnt = #items
    if cnt == 0 then n = n + 1; out[n] = isarr and "[]" or "{}"; return end
    n = n + 1; out[n] = isarr and "[" or "{"
    local ind, ind0
    if pretty then
      ind = nl[level + 1]
      if not ind then ind = "\n" .. string.rep(unit, level + 1); nl[level + 1] = ind end
      ind0 = nl[level]
      if not ind0 then ind0 = "\n" .. string.rep(unit, level); nl[level] = ind0 end
    end
    if isarr then
      for i = 1, cnt do
        if i > 1 then n = n + 1; out[n] = "," end
        if ind then n = n + 1; out[n] = ind end
        rec(v[i], level + 1)
      end
    else
      local vals = v.v
      for i = 1, cnt do
        if i > 1 then n = n + 1; out[n] = "," end
        if ind then n = n + 1; out[n] = ind end
        local key = items[i]
        local q = kq[key]
        if not q then q = quote(key, ascii) .. colon; kq[key] = q end
        n = n + 1; out[n] = q
        rec(vals[key], level + 1)
      end
    end
    if ind0 then n = n + 1; out[n] = ind0 end
    n = n + 1; out[n] = isarr and "]" or "}"
  end
  rec(v, 0)
  return concat(out, "", 1, n)
end
local function tojson(v) return M.dump(v, { indent = 0 }) end

-- error-message form of a value: jq 1.8 jv_dump_string_trunc into a 30-byte buffer (a long string is first cut to
-- 30 codepoints; the dump keeps its closing delimiter and never ends inside a UTF-8 sequence)
local TRUNC = 30
local function trunc(v)
  if type(v) == "string" and #v > TRUNC then
    local b = utf8.len(v) and utf8.offset(v, TRUNC + 1)
    if b then v = v:sub(1, b - 1) end
  end
  local s = tojson(v)
  if #s <= TRUNC - 1 then return s end
  local c = s:sub(1, 1)
  local delim = (c == '"' and '"') or (c == "[" and "]") or (c == "{" and "}") or ""
  local l = TRUNC - (delim ~= "" and 5 or 4)
  local q, seen = l + 1, 1
  while q > 1 and (s:byte(q) & 0xC0) == 0x80 do q = q - 1; seen = seen + 1 end
  local c0 = s:byte(q)
  local len = c0 < 0x80 and 1 or (c0 >= 0xC2 and c0 < 0xE0) and 2 or (c0 >= 0xE0 and c0 < 0xF0) and 3 or (c0 >= 0xF0 and c0 < 0xF5) and 4 or 0
  if len ~= 0 and len - seen >= 0 then l = q - 1 end
  return s:sub(1, l) .. "..." .. delim
end
local function tdesc(v) return kind(v) .. " (" .. trunc(v) .. ")" end
-- jq 1.8 jv_number_negate: a literal stays a literal (decNumberMinus; minus zero is zero)
local function negate(v)
  if type(v) == "table" and getmetatable(v) == LNUM then
    if not v.lit then return -v.v end
    local l = v.lit
    if not l:find("[1-9]") then return setmetatable({ v = 0.0, lit = l:gsub("^%-", "") }, LNUM) end
    l = l:sub(1, 1) == "-" and l:sub(2) or "-" .. l
    return setmetatable({ v = -v.v, lit = l }, LNUM)
  end
  if type(v) ~= "number" then err(tdesc(v) .. " cannot be negated") end
  return -v
end
M.negate = negate

---------------------------------------------------------------------------------------------------------------
-- ordering, equality
---------------------------------------------------------------------------------------------------------------
local korder = { null = 1, boolean = 2, number = 4, string = 5, array = 6, object = 7 }
-- exact order of two decimal strings (jq 1.7 compares two number literals with decNumberCompare, so
-- 9007199254740992 and 9007199254740993 differ although their doubles are equal)
local function decnorm(s)
  local sign, int, frac, exp = s:match("^(-?)(%d*)%.?(%d*)[eE]?([-+]?%d*)$")
  if not sign then return nil end
  local d = (int .. frac):gsub("^0+", "")
  local e = (tonumber(exp ~= "" and exp or "0") or 0) - #frac
  local t = #d - #(d:gsub("0+$", "")); d = d:sub(1, #d - t); e = e + t
  if d == "" then return 0, 0, "" end
  return sign == "-" and -1 or 1, e + #d, d
end
local function deccmp(x, y)
  local sx, ax, dx = decnorm(x)
  local sy, ay, dy = decnorm(y)
  if not sx or not sy then return 0 end
  if sx ~= sy then return sx < sy and -1 or 1 end
  if sx == 0 then return 0 end
  local c
  if ax ~= ay then c = ax < ay and -1 or 1
  else
    local n = math.max(#dx, #dy); dx = dx .. string.rep("0", n - #dx); dy = dy .. string.rep("0", n - #dy)
    c = dx < dy and -1 or (dx > dy and 1 or 0)
  end
  return sx * c
end
-- jvp_number_cmp: two literals compare by their decimals (9007199254740993 > 9007199254740992 although the
-- doubles are equal); anything else, a computed number included, by the doubles
local function numcmp(a, b)
  local x, y = num(a), num(b)
  if x == y and type(a) == "table" and type(b) == "table" then
    local la, lb = a.lit, b.lit
    if la == lb then return 0 end
    if la and lb then return deccmp(la, lb) end
    if la == false then return x > 0 and 1 or -1 end
    return y > 0 and -1 or 1
  end
  if x < y then return -1 elseif x == y then return 0 end
  return 1
end
local function cmp(a, b)
  local ka, kb = kind(a), kind(b)
  local oa, ob = korder[ka], korder[kb]
  if ka == "boolean" then oa = a and 3 or 2 end
  if kb == "boolean" then ob = b and 3 or 2 end
  if oa ~= ob then return oa < ob and -1 or 1 end
  if ka == "number" then
    -- jv_cmp: a NaN compares as null (below every number, NaN included)
    local x, y = num(a), num(b)
    if x ~= x then return -1 elseif y ~= y then return 1 end
    return numcmp(a, b)
  elseif ka == "string" then return a < b and -1 or (a > b and 1 or 0)
  elseif ka == "array" then
    for i = 1, math.max(#a, #b) do
      if a[i] == nil then return -1 elseif b[i] == nil then return 1 end
      local c = cmp(a[i], b[i]); if c ~= 0 then return c end
    end
    return 0
  elseif ka == "object" then
    local sa, sb = sorted_keys(a), sorted_keys(b)
    local c = cmp(newarr(sa), newarr(sb)); if c ~= 0 then return c end
    for _, key in ipairs(sa) do
      c = cmp(a.v[key], b.v[key]); if c ~= 0 then return c end
    end
    return 0
  end
  return 0
end
M.cmp = cmp
-- jv_equal: like jv_cmp, except that numbers use jvp_number_cmp alone (nan == nan is false) and an array or object
-- is equal to itself (jv_identical: [nan] as $x | $x == $x is true)
local function equal(a, b)
  if rawequal(a, b) and type(a) == "table" and getmetatable(a) ~= LNUM then return true end
  local ka, kb = kind(a), kind(b)
  if ka ~= kb then return false end
  if ka == "number" then return numcmp(a, b) == 0
  elseif ka == "array" then
    if #a ~= #b then return false end
    for i = 1, #a do if not equal(a[i], b[i]) then return false end end
    return true
  elseif ka == "object" then
    if #a.k ~= #b.k then return false end
    for _, key in ipairs(a.k) do
      local y = b.v[key]
      if y == nil or not equal(a.v[key], y) then return false end
    end
    return true
  end
  return a == b
end
M.equal = equal

-- jv_sort: glibc's qsort (a top-down merge sort since glibc 2.39) with jq's comparator (key order, then the
-- original index). Done by hand: the comparator is not a strict order when NaN is involved (jv_cmp: nan < nan),
-- which table.sort rejects, and the merge order then decides the result.
local function msort(items, cmpf)
  local n = #items
  if n < 2 then return items end
  local tmp = {}
  local function rec(lo, cnt)
    if cnt <= 1 then return end
    local n1 = cnt // 2
    local n2 = cnt - n1
    rec(lo, n1); rec(lo + n1, n2)
    local i, j, o = lo, lo + n1, 1
    local iend, jend = lo + n1, lo + cnt
    while i < iend and j < jend do
      if cmpf(items[i], items[j]) <= 0 then tmp[o] = items[i]; i = i + 1 else tmp[o] = items[j]; j = j + 1 end
      o = o + 1
    end
    while i < iend do tmp[o] = items[i]; i = i + 1; o = o + 1 end
    -- the rest of the right run is already in place
    for x = 1, o - 1 do items[lo + x - 1] = tmp[x] end
  end
  rec(1, n)
  return items
end
-- stable sort of values
local function sort_values(list)
  local ent = {}
  for i = 1, #list do ent[i] = { list[i], i } end
  msort(ent, function(x, y) local c = cmp(x[1], y[1]); if c ~= 0 then return c end return x[2] - y[2] end)
  local r = newarr()
  for i = 1, #ent do r[i] = ent[i][1] end
  return r
end

---------------------------------------------------------------------------------------------------------------
-- arithmetic
---------------------------------------------------------------------------------------------------------------
local function deepmerge(a, b)
  local r = ocopy(a)
  for _, key in ipairs(b.k) do
    local x, y = r.v[key], b.v[key]
    if x ~= nil and kind(x) == "object" and kind(y) == "object" then oset(r, key, deepmerge(x, y)) else oset(r, key, y) end
  end
  return r
end
local function split_str(s, sep)
  local r = newarr()
  if s == "" then return r end
  if sep == "" then
    for _, c in utf8.codes(s) do r[#r + 1] = utf8.char(c) end
    return r
  end
  local i = 1
  while true do
    local a, b = s:find(sep, i, true)
    if not a then r[#r + 1] = s:sub(i); break end
    r[#r + 1] = s:sub(i, a - 1); i = b + 1
  end
  return r
end
local function arith(op, a, b)
  local ka, kb = kind(a), kind(b)
  if op == "+" then
    if ka == "null" then return b elseif kb == "null" then return a end
    if ka == kb then
      if ka == "number" then return num(a) + num(b)
      elseif ka == "string" then return a .. b
      elseif ka == "array" then local r = acopy(a); for i = 1, #b do r[#r + 1] = b[i] end; return r
      elseif ka == "object" then local r = ocopy(a); for _, key in ipairs(b.k) do oset(r, key, b.v[key]) end; return r end
    end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be added")
  elseif op == "-" then
    if ka == "number" and kb == "number" then return num(a) - num(b) end
    if ka == "array" and kb == "array" then
      local r = newarr()
      for i = 1, #a do
        local keep = true
        for j = 1, #b do if equal(a[i], b[j]) then keep = false break end end
        if keep then r[#r + 1] = a[i] end
      end
      return r
    end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be subtracted")
  elseif op == "*" then
    if ka == "number" and kb == "number" then return num(a) * num(b) end
    if (ka == "string" and kb == "number") or (ka == "number" and kb == "string") then
      local s, n = a, num(b)
      if ka == "number" then s, n = b, num(a) end
      if n < 0 or n ~= n then return NULL end
      -- jv_string_repeat: an int count, the result under INT_MAX less half a string header
      n = n >= 2^31 - 1 and 2^31 - 1 or floor(n)
      if #s * n >= 2^31 - 1 - 8 then err("Repeat string result too long") end
      return string.rep(s, n)
    end
    if ka == "object" and kb == "object" then return deepmerge(a, b) end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be multiplied")
  elseif op == "/" then
    if ka == "number" and kb == "number" then
      if num(b) == 0 then err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be divided because the divisor is zero") end
      return num(a) / num(b)
    end
    if ka == "string" and kb == "string" then return split_str(a, b) end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be divided")
  elseif op == "%" then
    if ka == "number" and kb == "number" then
      local x, y = num(a), num(b)
      if x ~= x or y ~= y then return 0 / 0 end
      local function toint(z)
        if z ~= z then return 0 end
        if z >= 2^63 then return math.maxinteger elseif z < -2^63 then return math.mininteger end
        return math.tointeger(z >= 0 and floor(z) or -floor(-z))
      end
      local xi, yi = toint(x), toint(y)
      if yi == 0 then err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be divided (remainder) because the divisor is zero") end
      if yi == -1 then return 0.0 end
      return math.fmod(xi, yi) + 0.0
    end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be divided (remainder)")
  end
end

---------------------------------------------------------------------------------------------------------------
-- indexing and paths
---------------------------------------------------------------------------------------------------------------
local function strlen(s) return utf8.len(s) or #s end
-- codepoint-based substring, 0-based [i, j)
local function usub(s, i, j)
  local n = strlen(s)
  if i >= j then return "" end
  local bi = utf8.offset(s, i + 1) or #s + 1
  local bj = (j >= n) and #s + 1 or (utf8.offset(s, j + 1) or #s + 1)
  return s:sub(bi, bj - 1)
end
-- jq 1.7.1 jv_aux.c: jv_get, jv_set, jv_setpath, jv_getpath, jv_delpaths. Numeric indices are clamped to the C int
-- range and truncated toward zero ((int)d): .[-0.5] is .[0], .[-1.5] is .[-1].
local INT_MAX, INT_MIN = 2147483647, -2147483648
local function ctrunc(d) if d >= 0 then return floor(d) end return -floor(-d) end
-- key: the {"start", "end"} object; -> start, end (0-based, [s, e))
local function parse_slice(len, key)
  local s, e = key.v.start, key.v["end"]
  if s == NULL then s = 0.0 end
  if e == NULL then e = len + 0.0 end
  if s == nil or e == nil or kind(s) ~= "number" or kind(e) ~= "number" then
    err("Array/string slice indices must be integers")
  end
  local ds, de = num(s), num(e)
  if ds ~= ds then ds = 0 end
  if ds < 0 then ds = ds + len end
  if ds < 0 then ds = 0 end
  if ds > len then ds = len end
  local start = ds > INT_MAX and INT_MAX or ctrunc(ds)
  if de ~= de then de = len end
  if de < 0 then de = de + len end
  if de < 0 then de = start end
  local en = de > INT_MAX and INT_MAX or ctrunc(de)
  if en > len then en = len end
  -- start rounds down, end rounds up
  if en < len and en < de then en = en + 1 end
  if en < start then en = start end
  return start, en
end
local function index(v, key)
  local kv, kk = kind(v), kind(key)
  if kv == "object" and kk == "string" then local r = v.v[key]; if r == nil then return NULL end return r end
  if kv == "array" and kk == "number" then
    local d = num(key)
    if d ~= d then return NULL end
    if d < INT_MIN then d = INT_MIN elseif d > INT_MAX then d = INT_MAX end
    local n = ctrunc(d)
    if n < 0 then n = #v + n end
    if n < 0 then return NULL end
    local r = v[n + 1]; if r == nil then return NULL end return r
  end
  if (kv == "array" or kv == "string") and kk == "object" then
    local f, t = parse_slice(kv == "string" and strlen(v) or #v, key)
    if kv == "string" then return usub(v, f, t) end
    local r = newarr(); for i = f + 1, t do r[#r + 1] = v[i] end; return r
  end
  -- jv_array_indexes
  if kv == "array" and kk == "array" then
    local r = newarr()
    for ai = 1, #v do
      local idx = -1
      for bi = 1, #key do
        local x = v[ai + bi - 1]
        if x == nil or not equal(x, key[bi]) then idx = -1
        elseif bi == 1 and idx == -1 then idx = ai - 1 end
      end
      if idx > -1 then r[#r + 1] = idx + 0.0 end
    end
    return r
  end
  if kv == "null" and (kk == "string" or kk == "number" or kk == "object") then return NULL end
  err("Cannot index " .. kv .. " with " .. kk .. " (" .. trunc(key) .. ")")
end
M.index = index

-- jv_array_set index checks (Debian's jq 1.7.1 carries the "Array index too large" limit)
local function array_slot(len, k)
  local d = num(k)
  if d ~= d then err("Cannot set array element at NaN index") end
  if d < INT_MIN then d = INT_MIN elseif d > INT_MAX then d = INT_MAX end
  local idx = ctrunc(d)
  if idx < 0 then idx = len + idx end
  if idx < 0 then err("Out of bounds negative array index") end
  if idx > (INT_MAX >> 2) then err("Array index too large") end
  return idx
end
local function jv_set(t, k, v)
  local kt, kk = kind(t), kind(k)
  local isnull = kt == "null"
  if kk == "string" and (kt == "object" or isnull) then
    local r = isnull and newobj() or ocopy(t); oset(r, k, v); return r
  elseif kk == "number" and (kt == "array" or isnull) then
    local r = isnull and newarr() or acopy(t)
    local idx = array_slot(#r, k)
    for j = #r + 1, idx do r[j] = NULL end
    r[idx + 1] = v
    return r
  elseif kk == "object" and (kt == "array" or isnull) then
    if isnull then t = newarr() end
    local f, e = parse_slice(#t, k)
    if kind(v) ~= "array" then err("A slice of an array can only be assigned another array") end
    local r = newarr()
    for j = 1, f do r[#r + 1] = t[j] end
    for j = 1, #v do r[#r + 1] = v[j] end
    for j = e + 1, #t do r[#r + 1] = t[j] end
    return r
  elseif kk == "object" and kt == "string" then err("Cannot update string slices")
  end
  err("Cannot update field at " .. kk .. " index of " .. kt)
end
-- the errors jv_set(root, key, null) raises before jv_setpath descends (non-slice keys)
local function set_check(t, k)
  local kt, kk = kind(t), kind(k)
  if kk == "string" and (kt == "object" or kt == "null") then return end
  if kk == "number" and (kt == "array" or kt == "null") then array_slot(kt == "null" and 0 or #t, k); return end
  err("Cannot update field at " .. kk .. " index of " .. kt)
end
local function setpath(v, path, i, newv)
  if i > #path then return newv end
  local key = path[i]
  if kind(key) == "object" then return jv_set(v, key, setpath(index(v, key), path, i + 1, newv)) end
  local sub = index(v, key)
  set_check(v, key)
  return jv_set(v, key, setpath(sub, path, i + 1, newv))
end
local function getpath(v, path)
  for i = 1, #path do v = index(v, path[i]) end
  return v
end
-- jv_dels: delete the (sorted) keys of one container
local function jv_dels(t, keys)
  local kt = kind(t)
  if kt == "null" or #keys == 0 then return t end
  if kt == "array" then
    local neg, nonneg, starts, ends = {}, {}, {}, {}
    for _, key in ipairs(keys) do
      local kk = kind(key)
      if kk == "number" then
        if num(key) < 0 then neg[#neg + 1] = key else nonneg[#nonneg + 1] = key end
      elseif kk == "object" then
        local s, e = parse_slice(#t, key); starts[#starts + 1] = s; ends[#ends + 1] = e
      else err("Cannot delete " .. kk .. " element of array") end
    end
    local function cint(key)
      local d = num(key)
      if d ~= d then return INT_MIN end
      if d < INT_MIN then d = INT_MIN elseif d > INT_MAX then d = INT_MAX end
      return ctrunc(d)
    end
    local r, len, ni, pi = newarr(), #t, 1, 1
    for i = 0, len - 1 do
      local del = false
      while ni <= #neg do
        local delidx = len + cint(neg[ni])
        if i == delidx then del = true end
        if i < delidx then break end
        ni = ni + 1
      end
      while pi <= #nonneg do
        local delidx = cint(nonneg[pi])
        if i == delidx then del = true end
        if i < delidx then break end
        pi = pi + 1
      end
      for s = 1, #starts do if not del and starts[s] <= i and i < ends[s] then del = true end end
      if not del then r[#r + 1] = t[i + 1] end
    end
    return r
  elseif kt == "object" then
    local r = ocopy(t)
    for _, key in ipairs(keys) do
      if kind(key) ~= "string" then err("Cannot delete " .. kind(key) .. " field of object") end
      odel(r, key)
    end
    return r
  end
  err("Cannot delete fields from " .. kt)
end
local function delpaths_sorted(obj, paths, start, from, to)
  local delkeys = {}
  local i = from
  while i <= to do
    local key = paths[i][start]
    local delkey = #paths[i] == start
    -- (a key equals itself, NaN too: jv_identical)
    local j = i + 1
    while j <= to and equal(key, paths[j][start]) do j = j + 1 end
    if delkey then delkeys[#delkeys + 1] = key
    else
      local sub = index(obj, key)
      if sub ~= NULL then obj = jv_set(obj, key, delpaths_sorted(sub, paths, start + 1, i, j - 1)) end
    end
    i = j
  end
  return jv_dels(obj, delkeys)
end
local function delpaths(v, paths)
  local ps = sort_values(paths)
  for i = 1, #ps do
    if kind(ps[i]) ~= "array" then err("Path must be specified as array, not " .. kind(ps[i])) end
  end
  if #ps == 0 then return v end
  if #ps[1] == 0 then return NULL end
  return delpaths_sorted(v, ps, 1, 1, #ps)
end
-- path mode: a value that is not a path (a literal, a constructed array...) travels as a BADP marker; going further
-- into it is jq's "near attempt to ..." error, ending with it the "with result" one (paths_of)
local BADP = { __name = "jq.badpath" }
local function badpath(p) return type(p) == "table" and getmetatable(p) == BADP end
local function pathapp(p, key)
  if not p then return nil end
  if badpath(p) then err("Invalid path expression near attempt to access element " .. trunc(key) .. " of " .. trunc(p.bad)) end
  local r = newarr(); for i = 1, #p do r[i] = p[i] end; r[#r + 1] = key; return r
end
local function pathiter(p, v)
  if badpath(p) then err("Invalid path expression near attempt to iterate through " .. trunc(v)) end
end

---------------------------------------------------------------------------------------------------------------
-- lexer
---------------------------------------------------------------------------------------------------------------
local keywords = { ["def"] = 1, ["if"] = 1, ["then"] = 1, ["elif"] = 1, ["else"] = 1, ["end"] = 1, ["as"] = 1,
  ["reduce"] = 1, ["foreach"] = 1, ["try"] = 1, ["catch"] = 1, ["label"] = 1, ["import"] = 1, ["include"] = 1,
  ["and"] = 1, ["or"] = 1, ["__loc__"] = 1 }
local ops = { "?//=", "?//", "//=", "|=", "+=", "-=", "*=", "/=", "%=", "==", "!=", "<=", ">=", "//", "..",
  "|", ",", "+", "-", "*", "/", "%", "=", "<", ">", "(", ")", "[", "]", "{", "}", ":", ";", "?", "." }
local function cerr(msg, pos, len) error({ compile = msg, pos = pos, len = len }, 0) end

local lex
-- string literal at s:sub(i) (s:byte(i) == '"') -> {parts = {str | {src}}}, next index
local function lex_string(s, i)
  local parts, buf, j = {}, {}, i + 1
  while true do
    local c = s:sub(j, j)
    if c == "" then cerr("syntax error, unterminated string literal", i, 1) end
    if c == '"' then
      if #buf > 0 or #parts == 0 then parts[#parts + 1] = concat(buf) end
      return parts, j + 1
    end
    if c == "\\" then
      local e = s:sub(j + 1, j + 1)
      if e == "(" then
        if #buf > 0 then parts[#parts + 1] = concat(buf); buf = {} end
        -- find the matching ')' by lexing
        local toks, endi = lex(s, j + 2, true)
        parts[#parts + 1] = { toks = toks }
        j = endi
      elseif e == "u" or esc_in[e] then
        -- jq's lexer takes a run of escapes as one token and reads it as a JSON string (surrogate pairs, lone
        -- surrogates and their messages are the JSON parser's)
        local q = j
        while true do
          if s:find('^\\["\\/bfnrt]', q) then q = q + 2
          elseif s:find("^\\u%x%x%x%x", q) then q = q + 6
          else break end
        end
        if q == j then cerr("invalid \\u escape") end
        local run = s:sub(j, q - 1)
        local ok, r = pcall(M.parse_json, '"' .. run .. '"')
        if not ok then
          if type(r) == "table" and r.parse then cerr(r.parse, j, #run) end
          error(r, 0)
        end
        buf[#buf + 1] = r
        j = q
      else cerr("invalid escape \\" .. e) end
    else
      buf[#buf + 1] = c; j = j + 1
    end
  end
end
-- tokens: {t = "num"|"str"|"ident"|"field"|"var"|"format"|"op"|"kw"|"eof", v = ..., pos = i}
lex = function(s, i, interp)
  local toks, depth = {}, 0
  i = i or 1
  while true do
    local a = s:find("[^ \t\r\n]", i)
    if not a then
      if interp then cerr("unterminated string interpolation") end
      toks[#toks + 1] = { t = "eof", pos = #s + 1 }; return toks, #s + 1
    end
    i = a
    local c = s:sub(i, i)
    if c == "#" then
      -- (jq 1.7.1: a backslash escapes the next character, a newline too)
      local q = i + 1
      while true do
        local x = s:find("[\\\n]", q)
        if not x then i = #s + 1 break end
        if s:byte(x) == 10 then i = x + 1 break end
        q = (s:byte(x + 1) == 13 and s:byte(x + 2) == 10) and x + 3 or x + 2
      end
    elseif c == '"' then
      local parts, ni = lex_string(s, i)
      toks[#toks + 1] = { t = "str", v = parts, pos = i }; i = ni
    elseif s:find("^%d", i) or s:find("^%.%d", i) then
      local lit = s:match("^%d+%.?%d*", i) or s:match("^%.%d+", i)
      local e = s:match("^[eE][-+]?%d+", i + #lit)
      if e then lit = lit .. e end
      toks[#toks + 1] = { t = "num", v = lit, pos = i }; i = i + #lit
    elseif s:find("^[%a_]", i) then
      local w = s:match("^[%a_][%w_]*", i)
      local w2 = s:match("^[%a_][%w_]*::[%a_][%w_]*", i)
      if w2 then unsupported("modules (" .. w2 .. ")") end
      toks[#toks + 1] = { t = keywords[w] and "kw" or "ident", v = w, pos = i }; i = i + #w
    elseif c == "$" then
      local w = s:match("^%$([%a_][%w_]*)", i)
      if not w then cerr("syntax error: unexpected '$'") end
      toks[#toks + 1] = { t = "var", v = w, pos = i }; i = i + 1 + #w
    elseif c == "@" then
      local w = s:match("^@([%w_]+)", i)
      if not w then cerr("syntax error: unexpected '@'") end
      toks[#toks + 1] = { t = "format", v = w, pos = i }; i = i + 1 + #w
    elseif s:find("^%.[%a_]", i) then
      local w = s:match("^%.([%a_][%w_]*)", i)
      toks[#toks + 1] = { t = "field", v = w, pos = i }; i = i + 1 + #w
    else
      local found
      for _, op in ipairs(ops) do
        if s:sub(i, i + #op - 1) == op then found = op break end
      end
      if not found then cerr("syntax error: unexpected character '" .. c .. "'") end
      if interp then
        if found == "(" then depth = depth + 1
        elseif found == ")" then
          if depth == 0 then toks[#toks + 1] = { t = "eof", pos = i }; return toks, i + 1 end
          depth = depth - 1
        end
      end
      toks[#toks + 1] = { t = "op", v = found, pos = i }; i = i + #found
    end
  end
end

---------------------------------------------------------------------------------------------------------------
-- parser -> AST
---------------------------------------------------------------------------------------------------------------
local P = {}
P.__index = P
local function parser(toks, src) return setmetatable({ toks = toks, i = 1, src = src }, P) end
-- $__loc__: {file, line} of the token
function P:loc(t)
  local line = 1
  for _ in (self.src or ""):sub(1, t.pos - 1):gmatch("\n") do line = line + 1 end
  local o = newobj(); oset(o, "file", "<top-level>"); oset(o, "line", line + 0.0)
  return o
end
function P:peek(o) return self.toks[self.i + (o or 0)] end
function P:next() local t = self.toks[self.i]; self.i = self.i + 1; return t end
function P:isop(v, o) local t = self:peek(o); return t.t == "op" and t.v == v end
function P:iskw(v, o) local t = self:peek(o); return t.t == "kw" and t.v == v end
local TOKNAME = { num = "LITERAL", str = "QQSTRING_START", ident = "IDENT", field = "FIELD", var = "BINDING", format = "FORMAT" }
local function tokdesc(t)
  if t.t == "eof" then return "end of file" end
  if TOKNAME[t.t] then return TOKNAME[t.t] end
  if t.t == "op" then return #t.v == 1 and "'" .. t.v .. "'" or '"' .. t.v .. '"' end
  return '"' .. tostring(t.v) .. '"'
end
local function toklen(t)
  if t.t == "var" then return #t.v + 1 elseif t.t == "field" or t.t == "format" then return #t.v + 1 end
  if t.t == "eof" or t.t == "str" then return 1 end
  return #tostring(t.v)
end
local function synerr(t, extra) cerr("syntax error, unexpected " .. tokdesc(t) .. (extra or ""), t.pos, toklen(t)) end
function P:expectop(v)
  local t = self:next()
  if not (t.t == "op" and t.v == v) then synerr(t, ", expecting '" .. v .. "'") end
end
function P:expectkw(v)
  local t = self:next()
  if not (t.t == "kw" and t.v == v) then synerr(t) end
end

-- pipe level: def, 'as', '|'
function P:pipe()
  if self:iskw("def") then
    local d = self:funcdef()
    local rest = self:pipe()
    return { t = "def", name = d.name, params = d.params, body = d.body, rest = rest }
  end
  local lhs = self:comma()
  if self:iskw("as") then
    self:next()
    local pats = { self:pattern() }
    while self:isop("?//") do self:next(); pats[#pats + 1] = self:pattern() end
    self:expectop("|")
    local body = self:pipe()
    if #pats == 1 then return { t = "as", src = lhs, pat = pats[1], body = body } end
    return { t = "asalt", src = lhs, pats = pats, body = body, pat = pats[1] }
  end
  if self:isop("|") then self:next(); return { t = "pipe", a = lhs, b = self:pipe() } end
  return lhs
end
function P:funcdef()
  self:expectkw("def")
  local nt = self:next()
  if nt.t ~= "ident" and nt.t ~= "kw" then cerr("syntax error: bad function name") end
  local params = {}
  if self:isop("(") then
    self:next()
    repeat
      local p = self:next()
      if p.t == "var" then params[#params + 1] = { name = p.v, var = true }
      elseif p.t == "ident" then params[#params + 1] = { name = p.v }
      else cerr("syntax error: bad parameter") end
      local more = self:isop(";"); if more then self:next() end
    until not more
    self:expectop(")")
  end
  self:expectop(":")
  local body = self:pipe()
  self:expectop(";")
  return { name = nt.v, params = params, body = body }
end
function P:pattern()
  local t = self:peek()
  if t.t == "var" then self:next(); return { t = "pvar", name = t.v } end
  if self:isop("[") then
    self:next()
    local elems = {}
    repeat elems[#elems + 1] = self:pattern(); local m = self:isop(","); if m then self:next() end until not m
    self:expectop("]")
    return { t = "parr", elems = elems }
  end
  if self:isop("{") then
    self:next()
    local entries = {}
    repeat
      local k = self:next()
      local e
      if k.t == "var" then
        e = { key = { t = "lit", v = k.v }, bind = k.v }
        if self:isop(":") then self:next(); e.pat = self:pattern() end
      elseif k.t == "ident" or k.t == "kw" then
        self:expectop(":"); e = { key = { t = "lit", v = k.v }, pat = self:pattern() }
      elseif k.t == "str" then
        self:expectop(":"); e = { key = { t = "str", parts = k.v }, pat = self:pattern() }
      elseif k.t == "op" and k.v == "(" then
        local ke = self:pipe(); self:expectop(")"); self:expectop(":")
        e = { key = ke, pat = self:pattern() }
      else synerr(k) end
      entries[#entries + 1] = e
      local m = self:isop(","); if m then self:next() end
    until not m
    self:expectop("}")
    return { t = "pobj", entries = entries }
  end
  synerr(self:peek(), ", expecting BINDING or '[' or '{'")
end
function P:comma()
  local lhs = self:alt()
  while self:isop(",") do self:next(); lhs = { t = "comma", a = lhs, b = self:alt() } end
  return lhs
end
-- '//' is right-associative and binds looser than assignment (jq 1.7.1 parser.y: %right "//" above %nonassoc
-- '=' SETPIPE ...): `.a |= empty // 2` is `(.a |= empty) // 2`
function P:alt()
  local lhs = self:assign()
  if self:isop("//") then self:next(); return { t = "alt", a = lhs, b = self:alt() } end
  return lhs
end
local assignops = { ["="] = 1, ["|="] = 1, ["+="] = 1, ["-="] = 1, ["*="] = 1, ["/="] = 1, ["%="] = 1, ["//="] = 1 }
function P:assign()
  local lhs = self:orexp()
  local t = self:peek()
  if t.t == "op" and assignops[t.v] then
    self:next()
    local rhs = self:orexp()
    local t2 = self:peek()
    -- non-associative
    if t2.t == "op" and assignops[t2.v] then synerr(t2) end
    return { t = "assign", op = t.v, lhs = lhs, rhs = rhs }
  end
  return lhs
end
function P:orexp()
  local lhs = self:andexp()
  while self:iskw("or") do self:next(); lhs = { t = "or", a = lhs, b = self:andexp() } end
  return lhs
end
function P:andexp()
  local lhs = self:cmpexp()
  while self:iskw("and") do self:next(); lhs = { t = "and", a = lhs, b = self:cmpexp() } end
  return lhs
end
local cmpops = { ["=="] = 1, ["!="] = 1, ["<"] = 1, ["<="] = 1, [">"] = 1, [">="] = 1 }
function P:cmpexp()
  local lhs = self:addexp()
  local t = self:peek()
  if t.t == "op" and cmpops[t.v] then
    self:next()
    local rhs = self:addexp()
    local t2 = self:peek()
    if t2.t == "op" and cmpops[t2.v] then synerr(t2) end
    return { t = "cmp", op = t.v, a = lhs, b = rhs }
  end
  return lhs
end
function P:addexp()
  local lhs = self:mulexp()
  while self:isop("+") or self:isop("-") do
    local op = self:next().v
    lhs = { t = "arith", op = op, a = lhs, b = self:mulexp() }
  end
  return lhs
end
function P:mulexp()
  local lhs = self:unary()
  while self:isop("*") or self:isop("/") or self:isop("%") do
    local op = self:next().v
    lhs = { t = "arith", op = op, a = lhs, b = self:unary() }
  end
  return lhs
end
function P:unary()
  if self:isop("-") then self:next(); return { t = "neg", e = self:postfix() } end
  return self:postfix()
end
-- object values (DictExpr): Expr ('|' Expr)*, an expression without ','
function P:objval()
  local lhs = self:alt()
  if self:isop("|") then self:next(); return { t = "pipe", a = lhs, b = self:objval() } end
  return lhs
end

function P:suffixes(e, start_dot)
  while true do
    local t = self:peek()
    if t.t == "field" then self:next(); e = { t = "index", target = e, key = { t = "lit", v = t.v } }
    elseif t.t == "op" and t.v == "." and self:peek(1).t == "str" then
      self:next(); local s = self:next(); e = { t = "index", target = e, key = { t = "str", parts = s.v } }
    elseif t.t == "op" and t.v == "." and self:isop("[", 1) then
      -- jq 1.7: .a.[0]
      self:next()
    elseif t.t == "op" and t.v == "[" then
      self:next()
      if self:isop("]") then self:next(); e = { t = "iter", target = e }
      elseif self:isop(":") then
        self:next(); local to = self:pipe(); self:expectop("]")
        e = { t = "slice", target = e, to = to }
      else
        local k = self:pipe()
        if self:isop(":") then
          self:next()
          if self:isop("]") then self:next(); e = { t = "slice", target = e, from = k }
          else local to = self:pipe(); self:expectop("]"); e = { t = "slice", target = e, from = k, to = to } end
        else self:expectop("]"); e = { t = "index", target = e, key = k } end
      end
    elseif t.t == "op" and t.v == "?" then
      self:next()
      -- jq's INDEX_OPT/EACH_OPT: after an index, slice or iteration only that one step is optional
      if (e.t == "index" or e.t == "slice" or e.t == "iter") and not e.opt then e.opt = true
      else e = { t = "try", body = e } end
    elseif t.t == "kw" and t.v == "as" then return e
    else return e end
  end
end

function P:postfix() return self:suffixes(self:term()) end

function P:term()
  local t = self:next()
  if t.t == "num" then return { t = "lit", v = make_number(t.v), pos = t.pos, len = #t.v } end
  if t.t == "str" then return { t = "str", parts = t.v } end
  if t.t == "format" then
    if self:peek().t == "str" then local s = self:next(); return { t = "str", parts = s.v, fmt = t.v } end
    return { t = "format", name = t.v }
  end
  if t.t == "field" then return { t = "index", target = { t = "id" }, key = { t = "lit", v = t.v } } end
  if t.t == "var" then
    if t.v == "__loc__" then return { t = "lit", v = self:loc(t) } end
    return { t = "var", name = t.v, pos = t.pos, len = #t.v + 1 }
  end
  if t.t == "op" then
    if t.v == "." then
      if self:peek().t == "str" then local s = self:next(); return { t = "index", target = { t = "id" }, key = { t = "str", parts = s.v } } end
      return { t = "id" }
    elseif t.v == ".." then return { t = "call", name = "recurse", args = {} }
    elseif t.v == "(" then local e = self:pipe(); self:expectop(")"); return { t = "paren", e = e }
    elseif t.v == "[" then
      if self:isop("]") then self:next(); return { t = "array" } end
      local e = self:pipe(); self:expectop("]"); return { t = "array", e = e }
    elseif t.v == "{" then return self:object()
    elseif t.v == "-" then return { t = "neg", e = self:postfix() }
    end
    synerr(t)
  end
  if t.t == "kw" then
    if t.v == "if" then return self:ifexp()
    elseif t.v == "try" then
      local body = self:postfix_noq()
      local catch
      if self:iskw("catch") then self:next(); catch = self:postfix_noq() end
      return { t = "try", body = body, catch = catch, explicit = true }
    elseif t.v == "reduce" or t.v == "foreach" then
      local src = self:alt()
      self:expectkw("as")
      local pat = self:pattern()
      self:expectop("(")
      local init = self:pipe(); self:expectop(";")
      local upd = self:pipe()
      local ext
      if t.v == "foreach" and self:isop(";") then self:next(); ext = self:pipe() end
      self:expectop(")")
      return { t = t.v, src = src, pat = pat, init = init, upd = upd, ext = ext }
    elseif t.v == "label" then
      local v = self:next()
      if v.t ~= "var" then cerr("syntax error: label needs $name") end
      self:expectop("|")
      return { t = "label", name = v.v, body = self:pipe() }
    elseif t.v == "def" then
      self.i = self.i - 1
      local d = self:funcdef()
      local rest = self:pipe()
      return { t = "def", name = d.name, params = d.params, body = d.body, rest = rest }
    elseif t.v == "import" or t.v == "include" then unsupported("modules (" .. t.v .. ")")
    end
    synerr(t)
  end
  if t.t == "ident" then
    if t.v == "break" then
      local v = self:next()
      if v.t ~= "var" then cerr("syntax error: break needs $label") end
      return { t = "break", name = v.v, pos = t.pos }
    end
    if t.v == "null" or t.v == "true" or t.v == "false" then
      if not self:isop("(") then return { t = "lit", v = (t.v == "null") and NULL or (t.v == "true"), pos = t.pos, len = #t.v } end
    end
    local args = {}
    if self:isop("(") then
      self:next()
      repeat args[#args + 1] = self:pipe(); local m = self:isop(";"); if m then self:next() end until not m
      self:expectop(")")
    end
    return { t = "call", name = t.v, args = args, pos = t.pos, len = #t.v }
  end
  synerr(t)
end
-- try bodies bind tighter than postfix '?': parse a term with suffixes except a trailing '?'
function P:postfix_noq() return self:suffixes(self:term()) end
function P:ifexp()
  local conds = {}
  local c = self:pipe(); self:expectkw("then"); local b = self:pipe()
  conds[1] = { c, b }
  local els
  while true do
    if self:iskw("elif") then
      self:next(); local c2 = self:pipe(); self:expectkw("then"); conds[#conds + 1] = { c2, self:pipe() }
    elseif self:iskw("else") then self:next(); els = self:pipe(); self:expectkw("end"); break
    else self:expectkw("end"); break end
  end
  return { t = "if", conds = conds, els = els }
end
function P:object()
  local entries = {}
  if self:isop("}") then self:next(); return { t = "object", entries = entries } end
  repeat
    local k = self:next()
    local e
    if k.t == "var" then
      if k.v == "__loc__" then e = { key = { t = "lit", v = "__loc__" }, val = { t = "lit", v = self:loc(k) } }
      elseif self:isop(":") then e = { key = { t = "var", name = k.v, pos = k.pos, len = #k.v + 1 } }
      else e = { key = { t = "lit", v = k.v }, val = { t = "var", name = k.v, pos = k.pos, len = #k.v + 1 } } end
    elseif k.t == "ident" or k.t == "kw" then
      e = { key = { t = "lit", v = k.v } }
    elseif k.t == "num" then
      local q = self:peek()
      local stop = q.pos
      while not (q.t == "eof" or (q.t == "op" and (q.v == ":" or q.v == "," or q.v == "}"))) do self:next(); q = self:peek(); stop = q.pos end
      cerr("May need parentheses around object key expression", k.pos, stop - k.pos)
    elseif k.t == "str" then
      e = { key = { t = "str", parts = k.v } }
    elseif k.t == "format" then
      if self:peek().t == "str" then local s = self:next(); e = { key = { t = "str", parts = s.v, fmt = k.v } }
      else unsupported("format as object key") end
    elseif k.t == "op" and k.v == "(" then
      local ke = self:pipe(); self:expectop(")"); e = { key = ke }
      if not self:isop(":") then cerr("syntax error: computed object key needs a value") end
    else synerr(k) end
    if self:isop(":") and not e.val then
      self:next()
      e.val = self:objval()
    elseif not e.val then
      -- {a} = {a: .a}, {"a b"} = {"a b": .["a b"]}
      e.val = { t = "index", target = { t = "id" }, key = e.key }
    end
    entries[#entries + 1] = e
    local m = self:isop(","); if m then self:next() end
    -- (jq 1.8: a trailing comma)
    if m and self:isop("}") then m = false end
  until not m
  self:expectop("}")
  return { t = "object", entries = entries }
end

local function parse_program(src)
  local toks = lex(src, 1, false)
  local p = parser(toks, src)
  -- string parts with interpolation: parse their token lists
  local function fix(node)
    if type(node) ~= "table" then return end
    if node.t == "str" or (node.parts and node.t == nil) then
      for i, part in ipairs(node.parts) do
        if type(part) == "table" and part.toks then
          local sp = parser(part.toks, src)
          local e = sp:pipe()
          if sp:peek().t ~= "eof" then cerr("syntax error in string interpolation") end
          node.parts[i] = { e = e }
        end
      end
    end
    for k, v in pairs(node) do if type(v) == "table" and k ~= "v" then fix(v) end end
  end
  if p:peek().t == "eof" then error({ compile_errors = { "jq: error: Top-level program not given (try \".\")" } }, 0) end
  local ast = p:pipe()
  if p:peek().t ~= "eof" then synerr(p:peek(), ", expecting end of file") end
  fix(ast)
  return ast
end
M.parse_program = parse_program

---------------------------------------------------------------------------------------------------------------
-- evaluator (continuation passing: ev(node, input, env, k, path) calls k(value, path) per output; path is nil
-- in value mode and a path array in path mode)
---------------------------------------------------------------------------------------------------------------
-- name/arity -> function(node, input, env, k, path, args)
local BUILTIN = {}
local ev, ev_own, own_ok

local function lookup_var(env, name)
  while env do
    if env.vars and env.vars[name] ~= nil then return env.vars[name] end
    env = env.parent
  end
end
local function lookup_func(env, key)
  while env do
    if env.funcs and env.funcs[key] then return env.funcs[key], env end
    env = env.parent
  end
end
local function bindvar(env, name, v) return { parent = env, vars = { [name] = v } } end

local function notpath(v) err("Invalid path expression with result " .. trunc(v)) end
local function emitv(k, path, v) if path then return k(v, setmetatable({ bad = v }, BADP)) end return k(v) end

-- one value from an expression (first output); for args that must be single
local function each(node, input, env, f) return ev(node, input, env, function(v) return f(v) end, nil) end

-- (jq writes a NUL in @csv, @tsv, @sh and @html as the two characters \0)
local function apply_format(name, v)
  local kv = kind(v)
  if name == "text" then return kv == "string" and v or tojson(v)
  elseif name == "json" then return tojson(v)
  elseif name == "csv" or name == "tsv" then
    if kv ~= "array" then err(tdesc(v) .. " cannot be " .. name .. "-formatted, only array") end
    local out = {}
    for i = 1, #v do
      local x, kx = v[i], kind(v[i])
      -- (jq 1.8: NaN is an empty field)
      if kx == "number" then out[i] = num(x) ~= num(x) and "" or numstr(x)
      elseif kx == "boolean" then out[i] = x and "true" or "false"
      elseif kx == "null" then out[i] = ""
      elseif kx == "string" then
        if name == "csv" then out[i] = '"' .. x:gsub('[%z"]', { ["\0"] = "\\0", ['"'] = '""' }) .. '"'
        else out[i] = x:gsub("[%z\\\t\n\r]", { ["\0"] = "\\0", ["\\"] = "\\\\", ["\t"] = "\\t", ["\n"] = "\\n", ["\r"] = "\\r" }) end
      else err(tdesc(x) .. " is not valid in a csv row") end
    end
    return concat(out, name == "csv" and "," or "\t")
  elseif name == "html" then
    local s = kv == "string" and v or tojson(v)
    return (s:gsub("[%z<>&'\"]", { ["\0"] = "\\0", ["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;", ["'"] = "&apos;", ['"'] = "&quot;" }))
  elseif name == "uri" then
    local s = kv == "string" and v or tojson(v)
    return (s:gsub("[^%w%-_%.~]", function(c) return fmt("%%%02X", c:byte()) end))
  elseif name == "sh" then
    local function one(x)
      local kx = kind(x)
      if kx == "string" then return "'" .. x:gsub("[%z']", { ["\0"] = "\\0", ["'"] = "'\\''" }) .. "'" end
      if kx == "array" or kx == "object" then err(tdesc(x) .. " can not be escaped for shell") end
      return tojson(x)
    end
    if kv == "array" then local out = {}; for i = 1, #v do out[i] = one(v[i]) end; return concat(out, " ") end
    return one(v)
  elseif name == "base64" then
    local s = kv == "string" and v or tojson(v)
    local b = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    return ((s:gsub(".", function(x)
      local r, byte = "", x:byte()
      for i = 8, 1, -1 do r = r .. (byte % 2 ^ i - byte % 2 ^ (i - 1) > 0 and "1" or "0") end
      return r
    end) .. "0000"):gsub("%d%d%d?%d?%d?%d?", function(x)
      if #x < 6 then return "" end
      local c = 0
      for i = 1, 6 do c = c + (x:sub(i, i) == "1" and 2 ^ (6 - i) or 0) end
      return b:sub(c + 1, c + 1)
    end) .. ({ "", "==", "=" })[#s % 3 + 1])
  elseif name == "base64d" then
    -- jq 1.8: stops at the first '=', any other byte outside the alphabet is an error, one byte left over too
    local s = kv == "string" and v or tojson(v)
    local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local out, code, nread = {}, 0, 0
    for i = 1, #s do
      local c = s:sub(i, i)
      if c == "=" then break end
      local d = B64:find(c, 1, true)
      if not d then err(tdesc(s) .. " is not valid base64 data") end
      code = (code << 6) | (d - 1)
      nread = nread + 1
      if nread == 4 then
        out[#out + 1] = string.char((code >> 16) & 0xFF, (code >> 8) & 0xFF, code & 0xFF)
        nread, code = 0, 0
      end
    end
    if nread == 3 then out[#out + 1] = string.char((code >> 10) & 0xFF, (code >> 2) & 0xFF)
    elseif nread == 2 then out[#out + 1] = string.char((code >> 4) & 0xFF)
    elseif nread == 1 then err(tdesc(s) .. " trailing base64 byte found") end
    return sanitize_utf8(concat(out))
  elseif name == "urid" then
    local s = kv == "string" and v or tojson(v)
    local bad = false
    local out = s:gsub("%%(..?)", function(h)
      if #h == 2 and h:match("^%x%x$") then return string.char(tonumber(h, 16)) end
      bad = true
    end)
    if bad or s:sub(-1) == "%" or not utf8.len(out) then err(tdesc(s) .. " is not a valid uri encoding") end
    return out
  end
  err(name .. " is not a valid format")
end

local function match_pattern(pat, v, env, k)
  -- binds variables from pattern; calls k(newenv) for each binding (patterns with computed keys may generate)
  if pat.t == "pvar" then return k(bindvar(env, pat.name, v)) end
  if pat.t == "parr" then
    local function step(i, e)
      if i > #pat.elems then return k(e) end
      local x = index(v, (i - 1) + 0.0)
      return match_pattern(pat.elems[i], x, e, function(e2) return step(i + 1, e2) end)
    end
    return step(1, env)
  end
  if pat.t == "pobj" then
    local function step(i, e)
      if i > #pat.entries then return k(e) end
      local ent = pat.entries[i]
      return ev(ent.key, v, e, function(key)
        if kind(key) ~= "string" then err("Cannot index " .. kind(v) .. " with " .. kind(key) .. " (" .. trunc(key) .. ")") end
        local x = index(v, key)
        local e2 = e
        if ent.bind then e2 = bindvar(e2, ent.bind, x) end
        if ent.pat then return match_pattern(ent.pat, x, e2, function(e3) return step(i + 1, e3) end) end
        return step(i + 1, e2)
      end, nil)
    end
    return step(1, env)
  end
end

-- an error that a postfix '?' on one index step skips (jq errors, not halt, break or internal errors)
local function optional_err(e) return type(e) == "table" and e.jqerr ~= nil and not e.halt end
local function run_try(body, catch, input, env, k, path)
  -- errors raised by downstream consumers (inside k) must pass through: wrap them
  local function kk(v, p)
    local ok, e = pcall(k, v, p)
    if not ok then error({ passthru = e }, 0) end
  end
  local ok, e = pcall(ev, body, input, env, kk, path)
  if ok then return end
  if type(e) == "table" and e.passthru then error(e.passthru, 0) end
  if type(e) == "table" and e.jqerr ~= nil then
    if e.halt then error(e, 0) end
    if catch then
      local ev_ = e.jqerr
      return ev(catch, ev_, env, function(v) return emitv(k, path, v) end, nil)
    end
    return
  end
  -- breaks, unsupported, internal errors
  error(e, 0)
end

local function call_closure(cl, input, k, path) return ev(cl.node, input, cl.env, k, path) end

local function cartesian(args, input, env, f)
  local vals = {}
  local function step(i)
    if i > #args then return f(vals) end
    return ev(args[i], input, env, function(v) vals[i] = v; return step(i + 1) end, nil)
  end
  return step(1)
end

ev = function(n, input, env, k, path)
  local t = n.t
  if t == "id" then return k(input, path)
  elseif t == "paren" then return ev(n.e, input, env, k, path)
  elseif t == "lit" then return emitv(k, path, n.v)
  elseif t == "str" then
    local parts, out = n.parts, {}
    -- jq: the last interpolation is the outermost loop
    local function step(i)
      if i < 1 then return emitv(k, path, concat(out, "", 1, #parts)) end
      local part = parts[i]
      if type(part) == "string" then out[i] = part; return step(i - 1) end
      return ev(part.e, input, env, function(v)
        out[i] = n.fmt and apply_format(n.fmt, v) or (kind(v) == "string" and v or tojson(v))
        return step(i - 1)
      end, nil)
    end
    return step(#parts)
  elseif t == "format" then return emitv(k, path, apply_format(n.name, input))
  elseif t == "index" then
    local opt = n.opt
    -- A simple field read needs no closures for the target or key.
    if not path and not opt and n.target.t == "id" and n.key.t == "lit" then
      return k(index(input, n.key.v))
    end
    return ev(n.target, input, env, function(tv, tp)
      return ev(n.key, input, env, function(key)
        local np = pathapp(tp, key)
        if opt then
          local ok, r = pcall(index, tv, key)
          if ok then return k(r, np) end
          if not optional_err(r) then error(r, 0) end
          return
        end
        return k(index(tv, key), np)
      end, nil)
    end, path)
  elseif t == "slice" then
    local opt = n.opt
    return ev(n.target, input, env, function(tv, tp)
      local function withto(from)
        local function f(to)
          local key = newobj(); oset(key, "start", from); oset(key, "end", to)
          local np = pathapp(tp, key)
          if opt then
            local ok, r = pcall(index, tv, key)
            if ok then return k(r, np) end
            if not optional_err(r) then error(r, 0) end
            return
          end
          return k(index(tv, key), np)
        end
        if n.to then return ev(n.to, input, env, f, nil) end
        return f(NULL)
      end
      if n.from then return ev(n.from, input, env, withto, nil) end
      return withto(NULL)
    end, path)
  elseif t == "iter" then
    local opt = n.opt
    return ev(n.target, input, env, function(tv, tp)
      local kv = kind(tv)
      pathiter(tp, tv)
      if kv == "array" then for i = 1, #tv do k(tv[i], pathapp(tp, (i - 1) + 0.0)) end
      elseif kv == "object" then
        local keys = {}; for i, key in ipairs(tv.k) do keys[i] = key end
        for _, key in ipairs(keys) do k(tv.v[key], pathapp(tp, key)) end
      elseif not opt then err("Cannot iterate over " .. kind(tv) .. " (" .. trunc(tv) .. ")") end
    end, path)
  elseif t == "pipe" then
    local b = n.b
    return ev(n.a, input, env, function(v, p) return ev(b, v, env, k, p) end, path)
  elseif t == "comma" then
    ev(n.a, input, env, k, path); return ev(n.b, input, env, k, path)
  elseif t == "neg" then
    return ev(n.e, input, env, function(v) return emitv(k, path, negate(v)) end, nil)
  elseif t == "arith" then
    return ev(n.b, input, env, function(b)
      return ev(n.a, input, env, function(a) return emitv(k, path, arith(n.op, a, b)) end, nil)
    end, nil)
  elseif t == "cmp" then
    return ev(n.b, input, env, function(b)
      return ev(n.a, input, env, function(a)
        local op, r = n.op, nil
        if op == "==" then r = equal(a, b) elseif op == "!=" then r = not equal(a, b) end
        local c = (r == nil) and cmp(a, b)
        if r ~= nil then elseif op == "<" then r = c < 0
        elseif op == "<=" then r = c <= 0 elseif op == ">" then r = c > 0 else r = c >= 0 end
        return emitv(k, path, r)
      end, nil)
    end, nil)
  elseif t == "and" or t == "or" then
    return ev(n.a, input, env, function(a)
      if t == "and" and not truthy(a) then return emitv(k, path, false) end
      if t == "or" and truthy(a) then return emitv(k, path, true) end
      return ev(n.b, input, env, function(b) return emitv(k, path, truthy(b)) end, nil)
    end, nil)
  elseif t == "alt" then
    local any = false
    local ok, e = pcall(ev, n.a, input, env, function(v, p)
      if truthy(v) then any = true; local ok2, e2 = pcall(k, v, p); if not ok2 then error({ passthru = e2 }, 0) end end
    end, path)
    if not ok then
      if type(e) == "table" and e.passthru then error(e.passthru, 0) end
      -- grep-pcre: jq 1.7.1 propagates errors of the left side (`"x" | gsub("("; "y")` must fail)
      error(e, 0)
    end
    if not any then return ev(n.b, input, env, k, path) end
    return
  elseif t == "array" then
    local r = newarr()
    if n.e then ev(n.e, input, env, function(v) r[#r + 1] = v end, nil) end
    return emitv(k, path, r)
  elseif t == "object" then
    local entries = n.entries
    local function step(i, acc)
      if i > #entries then return emitv(k, path, acc) end
      local ent = entries[i]
      ev(ent.key, input, env, function(key)
        if kind(key) ~= "string" then
          err("Cannot use " .. tdesc(key) .. " as object key")
        end
        ev(ent.val, input, env, function(val)
          local o = ocopy(acc); oset(o, key, val); step(i + 1, o)
        end, nil)
      end, nil)
    end
    return step(1, newobj())
  elseif t == "if" then
    local function branch(i)
      if i > #n.conds then
        if n.els then return ev(n.els, input, env, k, path) end
        return k(input, path)
      end
      return ev(n.conds[i][1], input, env, function(c)
        if truthy(c) then return ev(n.conds[i][2], input, env, k, path) end
        return branch(i + 1)
      end, nil)
    end
    return branch(1)
  elseif t == "try" then return run_try(n.body, n.catch, input, env, k, path)
  elseif t == "var" then
    if n.name == "ENV" then return emitv(k, path, M.environ()) end
    local v = lookup_var(env, n.name)
    if v == nil then
      if n.name == "__prog_args" then unsupported("$__prog_args") end
      cerr("$" .. n.name .. " is not defined")
    end
    return emitv(k, path, v)
  elseif t == "as" then
    return ev(n.src, input, env, function(v)
      return match_pattern(n.pat, v, env, function(e2) return ev(n.body, input, e2, k, path) end)
    end, nil)
  elseif t == "asalt" then
    -- every variable of every alternative is bound (null where the pattern has none); an error in an alternative
    -- (destructuring or anything after it) tries the next one, and the last one's error stands
    local names = {}
    local function collect(p)
      if p.t == "pvar" then names[p.name] = true
      elseif p.t == "parr" then for _, x in ipairs(p.elems) do collect(x) end
      elseif p.t == "pobj" then for _, x in ipairs(p.entries) do if x.bind then names[x.bind] = true end if x.pat then collect(x.pat) end end end
    end
    for _, p in ipairs(n.pats) do collect(p) end
    local base = { parent = env, vars = {} }
    for name in pairs(names) do base.vars[name] = NULL end
    return ev(n.src, input, env, function(v)
      for i, pat in ipairs(n.pats) do
        local run = function() match_pattern(pat, v, base, function(e2) ev(n.body, input, e2, k, path) end) end
        if i == #n.pats then run() break end
        local ok, e = pcall(run)
        if ok then break end
        if not (type(e) == "table" and e.jqerr ~= nil and not e.halt) then error(e, 0) end
      end
    end, nil)
  elseif t == "reduce" then
    -- the state is updated in place where nothing else can see it (own_ok, ev_own below)
    local upd, owned = n.upd, own_ok(n.upd)
    return ev(n.init, input, env, function(init)
      local acc = init
      local own = owned and { set = {} } or nil
      local last, got
      local function keep(r) last = r; got = true end
      ev(n.src, input, env, function(v)
        return match_pattern(n.pat, v, env, function(e2)
          last, got = NULL, false
          if own then ev_own(upd, acc, e2, keep, own) else ev(upd, acc, e2, keep, nil) end
          if got then acc = last else acc = NULL end
        end)
      end, nil)
      return emitv(k, path, acc)
    end, nil)
  elseif t == "foreach" then
    local upd, owned = n.upd, own_ok(n.upd)
    return ev(n.init, input, env, function(init)
      local acc = init
      local own = owned and { set = {} } or nil
      return ev(n.src, input, env, function(v)
        return match_pattern(n.pat, v, env, function(e2)
          local got = false
          local function out(r)
            got = true
            acc = r
            if n.ext then
              return ev(n.ext, r, e2, function(x)
                -- (an extracted container may share parts of the state: give up ownership)
                if own and type(x) == "table" and getmetatable(x) ~= LNUM and x ~= NULL then own.set = {} end
                return emitv(k, path, x)
              end, nil)
            end
            if own then own.set = {} end
            return emitv(k, path, r)
          end
          if own then ev_own(upd, acc, e2, out, own) else ev(upd, acc, e2, out, nil) end
          -- (jq takes the state out of its variable first: an update with no output leaves null)
          if not got then acc = NULL end
        end)
      end, nil)
    end, nil)
  elseif t == "label" then
    local token = {}
    local e2 = { parent = env, labels = { [n.name] = token } }
    local ok, e = pcall(ev, n.body, input, e2, k, path)
    if not ok and not (type(e) == "table" and e.brk == token) then error(e, 0) end
    return
  elseif t == "break" then
    local e = env
    while e do
      if e.labels and e.labels[n.name] then error({ brk = e.labels[n.name] }, 0) end
      e = e.parent
    end
    cerr("$*label-" .. n.name .. " is not defined")
  elseif t == "def" then
    local e2 = { parent = env, funcs = {} }
    e2.funcs[n.name .. "/" .. #n.params] = { params = n.params, body = n.body, env = e2 }
    return ev(n.rest, input, e2, k, path)
  elseif t == "assign" then return M.assign(n, input, env, k, path)
  elseif t == "call" then
    local key = n.name .. "/" .. #n.args
    local f, fenv = lookup_func(env, key)
    if f then
      if f.closure then return call_closure(f.closure, input, k, path) end
      -- user function: bind params
      local e2 = { parent = f.env, funcs = {} }
      local varparams = {}
      for i, p in ipairs(f.params) do
        e2.funcs[p.name .. "/0"] = { closure = { node = n.args[i], env = env } }
        if p.var then varparams[#varparams + 1] = i end
      end
      if #varparams == 0 then return ev(f.body, input, e2, k, path) end
      local function step(j, e)
        if j > #varparams then return ev(f.body, input, e, k, path) end
        local i = varparams[j]
        return ev(n.args[i], input, env, function(v) return step(j + 1, bindvar(e, f.params[i].name, v)) end, nil)
      end
      return step(1, e2)
    end
    local b = BUILTIN[key]
    if b then return b(n, input, env, k, path, n.args) end
    for a = 0, 4 do
      if a ~= #n.args and (BUILTIN[n.name .. "/" .. a] or M.prelude_has(n.name .. "/" .. a)) then
        cerr(n.name .. "/" .. #n.args .. " is not defined")
      end
    end
    if M.JQ18[key] then unsupported("builtin " .. key) end
    cerr(key .. " is not defined")
  end
  error("jq internal: unknown node " .. tostring(t))
end
M.ev = ev

-- paths of an expression evaluated on input
local function paths_of(node, input, env, f)
  ev(node, input, env, function(_, p) if badpath(p) then notpath(p.bad) end f(p) end, newarr())
end

---------------------------------------------------------------------------------------------------------------
-- in-place updates. jq changes a value in place when its reference count is 1; here an update keeps `own.set`, the
-- containers it made itself. Each of them is referred to only by its owned parent (or, for the root, by the update
-- that holds it), so writing into one cannot be seen anywhere else. Whatever might make a second reference
-- (handing a value to other jq code, several outputs from one input) takes the containers out of the set first.
---------------------------------------------------------------------------------------------------------------
local arith_own, setpath_own
do
local function iscont(v) local mt = getmetatable(v); return mt == ARR or mt == OBJ end
-- v and the owned containers below it (an owned container's children that are not owned own nothing)
local function disown(own, v)
  local set = own.set
  if type(v) ~= "table" or not set[v] then return end
  set[v] = nil
  if getmetatable(v) == ARR then for i = 1, #v do disown(own, v[i]) end
  else for _, key in ipairs(v.k) do disown(own, v.v[key]) end end
end
-- every owned container anywhere in v (v may be a new container holding owned ones)
local function disown_all(own, v)
  if next(own.set) == nil or type(v) ~= "table" or not iscont(v) then return end
  own.set[v] = nil
  if getmetatable(v) == ARR then for i = 1, #v do disown_all(own, v[i]) end
  else for _, key in ipairs(v.k) do disown_all(own, v.v[key]) end end
end
-- an expression whose outputs cannot contain its input (it never reads `.`); conservative
local input_free
input_free = function(n)
  if n == nil then return true end
  local t = n.t
  if t == "lit" or t == "var" then return true
  elseif t == "pipe" then return input_free(n.a)
  elseif t == "paren" or t == "neg" then return input_free(n.e)
  elseif t == "array" then return input_free(n.e)
  elseif t == "arith" or t == "cmp" or t == "and" or t == "or" or t == "alt" or t == "comma" then
    return input_free(n.a) and input_free(n.b)
  elseif t == "index" then return input_free(n.target) and input_free(n.key)
  elseif t == "slice" then return input_free(n.target) and input_free(n.from) and input_free(n.to)
  elseif t == "iter" then return input_free(n.target)
  elseif t == "str" then
    for _, part in ipairs(n.parts) do if type(part) == "table" and not input_free(part.e) then return false end end
    return true
  elseif t == "object" then
    for _, e in ipairs(n.entries) do if not (input_free(e.key) and input_free(e.val)) then return false end end
    return true
  elseif t == "as" then return input_free(n.src) and input_free(n.body)
  elseif t == "reduce" or t == "foreach" then return input_free(n.init) and input_free(n.src)
  end
  return false
end
-- update forms that ev_own runs with the state owned: assignments, `. + X`, pipes and ifs of them
own_ok = function(n)
  if n.own_ok ~= nil then return n.own_ok end
  local t, r = n.t, false
  if t == "assign" or t == "id" then r = true
  elseif t == "arith" then r = n.op == "+" and n.a.t == "id"
  elseif t == "paren" then r = own_ok(n.e)
  elseif t == "pipe" then r = own_ok(n.a) and own_ok(n.b)
  elseif t == "if" then
    r = true
    for _, c in ipairs(n.conds) do if not own_ok(c[2]) then r = false end end
    if n.els and not own_ok(n.els) then r = false end
  end
  n.own_ok = r
  return r
end
-- setpath, writing into owned containers and owning the copies it makes
setpath_own = function(own, v, path, i, newv)
  if i > #path then return newv end
  local key = path[i]
  local kk = kind(key)
  local sub = index(v, key)
  if kk ~= "object" then set_check(v, key) end
  local nv = setpath_own(own, sub, path, i + 1, newv)
  local set = own.set
  if set[v] and kk ~= "object" then
    if kk == "string" then oset(v, key, nv)
    else
      local idx = array_slot(#v, key)
      for j = #v + 1, idx do v[j] = NULL end
      v[idx + 1] = nv
    end
    return v
  end
  local r = jv_set(v, key, nv)
  set[r] = true
  return r
end
-- arith, appending to an owned array or object in place
arith_own = function(own, op, a, b)
  if op == "+" and own.set[a] then
    local ma, mb = getmetatable(a), getmetatable(b)
    if ma == ARR and mb == ARR then
      local n0 = #a
      for i = 1, #b do a[n0 + i] = b[i] end
      return a
    elseif ma == OBJ and mb == OBJ then
      for _, key in ipairs(b.k) do oset(a, key, b.v[key]) end
      return a
    end
  end
  local r = arith(op, a, b)
  if type(r) == "table" and r ~= a and r ~= b and iscont(r) then own.set[r] = true end
  return r
end
-- every output of node (in order)
local function collect(node, input, env)
  local out = {}
  ev(node, input, env, function(v) out[#out + 1] = v end, nil)
  return out
end
-- an update with its input owned (reduce, foreach): only own_ok forms get here
ev_own = function(n, input, env, k, own)
  local t = n.t
  if t == "assign" then return M.assign(n, input, env, k, nil, own)
  elseif t == "id" then return k(input)
  elseif t == "paren" then return ev_own(n.e, input, env, k, own)
  elseif t == "pipe" then
    local b = n.b
    return ev_own(n.a, input, env, function(v) return ev_own(b, v, env, k, own) end, own)
  elseif t == "if" then
    local function branch(i)
      if i > #n.conds then
        if n.els then return ev_own(n.els, input, env, k, own) end
        return k(input)
      end
      local cs = collect(n.conds[i][1], input, env)
      -- (several branches start from the same input: it is no longer ours to change)
      if #cs > 1 then disown(own, input) end
      for _, c in ipairs(cs) do
        if truthy(c) then ev_own(n.conds[i][2], input, env, k, own) else branch(i + 1) end
      end
    end
    return branch(1)
  elseif t == "arith" then
    local xs = collect(n.b, input, env)
    if #xs > 1 then disown(own, input) end
    local free = input_free(n.b)
    for _, x in ipairs(xs) do
      if not free then disown_all(own, x) end
      k(arith_own(own, "+", input, x))
    end
    return
  end
  error("jq internal: ev_own " .. tostring(t))
end

-- own: the update's set (reduce/foreach, whose state may be owned), or nil (a fresh set per result)
function M.assign(n, input, env, k, path, own)
  if path then notpath(input) end
  local op = n.op
  local shared = own ~= nil
  if op == "|=" then
    own = own or { set = {} }
    local acc, dels = input, newarr()
    local rhs = n.rhs
    local function upd(p)
      local old = getpath(acc, p)
      -- (the old value goes to other jq code)
      disown(own, old)
      local got, newv = false, nil
      local token = {}
      local ok, e = pcall(ev, rhs, old, env, function(v) newv = v; got = true; error({ brk = token }, 0) end, nil)
      if not ok and not (type(e) == "table" and e.brk == token) then error(e, 0) end
      if got then acc = setpath_own(own, acc, p, 1, newv) else dels[#dels + 1] = p end
    end
    if shared then
      -- (the input itself changes: its paths are taken first)
      local ps = {}
      paths_of(n.lhs, input, env, function(p) ps[#ps + 1] = p end)
      for i = 1, #ps do upd(ps[i]) end
    else
      paths_of(n.lhs, input, env, upd)
    end
    if #dels > 0 then acc = delpaths(acc, dels) end
    return k(acc)
  end
  local aop = op ~= "=" and op ~= "//=" and op:sub(1, 1)
  local function apply(rv, own1)
    local acc = input
    local function one(p)
      if op == "=" then acc = setpath_own(own1, acc, p, 1, rv)
      elseif op == "//=" then
        local old = getpath(acc, p)
        acc = setpath_own(own1, acc, p, 1, truthy(old) and old or rv)
      else
        acc = setpath_own(own1, acc, p, 1, arith_own(own1, aop, getpath(acc, p), rv))
      end
    end
    if shared then
      local ps = {}
      paths_of(n.lhs, input, env, function(p) ps[#ps + 1] = p end)
      for i = 1, #ps do one(ps[i]) end
    else
      paths_of(n.lhs, input, env, one)
    end
    return acc
  end
  if not shared then
    return ev(n.rhs, input, env, function(rv) return k(apply(rv, { set = {} })) end, nil)
  end
  local rvs = collect(n.rhs, input, env)
  if #rvs > 1 then disown(own, input) end
  local free = input_free(n.rhs)
  for _, rv in ipairs(rvs) do
    if not free then disown_all(own, rv) end
    k(apply(rv, own))
  end
end
end

---------------------------------------------------------------------------------------------------------------
-- builtins
---------------------------------------------------------------------------------------------------------------
do
local function def(name, f) BUILTIN[name] = f end
-- simple value builtin: f(input, a1, a2, ...) -> value ; args evaluated as cartesian product
local function defv(name, f)
  BUILTIN[name] = function(n, input, env, k, path, args)
    if #args == 0 then return emitv(k, path, f(input)) end
    -- jq evaluates the last argument in the outer loop for most C builtins; keep it simple: first arg outer
    return cartesian(args, input, env, function(vals) return emitv(k, path, f(input, unpack(vals, 1, #args))) end)
  end
end
M.BUILTIN = BUILTIN

def("empty/0", function() end)
def("select/1", function(n, input, env, k, path, args)
  return ev(args[1], input, env, function(v) if truthy(v) then return k(input, path) end end, nil)
end)
def("not/0", function(n, input, env, k, path) emitv(k, path, not truthy(input)) end)
def("error/0", function(n, input) err(input) end)
def("error/1", function(n, input, env, k, path, args) each(args[1], input, env, function(v) err(v) end) end)
def("path/1", function(n, input, env, k, path, args)
  paths_of(args[1], input, env, function(p) emitv(k, path, p) end)
end)
def("getpath/1", function(n, input, env, k, path, args)
  each(args[1], input, env, function(p)
    if kind(p) ~= "array" then err("Path must be specified as an array") end
    local v = getpath(input, p)
    if badpath(path) then notpath(path.bad) end
    if path then local np = newarr(); for i = 1, #path do np[i] = path[i] end; for i = 1, #p do np[#np + 1] = p[i] end; return k(v, np) end
    k(v)
  end)
end)
defv("setpath/2", function(input, p, v)
  if kind(p) ~= "array" then err("Path must be specified as an array") end
  return setpath(input, p, 1, v)
end)
defv("delpaths/1", function(input, ps)
  if kind(ps) ~= "array" then err("Paths must be specified as an array") end
  return delpaths(input, ps)
end)
def("del/1", function(n, input, env, k, path, args)
  local ps = newarr()
  paths_of(args[1], input, env, function(p) ps[#ps + 1] = p end)
  emitv(k, path, delpaths(input, ps))
end)
def("recurse/0", function(n, input, env, k, path)
  local function rec(v, p)
    k(v, p)
    -- (`..` is recurse(.[]?): nothing below a non-path)
    if badpath(p) then return end
    local kv = kind(v)
    if kv == "array" then for i = 1, #v do rec(v[i], pathapp(p, (i - 1) + 0.0)) end
    elseif kv == "object" then for _, key in ipairs(v.k) do rec(v.v[key], pathapp(p, key)) end end
  end
  rec(input, path)
end)
local function length_of(v)
  local kv = kind(v)
  if kv == "null" then return 0.0 elseif kv == "boolean" then err("boolean (" .. tostring(v) .. ") has no length")
  elseif kv == "number" then
    -- (fabs: a computed -0 is 0)
    if type(v) == "number" then return math.abs(v) end
    -- jv_number_abs: a literal keeps its digits
    if num(v) < 0 then return negate(v) end
    -- (-0 read from JSON: 0, as fabs)
    if num(v) == 0 and v.lit and v.lit:sub(1, 1) == "-" then return negate(v) end
    return v
  elseif kv == "string" then return strlen(v) + 0.0
  elseif kv == "array" then return #v + 0.0 else return #v.k + 0.0 end
end
defv("length/0", length_of)
-- the values of an array or object, as `.[]` gives them
local function values_of(v)
  local kv = kind(v)
  if kv == "array" then return v end
  if kv == "object" then local r = {}; for i, key in ipairs(v.k) do r[i] = v.v[key] end; return r end
  err("Cannot iterate over " .. tdesc(v))
end
-- `add`: one result built in place (arith_own), strings joined once
local function add_all(items)
  local own, acc, parts = { set = {} }, NULL, nil
  for i = 1, #items do
    local x = items[i]
    if parts and type(x) == "string" then parts[#parts + 1] = x
    else
      if parts then acc = concat(parts); parts = nil end
      if type(acc) == "string" and type(x) == "string" then parts = { acc, x }
      else acc = arith_own(own, "+", acc, x) end
    end
  end
  if parts then acc = concat(parts) end
  return acc
end
-- builtin.jq 1.8.2: def from_entries: map({ (.key // .Key // .name // .Name): if has("value") then .value else .Value end }) | add // {};
def("from_entries/0", function(n, input, env, k, path)
  local items, r = values_of(input), newobj()
  for i = 1, #items do
    local x = items[i]
    local key = index(x, "key")
    if not truthy(key) then key = index(x, "Key") end
    if not truthy(key) then key = index(x, "name") end
    if not truthy(key) then key = index(x, "Name") end
    if kind(key) ~= "string" then err("Cannot use " .. tdesc(key) .. " as object key") end
    local kx, hv = kind(x), false
    if kx == "object" then hv = x.v.value ~= nil
    elseif kx ~= "null" then err("Cannot check whether " .. kx .. " has a string key") end
    -- (a false value stays false)
    local v if hv then v = index(x, "value") else v = index(x, "Value") end
    oset(r, key, v)
  end
  return emitv(k, path, r)
end)
-- builtin.jq 1.8.2's fromstream and tostream, without the per-event object copies
def("fromstream/1", function(n, input, env, k, path, args)
  local x, e = NULL, false
  local own = { set = {} }
  return ev(args[1], input, env, function(i)
    if e then x, e, own.set = NULL, false, {} end
    if equal(length_of(i), 2.0) then
      local p = index(i, 0.0)
      e = equal(length_of(p), 0.0)
      if kind(p) ~= "array" then arith("+", newarr({ "x" }), p) end
      x = setpath_own(own, x, p, 1, index(i, 1.0))
    else
      e = equal(length_of(index(i, 0.0)), 1.0)
    end
    if e then return emitv(k, path, x) end
  end, nil)
end)
local function tostream(v, emit)
  local p = {}
  local function walk(x, depth)
    local kx = kind(x)
    local last
    if kx == "array" and #x > 0 then
      for i = 1, #x do p[depth + 1] = (i - 1) + 0.0; walk(x[i], depth + 1) end
      last = (#x - 1) + 0.0
    elseif kx == "object" and #x.k > 0 then
      local keys = table.move(x.k, 1, #x.k, 1, {})
      for _, key in ipairs(keys) do p[depth + 1] = key; walk(x.v[key], depth + 1) end
      last = keys[#keys]
    end
    local pa = newarr({ unpack(p, 1, depth) })
    if last == nil then return emit(newarr({ pa, x })) end
    pa[depth + 1] = last
    return emit(newarr({ pa }))
  end
  walk(v, 0)
end
M.tostream = tostream
def("tostream/0", function(n, input, env, k, path)
  tostream(input, function(e) return emitv(k, path, e) end)
end)
defv("utf8bytelength/0", function(v)
  if kind(v) ~= "string" then err(tdesc(v) .. " only strings have UTF-8 byte length") end
  return #v + 0.0
end)
local function keys_of(v, sorted)
  local kv = kind(v)
  if kv == "object" then return newarr(sorted and sorted_keys(v) or table.move(v.k, 1, #v.k, 1, {})) end
  if kv == "array" then local r = newarr(); for i = 1, #v do r[i] = (i - 1) + 0.0 end; return r end
  err(tdesc(v) .. " has no keys")
end
defv("keys/0", function(v) return keys_of(v, true) end)
defv("keys_unsorted/0", function(v) return keys_of(v, false) end)
defv("has/1", function(v, key)
  local kv, kk = kind(v), kind(key)
  if kv == "object" and kk == "string" then return v.v[key] ~= nil end
  if kv == "array" and kk == "number" then local x = num(key); return x >= 0 and x < #v end
  -- (jq 1.8: null has no keys)
  if kv == "null" then return false end
  err("Cannot check whether " .. kv .. " has a " .. kk .. " key")
end)
defv("type/0", function(v) return kind(v) end)
defv("tostring/0", function(v) return kind(v) == "string" and v or tojson(v) end)
defv("tojson/0", function(v) return tojson(v) end)
-- f_json_parse / f_tonumber: jv_parse_sized (jv_parse stops at a NUL); parse errors become jq errors
local function parse_or_err(text)
  local ok, r = pcall(M.parse_json, text)
  if not ok then
    if type(r) == "table" and r.parse then err(r.parse) end
    error(r, 0)
  end
  return r
end
defv("fromjson/0", function(v)
  if kind(v) ~= "string" then err(tdesc(v) .. " only strings can be parsed") end
  return parse_or_err(v)
end)
defv("tonumber/0", function(v)
  local kv = kind(v)
  if kv == "number" then return v end
  if kv == "string" and not v:find("\0", 1, true) then
    local r = make_number(v)
    if r then return r end
  end
  err(tdesc(v) .. " cannot be parsed as a number")
end)
defv("toboolean/0", function(v)
  if v == true or v == false then return v end
  if v == "true" then return true elseif v == "false" then return false end
  err(tdesc(v) .. " cannot be parsed as a boolean")
end)
defv("ascii_downcase/0", function(v)
  if kind(v) ~= "string" then err("explode input must be a string") end
  return (v:gsub("%u", string.lower))
end)
defv("ascii_upcase/0", function(v)
  if kind(v) ~= "string" then err("explode input must be a string") end
  return (v:gsub("%l", string.upper))
end)
defv("explode/0", function(v)
  if kind(v) ~= "string" then err("explode input must be a string") end
  local r = newarr(); for _, c in utf8.codes(sanitize_utf8(v)) do r[#r + 1] = c + 0.0 end; return r
end)
defv("implode/0", function(v)
  if kind(v) ~= "array" then err("implode input must be an array") end
  local out = {}
  for i = 1, #v do
    if kind(v[i]) ~= "number" or num(v[i]) ~= num(v[i]) then err(tdesc(v[i]) .. " can't be imploded, unicode codepoint needs to be numeric") end
    local d = num(v[i])
    local c = d >= 2^31 and 0x110000 or d <= -2^31 and -1 or ctrunc(d)
    if c > 0x10FFFF or c < 0 or (c >= 0xD800 and c <= 0xDFFF) then c = 0xFFFD end
    out[i] = utf8.char(c)
  end
  return concat(out)
end)
defv("split/1", function(v, sep)
  if kind(v) ~= "string" or kind(sep) ~= "string" then err("split input and separator must be strings") end
  return split_str(v, sep)
end)
-- builtin.jq 1.8.2: def join($x): reduce .[] as $i (null; (if .==null then "" else .+$x end) +
--   ($i | if type=="boolean" or type=="number" then tostring else .//"" end)) // "";
defv("join/1", function(v, sep)
  local items = values_of(v)
  if #items == 0 then return "" end
  local out, simple = {}, type(sep) == "string" or sep == NULL
  local acc
  for i = 1, #items do
    local x, kx = items[i], kind(items[i])
    if kx == "boolean" or kx == "number" then x = tojson(x) elseif kx == "null" then x = "" end
    if simple and type(x) == "string" then out[i] = x
    else
      -- (the general case: jq's additions, for their errors)
      -- (the first item: no separator yet, whatever its type)
      if i > 1 then acc = arith("+", acc or concat(out, sep == NULL and "" or sep, 1, i - 1), sep) else acc = "" end
      acc = arith("+", acc, x)
      for j = i + 1, #items do
        local y, ky = items[j], kind(items[j])
        if ky == "boolean" or ky == "number" then y = tojson(y) elseif ky == "null" then y = "" end
        acc = arith("+", arith("+", acc, sep), y)
      end
      return acc
    end
  end
  return concat(out, sep == NULL and "" or sep)
end)
local function strfn(name, f)
  defv(name, function(v, a)
    if kind(v) ~= "string" then return f(nil, a, v) end
    return f(v, a, v)
  end)
end
local function ltrimstr(v, x)
  if kind(v) ~= "string" or kind(x) ~= "string" then err("startswith() requires string inputs") end
  if v:sub(1, #x) == x then return v:sub(#x + 1) end
  return v
end
local function rtrimstr(v, x)
  if kind(v) ~= "string" or kind(x) ~= "string" then err("endswith() requires string inputs") end
  if #x > 0 and #v >= #x and v:sub(-#x) == x then return v:sub(1, #v - #x) end
  return v
end
local _ = strfn
defv("ltrimstr/1", ltrimstr)
defv("rtrimstr/1", rtrimstr)
defv("trimstr/1", function(v, x) return rtrimstr(ltrimstr(v, x), x) end)
defv("startswith/1", function(v, x)
  if kind(v) ~= "string" or kind(x) ~= "string" then err("startswith() requires string inputs") end
  return v:sub(1, #x) == x
end)
defv("endswith/1", function(v, x)
  if kind(v) ~= "string" or kind(x) ~= "string" then err("endswith() requires string inputs") end
  return #x == 0 or v:sub(-#x) == x
end)
-- jvp_codepoint_is_whitespace
local WSCP = { [0x20] = 1, [0x85] = 1, [0xA0] = 1, [0x1680] = 1, [0x2028] = 1, [0x2029] = 1, [0x202F] = 1, [0x205F] = 1, [0x3000] = 1 }
local function isws(c) return WSCP[c] or (c >= 9 and c <= 13) or (c >= 0x2000 and c <= 0x200A) end
local function trimfn(name, l, r)
  defv(name, function(v)
    if kind(v) ~= "string" then err("trim input must be a string") end
    local cps = {}
    for p, c in utf8.codes(v, true) do cps[#cps + 1] = { p, c } end
    local a, b = 1, #cps
    if l then while a <= b and isws(cps[a][2]) do a = a + 1 end end
    if r then while b >= a and isws(cps[b][2]) do b = b - 1 end end
    if a > b then return "" end
    local e = cps[b + 1] and cps[b + 1][1] - 1 or #v
    return v:sub(cps[a][1], e)
  end)
end
trimfn("trim/0", true, true); trimfn("ltrim/0", true, false); trimfn("rtrim/0", false, true)
defv("sort/0", function(v)
  if kind(v) ~= "array" then err(tdesc(v) .. " cannot be sorted, as it is not an array") end
  return sort_values(v)
end)
-- builtin.jq's `_X_by_impl(map([f]))` on what is not an array: map's error, or (an object) the impl's
local function by_nonarray(input, env, f, what)
  if kind(input) ~= "object" then err("Cannot iterate over " .. tdesc(input)) end
  local keys = newarr()
  for _, key in ipairs(input.k) do
    local ks = newarr()
    ev(f, input.v[key], env, function(x) ks[#ks + 1] = x end, nil)
    keys[#keys + 1] = ks
  end
  err(tdesc(input) .. " and " .. tdesc(keys) .. what)
end
local function by_impl(name, finish)
  def(name, function(n, input, env, k, path, args)
    if kind(input) ~= "array" then by_nonarray(input, env, args[1], " cannot be sorted, as they are not both arrays") end
    local keyed = {}
    for i = 1, #input do
      local ks = newarr()
      ev(args[1], input[i], env, function(x) ks[#ks + 1] = x end, nil)
      keyed[i] = { key = ks, v = input[i], i = i }
    end
    msort(keyed, function(a, b) local c = cmp(a.key, b.key); if c ~= 0 then return c end return a.i - b.i end)
    emitv(k, path, finish(keyed))
  end)
end
by_impl("sort_by/1", function(kd) local r = newarr(); for i, x in ipairs(kd) do r[i] = x.v end; return r end)
by_impl("group_by/1", function(kd)
  local r, cur, last = newarr(), nil, nil
  for _, x in ipairs(kd) do
    if cur and equal(last, x.key) then cur[#cur + 1] = x.v else cur = newarr({ x.v }); r[#r + 1] = cur; last = x.key end
  end
  return r
end)
by_impl("unique_by/1", function(kd)
  local r, last = newarr(), nil
  for i, x in ipairs(kd) do if i == 1 or not equal(last, x.key) then r[#r + 1] = x.v; last = x.key end end
  return r
end)
-- minmax_by: a scan in input order (the first of equal minima, the last of equal maxima)
local function minmax_by(name, is_min)
  def(name, function(n, input, env, k, path, args)
    if kind(input) ~= "array" then by_nonarray(input, env, args[1], " cannot be iterated over") end
    if #input == 0 then return emitv(k, path, NULL) end
    local best, bestkey
    for i = 1, #input do
      local ks = newarr()
      ev(args[1], input[i], env, function(x) ks[#ks + 1] = x end, nil)
      if i == 1 or ((cmp(ks, bestkey) < 0) == is_min) then best, bestkey = input[i], ks end
    end
    emitv(k, path, best)
  end)
end
minmax_by("min_by/1", true)
minmax_by("max_by/1", false)
defv("unique/0", function(v)
  if kind(v) ~= "array" then err(tdesc(v) .. " cannot be sorted, as it is not an array") end
  local s, r = sort_values(v), newarr()
  -- def unique: group_by(.) | map(.[0]): groups of jv_equal keys [x]
  local last
  for i = 1, #s do if i == 1 or not equal(newarr({ s[i] }), last) then r[#r + 1] = s[i]; last = newarr({ s[i] }) end end
  return r
end)
local function minmax(v, want)
  if kind(v) ~= "array" then err(tdesc(v) .. " and " .. tdesc(v) .. " cannot be iterated over") end
  if #v == 0 then return NULL end
  local best = v[1]
  for i = 2, #v do
    local c = cmp(v[i], best)
    if (want < 0 and c < 0) or (want > 0 and c >= 0) then best = v[i] end
  end
  return best
end
defv("min/0", function(v) return minmax(v, -1) end)
defv("max/0", function(v) return minmax(v, 1) end)
defv("reverse_native/0", function(v)
  local kv = kind(v)
  if kv == "string" then local cs = {}; for _, c in utf8.codes(v) do table.insert(cs, 1, utf8.char(c)) end; return concat(cs) end
  if kv == "null" then return newarr() end
  if kv ~= "array" then err("Cannot reverse " .. tdesc(v)) end
  local r = newarr(); for i = #v, 1, -1 do r[#r + 1] = v[i] end; return r
end)
-- jv_contains: below the top level, values of different kinds are simply not contained (jv_equal)
local function contains_in(a, b)
  local ka, kb = kind(a), kind(b)
  if ka ~= kb then return false end
  if ka == "object" then
    for _, key in ipairs(b.k) do
      if a.v[key] == nil or not contains_in(a.v[key], b.v[key]) then return false end
    end
    return true
  elseif ka == "array" then
    for j = 1, #b do
      local found = false
      for i = 1, #a do if contains_in(a[i], b[j]) then found = true break end end
      if not found then return false end
    end
    return true
  elseif ka == "string" then return a:find(b, 1, true) ~= nil end
  return equal(a, b)
end
-- f_contains: only the top-level kinds must agree (true and false are two kinds there, jq's)
local function contains(a, b)
  if kind(a) ~= kind(b) or (type(a) == "boolean" and a ~= b) then err(tdesc(a) .. " and " .. tdesc(b) .. " cannot have their containment checked") end
  return contains_in(a, b)
end
defv("contains/1", contains)
defv("inside/1", function(v, x) return contains(x, v) end)
-- builtin.jq 1.8.2: def add: add(.[]);
defv("add/0", function(v) return add_all(values_of(v)) end)
-- builtin.jq 1.8.2: _flatten($x): `$x != 0` decides, so a fractional depth never stops
local function flatten(v, depth)
  local items = values_of(v)
  local r = newarr()
  local function f(a, d)
    for i = 1, #a do
      local x = a[i]
      if kind(x) == "array" and not equal(d, 0.0) then f(x, arith("-", d, 1.0)) else r[#r + 1] = x end
    end
  end
  f(items, depth)
  return r
end
defv("flatten/0", function(v) return flatten(v, -1.0) end)
defv("flatten/1", function(v, d)
  if cmp(d, 0.0) < 0 then err("flatten depth must not be negative") end
  return flatten(v, d)
end)
-- range/2: jq's RANGE opcode (numbers only; the first output is $from itself); range/3: builtin.jq's
-- `if $by > 0 then $init|while(. < $upto; . + $by) elif $by < 0 then $init|while(. > $upto; . + $by) else empty end`
local function range(k, path, from, upto, by)
  if by == nil then
    if kind(from) ~= "number" or kind(upto) ~= "number" then err("Range bounds must be numeric") end
    local x, m = num(from), num(upto)
    if x >= m then return end
    emitv(k, path, from)
    x = x + 1
    while x < m do emitv(k, path, x + 0.0); x = x + 1 end
    return
  end
  local dir = cmp(by, 0.0)
  if dir == 0 then return end
  local x = from
  while (dir > 0 and cmp(x, upto) < 0) or (dir < 0 and cmp(x, upto) > 0) do
    emitv(k, path, x); x = arith("+", x, by)
  end
end
def("range/1", function(n, input, env, k, path, args)
  each(args[1], input, env, function(u) range(k, path, 0.0, u) end)
end)
def("range/2", function(n, input, env, k, path, args)
  each(args[1], input, env, function(a) each(args[2], input, env, function(b) range(k, path, a, b) end) end)
end)
def("range/3", function(n, input, env, k, path, args)
  each(args[1], input, env, function(a) each(args[2], input, env, function(b) each(args[3], input, env, function(c) range(k, path, a, b, c) end) end) end)
end)
local function mathfn(name, f)
  defv(name, function(v)
    if kind(v) ~= "number" then err(tdesc(v) .. " number required") end
    local x = num(v)
    local r = f(x)
    -- math.floor & co return Lua integers, which lose the sign of a zero: C's floor(-0.0), ceil(-0.5) are -0
    if math.type(r) == "integer" and r == 0 and (x < 0 or (x == 0 and 1 / x < 0)) then return -0.0 end
    -- not r + 0.0: -0.0 + 0.0 is +0 (sqrt(-0) is -0)
    return r * 1.0
  end)
end
mathfn("floor/0", math.floor); mathfn("ceil/0", math.ceil); mathfn("sqrt/0", math.sqrt); mathfn("fabs/0", math.abs)
-- the rest from the C library (core/mod_jqm.c), as jq's libm.h: NAME/0 on the input, NAME/2 and fma/3 on the
-- arguments (the input is ignored)
local LM = require("jqmath")
for _, name in ipairs({ "log", "log2", "log10", "log1p", "logb", "exp", "exp2", "exp10", "expm1", "significand", "sin",
    "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "asinh", "acosh", "atanh", "cbrt", "gamma", "lgamma",
    "tgamma", "erf", "erfc", "j0", "j1", "y0", "y1", "rint", "nearbyint", "round", "trunc" }) do
  mathfn(name .. "/0", LM.f1[name])
end
local function numarg(a) if kind(a) ~= "number" then err(tdesc(a) .. " number required") end return num(a) end
for _, name in ipairs({ "pow", "atan2", "copysign", "drem", "fdim", "fmax", "fmin", "fmod", "hypot", "nextafter",
    "nexttoward", "remainder", "scalb", "scalbln", "ldexp", "jn", "yn" }) do
  local f = LM.f2[name]
  defv(name .. "/2", function(_, a, b) return f(numarg(a), numarg(b)) end)
end
defv("fma/3", function(_, a, b, c) return LM.fma(numarg(a), numarg(b), numarg(c)) end)
local function pair(f) return function(v) local a, b = f(numarg(v)); return newarr({ a, b }) end end
defv("frexp/0", pair(LM.frexp)); defv("modf/0", pair(LM.modf)); defv("lgamma_r/0", pair(LM.lgamma_r))
defv("infinite/0", function() return huge end)
defv("nan/0", function() return 0 / 0 end)
defv("isinfinite/0", function(v) if kind(v) ~= "number" then err(tdesc(v) .. " number required") end local x = num(v); return x == huge or x == -huge end)
defv("isnan/0", function(v) if kind(v) ~= "number" then err(tdesc(v) .. " number required") end local x = num(v); return x ~= x end)
defv("isnormal/0", function(v) if kind(v) ~= "number" then err(tdesc(v) .. " number required") end local x = math.abs(num(v)); return x == x and x ~= huge and x >= 2.2250738585072014e-308 end)
defv("now/0", function() local sec, _, us = vp.wall() return sec + us / 1000000 end)
defv("input_filename/0", function() local f = CTX.filename; if type(f) == "function" then f = f() end return f or NULL end)
defv("builtins/0", function() local r = newarr(); for key in pairs(M.JQ18) do r[#r + 1] = key end; return r end)
-- jv_string_indexes: byte matches, reported as codepoint offsets (jvp_utf8_decode_length steps)
local function strindices(v, x)
  local r = newarr()
  if x == "" then return r end
  local i, lp, n = 1, 1, 0
  while true do
    local a = v:find(x, i, true)
    if not a then break end
    while lp < a do
      local c = v:byte(lp)
      lp = lp + ((c < 0x80) and 1 or (c & 0xE0 == 0xC0) and 2 or (c & 0xF0 == 0xE0) and 3 or 4)
      n = n + 1
    end
    r[#r + 1] = n + 0.0; i = a + 1
  end
  return r
end
defv("_strindices/1", function(v, x)
  if kind(v) ~= "string" then err(tdesc(v) .. " cannot be searched, as it is not a string") end
  if kind(x) ~= "string" then err(tdesc(x) .. " is not a string") end
  return strindices(v, x)
end)
local function indices(v, x)
  local kv, kx = kind(v), kind(x)
  if kv == "null" then return NULL end
  if kv == "string" and kx == "string" then
    if x == "" then return NULL end
    return strindices(v, x)
  end
  if kv == "array" and kx == "array" then return index(v, x) end
  if kv == "array" then return index(v, newarr({ x })) end
  err("Cannot determine indices of " .. tdesc(x) .. " in " .. tdesc(v))
end
defv("indices/1", indices)
defv("index/1", function(v, x) local r = indices(v, x); if r == NULL or #r == 0 then return NULL end return r[1] end)
defv("rindex/1", function(v, x) local r = indices(v, x); if r == NULL or #r == 0 then return NULL end return r[#r] end)
defv("tojson/0", tojson)
defv("env/0", function() return M.environ() end)
defv("halt/0", function() error({ jqerr = NULL, halt = 0 }, 0) end)
def("halt_error/0", function(n, input) error({ jqerr = input, halt = 5 }, 0) end)
def("halt_error/1", function(n, input, env, k, path, args)
  each(args[1], input, env, function(code)
    if kind(code) ~= "number" then err(tdesc(input) .. " halt_error/1: number required") end
    error({ jqerr = input, halt = floor(num(code)) }, 0)
  end)
end)
-- input/inputs (jq 1.7.1 f_input): a parse error of the input is a jq error with the parser's message; at the
-- end of the input, `input` raises "break" (which `inputs` turns into its end)
local function read_input()
  if not CTX.next_input then return nil end
  local ok, v = pcall(CTX.next_input)
  if not ok then
    if type(v) == "table" and v.parse then err(v.parse) end
    error(v, 0)
  end
  return v
end
def("input/0", function(n, input, env, k, path)
  local v = read_input()
  if v == nil then err("break") end
  emitv(k, path, v)
end)
def("inputs/0", function(n, input, env, k, path)
  while true do
    local v = read_input()
    if v == nil then return end
    emitv(k, path, v)
  end
end)
-- debug: the output options without pretty-printing (-S and -a apply); stderr: strings raw, else compact JSON
def("debug/0", function(n, input, env, k, path)
  CTX.err(M.dump(newarr({ "DEBUG:", input }), CTX.debug_opts or { indent = 0 }) .. "\n"); k(input, path)
end)
def("stderr/0", function(n, input, env, k, path)
  CTX.err(kind(input) == "string" and input or tojson(input)); k(input, path)
end)
def("first/1", function(n, input, env, k, path, args)
  local token, got, gv, gp = {}, false, nil, nil
  local ok, e = pcall(ev, args[1], input, env, function(v, p) got, gv, gp = true, v, p; error({ brk = token }, 0) end, path)
  if not ok and not (type(e) == "table" and e.brk == token) then error(e, 0) end
  if got then k(gv, gp) end
end)
def("last/1", function(n, input, env, k, path, args)
  local got, gv, gp = false, nil, nil
  -- (jq's gen_last_1 keeps the value in a variable: not a path)
  ev(args[1], input, env, function(v) got, gv = true, v end, nil)
  if got then emitv(k, path, gv) end
end)
-- Forward the generator's paths, including when nth takes the first remaining item.
def("skip/2", function(n, input, env, k, path, args)
  return each(args[1], input, env, function(count)
    local sign = cmp(count, make_number("0"))
    if sign < 0 then err("skip doesn't support negative count") end
    if sign == 0 then return ev(args[2], input, env, k, path) end
    return ev(args[2], input, env, function(v, p)
      count = arith("-", count, 1.0)
      if count < 0 then return k(v, p) end
    end, path)
  end)
end)
def("limit/2", function(n, input, env, k, path, args)
  each(args[1], input, env, function(lim)
    -- builtin.jq: `if $n > 0 then ... foreach (. - 1) ... elif $n == 0 then empty else error(...)`
    if kind(lim) ~= "number" then
      if cmp(lim, 0.0) <= 0 then err("limit doesn't support negative count") end
      return ev(args[2], input, env, function() arith("-", lim, 1.0) end, nil)
    end
    local max = num(lim)
    if max < 0 or max ~= max then err("limit doesn't support negative count") end
    if max == 0 then return end
    local token, count = {}, 0
    local ok, e = pcall(ev, args[2], input, env, function(v, p)
      count = count + 1
      local ok2, e2 = pcall(k, v, p)
      if not ok2 then error({ passthru = e2 }, 0) end
      if count >= max then error({ brk = token }, 0) end
    end, path)
    if not ok then
      if type(e) == "table" and e.passthru then error(e.passthru, 0) end
      if not (type(e) == "table" and e.brk == token) then error(e, 0) end
    end
  end)
end)
def("isempty/1", function(n, input, env, k, path, args)
  local token, any = {}, false
  local ok, e = pcall(ev, args[1], input, env, function() any = true; error({ brk = token }, 0) end, nil)
  if not ok and not (type(e) == "table" and e.brk == token) then error(e, 0) end
  emitv(k, path, not any)
end)
-- regular expressions: jq 1.7.1's _match_impl (src/builtin.c f_match) on the core's shared PCRE2 module `pcre`
-- (grep-pcre item). jq uses Oniguruma (ONIG_SYNTAX_PERL_NG, UTF-8); PCRE2 in UTF + Unicode-property mode is the
-- same Perl dialect for every regex. Offsets/lengths are counted the way jq counts them
-- (jvp_utf8_decode_length steps, so jq's quirks after empty matches inside a multibyte character are kept).
-- match/test/capture/scan/split/2/splits/sub/gsub are jq 1.7.1's own definitions from builtin.jq (PRELUDE below).
local pcre = require "pcre"
local re_cache = setmetatable({}, { __mode = "v" })
-- jvp_utf8_decode_length
local function dlen(c)
  if not c or c < 0x80 then return 1 elseif c & 0xE0 == 0xC0 then return 2 elseif c & 0xF0 == 0xE0 then return 3 end
  return 4
end
-- codepoint offsets of byte offsets in one subject, counted forward from the last one asked (jq's loop
-- `for (idx = 0; fr < input+b; idx++) fr += decode_length(*fr)`); an ASCII subject counts bytes
local function cp_counter(s)
  if not s:find("[\128-\255]") then return function(b) return b end end
  local fr, idx = 0, 0
  return function(b)
    if b < fr then fr, idx = 0, 0 end
    while fr < b do fr = fr + dlen(s:byte(fr + 1)); idx = idx + 1 end
    return idx
  end
end
-- Oniguruma syntax that PCRE2 reads differently: refused, never matched differently. jq's Oniguruma takes \h and
-- \H as plain letters (PCRE2: horizontal space) and has the absent operator (?~...)
-- Oniguruma's POSIX-bracket properties PCRE2 has no \p name for (\p{Word}, \p{Alnum} ...): written as PCRE2's
-- Unicode-aware POSIX classes (UCP), \w for Word. Oniguruma ignores case, spaces, _ and - in the name
local ONIGPROP = { word = "word", alnum = "alnum", blank = "blank", cntrl = "cntrl", digit = "digit", graph = "graph",
  print = "print", punct = "punct", xdigit = "xdigit" }
local function onig_only(re)
  local i, n, inclass = 1, #re, false
  local out, last = {}, 1
  while i <= n do
    local c = re:sub(i, i)
    if c == "\\" then
      local d = re:sub(i + 1, i + 1)
      if d == "h" or d == "H" then unsupported("regex escape \\" .. d .. " (Oniguruma reads it as a letter, PCRE2 as horizontal space)") end
      if d == "v" or d == "V" then unsupported("regex escape \\" .. d .. " (Oniguruma reads it as a letter, PCRE2 as vertical space)") end
      if d == "C" then unsupported("regex escape \\C (one byte, not one character)") end
      if (d == "p" or d == "P") and re:sub(i + 2, i + 2) ~= "{" then unsupported("regex escape \\" .. d .. " without braces (Oniguruma needs \\" .. d .. "{...})") end
      local pname = (d == "p" or d == "P") and re:match("^{([%a_ %-]+)}", i + 2)
      local px = pname and ONIGPROP[pname:lower():gsub("[_ %-]", "")]
      if px then
        local neg = d == "P"
        local rep = px == "word" and (neg and "\\W" or "\\w") or inclass and "[:" .. (neg and "^" or "") .. px .. ":]" or (neg and "[^[:" or "[[:") .. px .. ":]]"
        out[#out + 1] = re:sub(last, i - 1) .. rep; last = i + 4 + #pname
        i = last
      else i = i + 2 end
    else
      if c == "[" then inclass = true elseif c == "]" then inclass = false
      elseif not inclass and c == "(" and re:sub(i + 1, i + 2) == "?~" then unsupported("regex absent operator (?~...) of Oniguruma")
      elseif not inclass and c == "(" and re:sub(i + 1, i + 2) == "?P" then unsupported("regex group syntax (?P...) of PCRE")
      elseif not inclass and c == "{" and re:find("^{,%d+}", i) then
        -- (Oniguruma: a literal brace; PCRE2 10.43 and later: a quantifier)
        out[#out + 1] = re:sub(last, i - 1) .. "\\{"; last = i + 1
      end
      i = i + 1
    end
  end
  if #out == 0 then return re end
  out[#out + 1] = re:sub(last)
  return concat(out)
end
local function re_compile(re, mods)
  local global, longest, cf, mf = false, false, "UDJ", ""
  if kind(mods) == "string" then
    for c in mods:gmatch(".") do
      if c == "g" then global = true
      elseif c == "i" then cf = cf .. "i"
      elseif c == "x" then cf = cf .. "x"
      -- ONIG_OPTION_MULTILINE = '.' matches a newline
      elseif c == "m" or c == "p" then cf = cf .. "s"
      -- ONIG_OPTION_SINGLELINE: already the Perl_NG default
      elseif c == "s" then
      -- ONIG_OPTION_FIND_LONGEST
      elseif c == "l" then longest = true
      -- ONIG_OPTION_FIND_NOT_EMPTY
      elseif c == "n" then mf = "N"
      else err(mods .. " is not a valid modifier string") end
    end
  elseif mods ~= NULL and mods ~= nil then err(tdesc(mods) .. " is not a string") end
  if not utf8.len(re) then re = sanitize_utf8(re) end
  local key = cf .. "\0" .. re
  local c = re_cache[key]
  if not c then
    local pre = onig_only(re)
    local r, msg, off = pcre.compile(pre, cf)
    if not r then err(re .. " (at offset " .. (off or 0) .. ") is not a valid regex: " .. msg) end
    local _, _, list = r:names()
    c = { re = r, n = r:ncap(), names = list, src = re, cf = cf }
    re_cache[key] = c
  end
  return c, global, longest, mf
end
local function rexec(r, s, init, flags)
  local t, e = r:exec(s, init, flags)
  if t then return { spans = t } end
  return nil, e
end
-- ONIG_OPTION_FIND_LONGEST: the longest match over all start positions >= start (the first one on ties). The DFA
-- gives the longest match at the leftmost start from a position; the search goes on after that start.
local function longest_match(c, s, start, mf)
  local best_b, best_e
  local p = start
  while p <= #s do
    local b, e = c.re:longest(s, p + 1, mf)
    if b == nil then
      if e ~= nil then unsupported("regex flag l with this pattern (the longest-match matcher reports: " .. e .. ")") end
      break
    end
    if not best_b or e - b + 1 > best_e - best_b then best_b, best_e = b - 1, e end
    p = b
  end
  if not best_b then return nil end
  return rexec(c.re, s:sub(1, best_e), best_b + 1, "AE" .. mf) or rexec(c.re, s, best_b + 1, "A" .. mf)
end
local MKEYS = { "offset", "length", "string", "captures" }
local CKEYS, CKEYS0 = { "offset", "length", "string", "name" }, { "offset", "string", "length", "name" }
local function ordered(keys, v) return setmetatable({ k = { unpack(keys) }, v = v }, OBJ) end
-- jq 1.8 f_match: an array of match objects (or, for test, a boolean)
local function match_impl(s, re, mods, test, raw)
  if kind(s) ~= "string" then err(tdesc(s) .. " cannot be matched, as it is not a string") end
  if kind(re) ~= "string" then err(tdesc(re) .. " is not a string") end
  local c, global, longest, mf = re_compile(re, mods)
  -- (jq strings are valid UTF-8; the subject is checked once here, not on every match)
  if not utf8.len(s) then s = sanitize_utf8(s) end
  mf = mf .. "V"
  local result
  if test then result = false else result = newarr() end
  local start, len = 0, #s
  local cp = cp_counter(s)
  local names = c.names
  repeat
    local m, merr
    -- (after an empty match the next search starts one byte on, maybe inside a character: start at the next one)
    local from = start
    while from < len and s:byte(from + 1) & 0xC0 == 0x80 do from = from + 1 end
    if longest then m, merr = longest_match(c, s, from, mf) else m, merr = rexec(c.re, s, from + 1, mf) end
    if not m then
      if merr then err("Regex failure: " .. merr) end
      break
    end
    if test then result = true; break end
    local spans = m.spans
    local b, e = spans[0][1] - 1, spans[0][2]
    local caps = newarr()
    local o
    -- zero-width match
    if e == b then
      local idx = cp(b) + 0.0
      o = ordered(MKEYS, { offset = idx, length = 0.0, string = "", captures = caps })
      for i = 1, c.n do
        if spans[i] then caps[i] = ordered(CKEYS0, { offset = idx, string = "", length = 0.0, name = NULL })
        else caps[i] = ordered(CKEYS0, { offset = -1.0, string = NULL, length = 0.0, name = NULL }) end
      end
      start = e + 1
    else
      local idx = cp(b)
      local l = cp(e) - idx
      o = ordered(MKEYS, { offset = idx + 0.0, length = l + 0.0, string = s:sub(b + 1, e), captures = caps })
      for i = 1, c.n do
        local sp = spans[i]
        if not sp then caps[i] = ordered(CKEYS0, { offset = -1.0, string = NULL, length = 0.0, name = NULL })
        elseif sp[2] < sp[1] then caps[i] = ordered(CKEYS0, { offset = cp(sp[1] - 1) + 0.0, string = "", length = 0.0, name = NULL })
        else
          local ci = cp(sp[1] - 1)
          caps[i] = ordered(CKEYS, { offset = ci + 0.0, length = (cp(sp[2]) - ci) + 0.0, string = s:sub(sp[1], sp[2]), name = NULL })
        end
      end
      start = e
    end
    for _, nm in ipairs(names) do caps[nm[2]].v.name = nm[1] end
    result[#result + 1] = o
    if raw then raw[#raw + 1] = { b, e } end
  until not (global and start <= len)
  if raw then raw.s = s end
  return result
end
M.match_impl = match_impl
-- builtin.jq's sub/3 (a reduce over the matches that builds .result), with the pieces kept in tables
local function sub_impl(input, env, k, path, re, s_node, flags)
  local raw = {}
  local ms = match_impl(input, re, flags, false, raw)
  local s = raw.s
  local res, prev = {}, 0
  for i = 1, #ms do
    local gap = s:sub(prev + 1, raw[i][1])
    local cap = newobj()
    for _, c in ipairs(ms[i].v.captures) do
      if c.v.name ~= NULL then oset(cap, c.v.name, c.v.string) end
    end
    local ins = {}
    each(s_node, cap, env, function(v) ins[#ins + 1] = v end)
    for ix = 1, #ins do
      local v = ins[ix]
      if kind(v) == "string" then v = gap .. v else v = arith("+", gap, v) end
      local r = res[ix]
      if r then r[#r + 1] = v else res[ix] = { v } end
    end
    prev = raw[i][2]
  end
  -- (`// $in`: no match, or s gave no output)
  if #res == 0 then return emitv(k, path, input) end
  local tail = s:sub(prev + 1)
  for ix = 1, #res do
    local r = res[ix]
    r[#r + 1] = tail
    emitv(k, path, concat(r))
  end
end
def("sub/2", function(n, input, env, k, path, args)
  return each(args[1], input, env, function(re) return sub_impl(input, env, k, path, re, args[2], "") end)
end)
def("sub/3", function(n, input, env, k, path, args)
  return each(args[1], input, env, function(re)
    return each(args[3], input, env, function(fl) return sub_impl(input, env, k, path, re, args[2], fl) end)
  end)
end)
def("gsub/2", function(n, input, env, k, path, args)
  return each(args[1], input, env, function(re) return sub_impl(input, env, k, path, re, args[2], "g") end)
end)
def("gsub/3", function(n, input, env, k, path, args)
  return each(args[1], input, env, function(re)
    return each(args[3], input, env, function(fl) return sub_impl(input, env, k, path, re, args[2], arith("+", fl, "g")) end)
  end)
end)
-- builtin.jq's splits/2: the slices between the matches
local function splits_impl(input, k, path, re, flags)
  local raw = {}
  match_impl(input, re, arith("+", flags, "g"), false, raw)
  local s, prev = raw.s, 0
  for i = 1, #raw do
    emitv(k, path, s:sub(prev + 1, raw[i][1]))
    prev = raw[i][2]
  end
  return emitv(k, path, s:sub(prev + 1))
end
def("splits/1", function(n, input, env, k, path, args)
  return each(args[1], input, env, function(re) return splits_impl(input, k, path, re, NULL) end)
end)
def("splits/2", function(n, input, env, k, path, args)
  return each(args[1], input, env, function(re)
    return each(args[2], input, env, function(fl) return splits_impl(input, k, path, re, fl) end)
  end)
end)
def("_match_impl/3", function(n, input, env, k, path, args)
  return cartesian(args, input, env, function(vals) return emitv(k, path, match_impl(input, vals[1], vals[2], vals[3] == true)) end)
end)

defv("format/1", function(v, f)
  if kind(f) ~= "string" then err(tdesc(f) .. " is not a valid format") end
  return apply_format(f, v)
end)
defv("bsearch/1", function(v, x)
  if kind(v) ~= "array" then err(tdesc(v) .. " cannot be searched from") end
  local lo, hi = 0, #v
  while lo < hi do
    local mid = lo + (hi - lo) // 2
    local c = cmp(x, v[mid + 1])
    if c == 0 then return mid + 0.0 elseif c < 0 then hi = mid else lo = mid + 1 end
  end
  return (-1 - lo) + 0.0
end)
defv("input_line_number/0", function()
  local l = CTX.line
  if type(l) == "function" then l = l() end
  return (l or 0) + 0.0
end)
-- dates (UTC)
local function days_from_civil(y, m, d)
  y = (m <= 2) and y - 1 or y
  local era = y // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end
-- broken-down time as jq's tm2jv: [year, month (0-11), day, hours, minutes, seconds (with the fraction), weekday,
-- day of the year]; t: seconds (C's time_t from a double truncates; the fraction is x - floor(x))
local function civil(t)
  local days, rem = t // 86400, t % 86400
  local z = days + 719468
  local era = z // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local d = doy - (153 * mp + 2) // 5 + 1
  local m = mp < 10 and mp + 3 or mp - 9
  if m <= 2 then y = y + 1 end
  local yday = days - days_from_civil(y, 1, 1)
  return y, m, d, rem // 3600, rem % 3600 // 60, rem % 60, (days + 4) % 7, yday
end
local function brokendown(t, frac)
  local y, m, d, h, mi, sec, wd, yd = civil(t)
  return newarr({ y + 0.0, (m - 1) + 0.0, d + 0.0, h + 0.0, mi + 0.0, sec + frac, wd + 0.0, yd + 0.0 })
end
local function secs_of(x)
  if x ~= x or x == huge or x == -huge or math.abs(x) > 6.7e16 then
    err("error converting number of seconds since epoch to datetime")
  end
  local t = x >= 0 and floor(x) or -floor(-x)
  return math.tointeger(t), x - floor(x)
end
local function gmtime(x)
  local t, frac = secs_of(x)
  return brokendown(t, frac)
end
-- the TZ of jq's environment (false: unset, the system's zone) and the UTC offset there at t (core/tz.c)
local function tzof()
  local tz = M.environ().v["TZ"]
  if type(tz) ~= "string" then return false end
  return tz
end
local function localoff(t, tz)
  local z = vp.strftime("%z", t, tz)
  local sg, hh, mm = z:match("^([-+])(%d%d)(%d%d)$")
  if not sg then return 0 end
  local off = tonumber(hh) * 3600 + tonumber(mm) * 60
  return sg == "-" and -off or off
end
local function localtime(x)
  local t, frac = secs_of(x)
  return brokendown(t + localoff(t, tzof()), frac)
end
-- jv2tm: up to 8 numbers (missing ones 0), each truncated to an int; timegm normalises months and days
local function jv2tm(bt)
  local f = {}
  for i = 1, 8 do
    local x = bt[i]
    if x == nil then break end
    if kind(x) ~= "number" or num(x) ~= num(x) then return nil end
    local d = num(x)
    if i == 1 then d = d - 1900 end
    d = d < -2 ^ 31 and -2 ^ 31 or d > 2 ^ 31 - 1 and 2 ^ 31 - 1 or d
    f[i] = math.tointeger(d >= 0 and floor(d) or -floor(-d))
  end
  return f
end
local function timegm(f)
  local y, mo = (f[1] or 0) + 1900, f[2] or 0
  y = y + mo // 12; mo = mo % 12
  return days_from_civil(y, mo + 1, 1) * 86400 + ((f[3] or 0) - 1) * 86400 + (f[4] or 0) * 3600 + (f[5] or 0) * 60 + (f[6] or 0)
end
local function mktime(bt)
  if kind(bt) ~= "array" then err("mktime requires array inputs") end
  local f = jv2tm(bt)
  if not f then err("mktime requires parsed datetime inputs") end
  return timegm(f) + 0.0
end
defv("gmtime/0", function(v) if kind(v) ~= "number" then err("gmtime() requires numeric inputs") end return gmtime(num(v)) end)
defv("localtime/0", function(v) if kind(v) ~= "number" then err("localtime() requires numeric inputs") end return localtime(num(v)) end)
defv("mktime/0", mktime)
local function strftime_any(name, v, f, isloc)
  if kind(v) == "number" then v = isloc and localtime(num(v)) or gmtime(num(v))
  elseif kind(v) ~= "array" then err(name .. " requires parsed datetime inputs") end
  if kind(f) ~= "string" then err(name .. " requires a string format") end
  local tm = jv2tm(v)
  if not tm then err(name .. " requires parsed datetime inputs") end
  local t = timegm(tm)
  if isloc then
    -- mktime: the local wall time back to UTC (the offset at the guess, then at the result)
    local tz = tzof()
    local u = t - localoff(t, tz)
    u = t - localoff(u, tz)
    return vp.strftime(f, u, tz)
  end
  return vp.strftime(f, t, "GMT0")
end
defv("strftime/1", function(v, f) return strftime_any("strftime/1", v, f, false) end)
defv("strflocaltime/1", function(v, f) return strftime_any("strflocaltime/1", v, f, true) end)
local function todate(v) return strftime_any("strftime/1", v, "%Y-%m-%dT%H:%M:%SZ", false) end
defv("todate/0", todate)
defv("todateiso8601/0", todate)
-- strptime in the GNU C library's way (jq's reference is a glibc build): numbers may follow blanks, a blank in the
-- format matches any run of blanks, names match in full or abbreviated (case ignored); the weekday and the day of
-- the year are derived when a date was read, and a week number with a weekday gives the date (glibc's end of
-- __strptime_internal); trailing blanks come back as a 9th element
local DAYNAMES = { "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday" }
local MONNAMES = { "january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
  "november", "december" }
local STRP_ALIAS = { T = "%H:%M:%S", D = "%m/%d/%y", F = "%Y-%m-%d", R = "%H:%M", r = "%I:%M:%S %p",
  c = "%a %b %e %H:%M:%S %Y", x = "%m/%d/%y", X = "%H:%M:%S", h = "%b" }
local function isleap(y) return (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0 end
-- glibc's __mon_yday, both rows in one. A day of the year past December (%j 366 in a common year) stays in December
-- (December 32), as glibc 2.41 gives; a glibc whose loop runs on into the leap row gives a month past 11 (a known
-- difference in t/jq/cases18.sh)
-- (one local, SP, for these helpers: this chunk is near Lua's limit of 200)
local SP = {}
do
local MON_YDAY = { 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365,
  0, 31, 60, 91, 121, 152, 182, 213, 244, 274, 305, 335, 366 }
local function cdiv(a, b) local q = a // b; if a % b ~= 0 and (a < 0) ~= (b < 0) then q = q + 1 end return q end
local function cmod(a, b) return a - cdiv(a, b) * b end
-- glibc's day_of_the_week and day_of_the_year (C division: years before 1 differ from the proleptic calendar)
SP.MON_YDAY, SP.cmod = MON_YDAY, cmod
function SP.wday(tm)
  local cy = 1900 + tm.year - (tm.mon < 2 and 1 or 0)
  local q = cdiv(cy, 4)
  local w = -473 + 365 * (tm.year - 70) + q - cdiv(q, 25) + (cmod(q, 25) < 0 and 1 or 0) + cdiv(cdiv(q, 25), 4)
    + (MON_YDAY[tm.mon + 1] or 0) + tm.mday - 1
  tm.wday = (cmod(w, 7) + 7) % 7
end
function SP.mon_mday(tm, have)
  local base = isleap(1900 + tm.year) and 13 or 0
  local t = 0
  while t < 12 and MON_YDAY[base + t + 1] <= tm.yday do t = t + 1 end
  if not have.mon then tm.mon = t - 1 end
  -- (a day before the year: glibc reads before its table, taken as 0)
  if not have.mday then tm.mday = tm.yday - (MON_YDAY[base + t] or 0) + 1 end
end
end
local function strptime(v, f)
  if kind(v) ~= "string" or kind(f) ~= "string" then err("strptime/1 requires string inputs and arguments") end
  local tm = { year = 0, mon = 0, mday = 0, hour = 0, min = 0, sec = 0, wday = 8, yday = 367 }
  local have = {}
  local i, n = 1, #v
  local function blanks() while i <= n and v:sub(i, i):match("%s") do i = i + 1 end end
  -- (glibc's get_number: no sign)
  local function number(lo, hi, maxd)
    blanks()
    local digits = v:match("^%d+", i)
    if not digits then return nil end
    digits = digits:sub(1, maxd)
    local x = tonumber(digits)
    if x < lo or x > hi then return nil end
    i = i + #digits
    return x
  end
  local function name(list)
    local rest = v:sub(i):lower()
    for k, full in ipairs(list) do
      if rest:sub(1, #full) == full then i = i + #full; return k end
      if rest:sub(1, 3) == full:sub(1, 3) then i = i + 3; return k end
    end
    return nil
  end
  local is_pm, have_I, century, yy, want_xday, week_no
  local function run(fmt)
    local fi = 1
    while fi <= #fmt do
      local c = fmt:sub(fi, fi)
      if c:match("%s") then blanks(); fi = fi + 1
      elseif c ~= "%" then
        if v:sub(i, i) ~= c then return false end
        i = i + 1; fi = fi + 1
      else
        local d = fmt:sub(fi + 1, fi + 1)
        while d == "E" or d == "O" do fi = fi + 1; d = fmt:sub(fi + 1, fi + 1) end
        fi = fi + 2
        local x
        if STRP_ALIAS[d] then
          if not run(STRP_ALIAS[d]) then return false end
        elseif d == "%" then
          blanks()
          if v:sub(i, i) ~= "%" then return false end
          i = i + 1
        elseif d == "n" or d == "t" then blanks()
        elseif d == "Y" then x = number(0, 9999, 4); if not x then return false end tm.year = x - 1900; yy = nil; want_xday = true
        elseif d == "y" then x = number(0, 99, 2); if not x then return false end yy = x; want_xday = true
        elseif d == "C" then x = number(0, 99, 2); if not x then return false end century = x; want_xday = true
        elseif d == "m" then x = number(1, 12, 2); if not x then return false end tm.mon = x - 1; have.mon = true; want_xday = true
        elseif d == "d" or d == "e" then
          x = number(1, 31, 2); if not x then return false end tm.mday = x; have.mday = true; want_xday = true
        elseif d == "H" or d == "k" then x = number(0, 23, 2); if not x then return false end tm.hour = x; have_I = false
        elseif d == "I" or d == "l" then x = number(1, 12, 2); if not x then return false end tm.hour = x % 12; have_I = true
        elseif d == "M" then x = number(0, 59, 2); if not x then return false end tm.min = x
        elseif d == "S" then x = number(0, 61, 2); if not x then return false end tm.sec = x
        elseif d == "j" then x = number(1, 366, 3); if not x then return false end tm.yday = x - 1; have.yday = true
        elseif d == "u" then x = number(1, 7, 1); if not x then return false end tm.wday = x % 7; have.wday = true
        elseif d == "w" then x = number(0, 6, 1); if not x then return false end tm.wday = x; have.wday = true
        elseif d == "U" or d == "W" then
          x = number(0, 53, 2); if not x then return false end week_no = x; have.week = d
        elseif d == "V" or d == "g" then x = number(0, d == "V" and 53 or 99, 2); if not x then return false end
        elseif d == "G" then
          -- (glibc reads the digits and ignores them: the year of a week cannot give a date alone)
          local digits = v:match("^%d+", i)
          if not digits then return false end
          i = i + #digits
        elseif d == "a" or d == "A" then
          blanks(); x = name(DAYNAMES); if not x then return false end tm.wday = x - 1; have.wday = true
        elseif d == "b" or d == "B" then
          blanks(); x = name(MONNAMES); if not x then return false end tm.mon = x - 1; have.mon = true; want_xday = true
        elseif d == "p" then
          blanks()
          local ap = v:sub(i, i + 1):upper()
          if ap == "AM" then is_pm = false elseif ap == "PM" then is_pm = true else return false end
          i = i + 2
        elseif d == "s" then
          x = number(0, 2 ^ 53, 20); if not x then return false end
          local lt = localtime(x + 0.0)
          tm.year, tm.mon, tm.mday = num(lt[1]) - 1900, num(lt[2]), num(lt[3])
          tm.hour, tm.min, tm.sec, tm.wday, tm.yday = num(lt[4]), num(lt[5]), num(lt[6]), num(lt[7]), num(lt[8])
        elseif d == "z" then
          blanks()
          if v:sub(i, i) == "Z" then i = i + 1
          else
            -- (two or four digits, a colon after two; minutes up to 59)
            local zs = v:match("^[-+]%d%d:?%d%d", i) or v:match("^[-+]%d%d", i)
            if not zs then return false end
            if #zs > 3 and tonumber(zs:sub(-2)) >= 60 then return false end
            i = i + #zs
          end
        elseif d == "Z" then
          while i <= n and v:sub(i, i):match("[%a]") do i = i + 1 end
        else
          unsupported("strptime conversion %" .. d)
        end
      end
    end
    return true
  end
  if not run(f) or (i <= n and not v:sub(i, i):match("%s")) then
    err("date \"" .. v .. "\" does not match format \"" .. f .. "\"")
  end
  if have_I and is_pm then tm.hour = tm.hour + 12 end
  if yy then tm.year = yy >= 69 and yy or yy + 100 end
  if century then tm.year = yy and tm.year % 100 + (century - 19) * 100 or (century - 19) * 100 end
  if want_xday and not have.wday then
    if not (have.mon and have.mday) and have.yday then
      SP.mon_mday(tm, have); have.mon, have.mday = true, true
    end
    if tm.year >= -1900 then SP.wday(tm) end
  end
  if want_xday and not have.yday then
    tm.yday = SP.MON_YDAY[(isleap(1900 + tm.year) and 13 or 0) + tm.mon + 1] + tm.mday - 1
  end
  if have.week and have.wday then
    local wd, md, mo, off = tm.wday, tm.mday, tm.mon, have.week == "U" and 0 or 1
    tm.mday, tm.mon = 1, 0
    SP.wday(tm)
    if have.mday then tm.mday = md end
    if have.mon then tm.mon = mo end
    if not have.yday then tm.yday = SP.cmod(7 - (tm.wday - off), 7) + (week_no - 1) * 7 + SP.cmod(wd - off + 7, 7) end
    if not have.mday or not have.mon then SP.mon_mday(tm, have) end
    tm.wday = wd
  end
  local r = newarr({ tm.year + 1900.0, tm.mon + 0.0, tm.mday + 0.0, tm.hour + 0.0, tm.min + 0.0, tm.sec + 0.0,
    tm.wday + 0.0, tm.yday + 0.0 })
  if i <= n then r[#r + 1] = v:sub(i) end
  return r
end
defv("strptime/1", strptime)
local function fromdate(v) return mktime(strptime(v, "%Y-%m-%dT%H:%M:%SZ")) end
defv("fromdate/0", fromdate); defv("fromdateiso8601/0", fromdate)
end

-- jq 1.8.2's `builtins` (name/arity). One of these the engine lacks compiles and fails loudly when evaluated (exit 3);
-- any other unknown name is "not defined" at compile time, as in jq.
local JQ18 = {}
for _, key in ipairs({
  "IN/1", "IN/2", "INDEX/1", "INDEX/2", "JOIN/2", "JOIN/3", "JOIN/4", "abs/0", "acos/0", "acosh/0", "add/0",
  "add/1", "all/0", "all/1", "all/2", "any/0", "any/1", "any/2", "arrays/0", "ascii_downcase/0", "ascii_upcase/0",
  "asin/0", "asinh/0", "atan/0", "atan2/2", "atanh/0", "booleans/0", "bsearch/1", "builtins/0", "capture/1",
  "capture/2", "cbrt/0", "ceil/0", "combinations/0", "combinations/1", "contains/1", "copysign/2", "cos/0",
  "cosh/0", "debug/0", "debug/1", "del/1", "delpaths/1", "drem/2", "empty/0", "endswith/1", "env/0", "erf/0",
  "erfc/0", "error/0", "error/1", "exp/0", "exp10/0", "exp2/0", "explode/0", "expm1/0", "fabs/0", "fdim/2",
  "finites/0", "first/0", "first/1", "flatten/0", "flatten/1", "floor/0", "fma/3", "fmax/2", "fmin/2", "fmod/2",
  "format/1", "frexp/0", "from_entries/0", "fromdate/0", "fromdateiso8601/0", "fromjson/0", "fromstream/1",
  "gamma/0", "get_jq_origin/0", "get_prog_origin/0", "get_search_list/0", "getpath/1", "gmtime/0", "group_by/1",
  "gsub/2", "gsub/3", "halt/0", "halt_error/0", "halt_error/1", "has/1", "have_decnum/0", "have_literal_numbers/0",
  "hypot/2", "implode/0", "in/1", "index/1", "indices/1", "infinite/0", "input/0", "input_filename/0",
  "input_line_number/0", "inputs/0", "inside/1", "isempty/1", "isfinite/0", "isinfinite/0", "isnan/0",
  "isnormal/0", "iterables/0", "j0/0", "j1/0", "jn/2", "join/1", "keys/0", "keys_unsorted/0", "last/0", "last/1",
  "ldexp/2", "length/0", "lgamma/0", "lgamma_r/0", "limit/2", "localtime/0", "log/0", "log10/0", "log1p/0",
  "log2/0", "logb/0", "ltrim/0", "ltrimstr/1", "map/1", "map_values/1", "match/1", "match/2", "max/0", "max_by/1",
  "min/0", "min_by/1", "mktime/0", "modf/0", "modulemeta/0", "nan/0", "nearbyint/0", "nextafter/2", "nexttoward/2",
  "normals/0", "not/0", "now/0", "nth/1", "nth/2", "nulls/0", "numbers/0", "objects/0", "path/1", "paths/0",
  "paths/1", "pick/1", "pow/2", "range/1", "range/2", "range/3", "recurse/0", "recurse/1", "recurse/2",
  "remainder/2", "repeat/1", "reverse/0", "rindex/1", "rint/0", "round/0", "rtrim/0", "rtrimstr/1", "scalars/0",
  "scalb/2", "scalbln/2", "scan/1", "scan/2", "select/1", "setpath/2", "significand/0", "sin/0", "sinh/0",
  "skip/2", "sort/0", "sort_by/1", "split/1", "split/2", "splits/1", "splits/2", "sqrt/0", "startswith/1",
  "stderr/0", "strflocaltime/1", "strftime/1", "strings/0", "strptime/1", "sub/2", "sub/3", "tan/0", "tanh/0",
  "test/1", "test/2", "tgamma/0", "to_entries/0", "toboolean/0", "todate/0", "todateiso8601/0", "tojson/0",
  "tonumber/0", "tostream/0", "tostring/0", "transpose/0", "trim/0", "trimstr/1", "trunc/0", "truncate_stream/1",
  "type/0", "unique/0", "unique_by/1", "until/2", "utf8bytelength/0", "values/0", "walk/1", "while/2",
  "with_entries/1", "y0/0", "y1/0", "yn/2",
}) do JQ18[key] = true end
M.JQ18 = JQ18

-- jq-defined builtins: jq 1.8.2's builtin.jq definitions, except where a native builtin above does the same faster
local PRELUDE = [==[
def values: select(. != null);
def nulls: select(. == null);
def booleans: select(type == "boolean");
def numbers: select(type == "number");
def strings: select(type == "string");
def arrays: select(type == "array");
def objects: select(type == "object");
def iterables: select(type|. == "array" or . == "object");
def scalars: select(type|. != "array" and . != "object");
def map(f): [.[] | f];
def map_values(f): .[] |= f;
def recurse(f): def r: ., (f | r); r;
def recurse(f; cond): def r: ., (f | select(cond) | r); r;
def to_entries: [keys_unsorted[] as $k | {key: $k, value: .[$k]}];
def with_entries(f): to_entries | map(f) | from_entries;
def in(xs): . as $x | xs | has($x);
def all(generator; condition): isempty(generator|condition and empty);
def any(generator; condition): isempty(generator|condition or empty)|not;
def all(condition): all(.[]; condition);
def any(condition): any(.[]; condition);
def all: all(.[]; .);
def any: any(.[]; .);
def nth($n): .[$n];
def nth($n; g): if $n < 0 then error("nth doesn't support negative indices") else first(skip($n; g)) end;
def add(f): reduce f as $x (null; . + $x);
def abs: if . < 0 then - . else . end;
def have_decnum: true;
def have_literal_numbers: true;
def JOIN($idx; idx_expr): [.[] | [., $idx[idx_expr]]];
def JOIN($idx; stream; idx_expr): stream | [., $idx[idx_expr]];
def JOIN($idx; stream; idx_expr; join_expr): stream | [., $idx[idx_expr]] | join_expr;
def isfinite: type == "number" and (isinfinite | not);
def first: .[0];
def last: .[-1];
def until(cond; next): def _until: if cond then . else (next|_until) end; _until;
def while(cond; update): def _while: if cond then ., (update | _while) else empty end; _while;
def repeat(f): def _repeat: f, _repeat; _repeat;
def reverse: [.[length - 1 - range(0;length)]];
def paths: path(..) | select(length > 0);
def paths(node_filter): path(..|select(node_filter))|select(length > 0);
def walk(f): def w: if type == "object" then map_values(w) elif type == "array" then map(w) else . end | f; w;
def transpose: [range(0; map(length)|max // 0) as $i | [.[][$i]]];
def todate: strftime("%Y-%m-%dT%H:%M:%SZ");
def IN(s): any(s == .; .);
def IN(src; s): any(src == s; .);
def INDEX(stream; idx_expr): reduce stream as $row ({}; .[$row|idx_expr|tostring] = $row);
def INDEX(idx_expr): INDEX(.[]; idx_expr);
def finites: select(isfinite);
def normals: select(isnormal);
def error(msg): msg | error;
def combinations: if length == 0 then [] else .[0][] as $x | (.[1:] | combinations) as $w | [$x] + $w end;
def combinations(n): . as $dot | [range(n) | $dot] | combinations;
def indices($i): if type == "array" and ($i|type) == "array" then .[$i]
  elif type == "array" then .[[$i]]
  elif type == "string" and ($i|type) == "string" then _strindices($i)
  else .[$i] end;
def index($i): indices($i) | .[0];
def rindex($i): indices($i) | .[-1:][0];
def ltrimstr($left): if startswith($left) then .[$left | length:] end;
def rtrimstr($right): if endswith($right) then .[:length - ($right | length)] end;
def trimstr($val): ltrimstr($val) | rtrimstr($val);
def pick(pathexps): . as $top | reduce path(pathexps) as $p (null; setpath($p; $top | getpath($p)));
def debug(msg): (msg | debug | empty), .;
def match(re; mode): _match_impl(re; mode; false)|.[];
def match($val): ($val|type) as $vt | if $vt == "string" then match($val; null)
   elif $vt == "array" and ($val | length) > 1 then match($val[0]; $val[1])
   elif $vt == "array" and ($val | length) > 0 then match($val[0]; null)
   else error( $vt + " not a string or array") end;
def test(re; mode): _match_impl(re; mode; true);
def test($val): ($val|type) as $vt | if $vt == "string" then test($val; null)
   elif $vt == "array" and ($val | length) > 1 then test($val[0]; $val[1])
   elif $vt == "array" and ($val | length) > 0 then test($val[0]; null)
   else error( $vt + " not a string or array") end;
def capture(re; mods): match(re; mods) | reduce ( .captures | .[] | select(.name != null) | { (.name) : .string } ) as $pair ({}; . + $pair);
def capture($val): ($val|type) as $vt | if $vt == "string" then capture($val; null)
   elif $vt == "array" and ($val | length) > 1 then capture($val[0]; $val[1])
   elif $vt == "array" and ($val | length) > 0 then capture($val[0]; null)
   else error( $vt + " not a string or array") end;
def scan($re; $flags):
  match($re; "g" + $flags)
    | if (.captures|length > 0)
      then [ .captures | .[] | .string ]
      else .string
      end;
def scan($re): scan($re; null);
def split($re; flags): [ splits($re; flags) ];
def truncate_stream(stream):
  . as $n | null | stream | . as $input | if (.[0]|length) > $n then setpath([0];$input[0][$n:]) else empty end;
]==]
local PRELUDE_ENV
local prelude_keys = {}
function M.prelude_has(key) return prelude_keys[key] ~= nil end
local function prelude_env()
  if PRELUDE_ENV then return PRELUDE_ENV end
  local ast = parse_program(PRELUDE .. " .")
  local env = { funcs = {} }
  local node = ast
  while node.t == "def" do
    local key = node.name .. "/" .. #node.params
    env.funcs[key] = { params = node.params, body = node.body, env = env }
    prelude_keys[key] = true
    node = node.rest
  end
  -- error/1 native is better (message value); remove prelude copy
  env.funcs["error/1"] = nil; prelude_keys["error/1"] = nil
  PRELUDE_ENV = env
  return env
end

local environ_cache
function M.environ()
  if CTX.environ then
    if CTX.env_obj then return CTX.env_obj end
    local o = newobj()
    for key, val in CTX.environ() do oset(o, key, sanitize_utf8(val)) end
    CTX.env_obj = o
    return o
  end
  if environ_cache then return environ_cache end
  local o = newobj()
  local f = io.open("/proc/self/environ", "rb")
  if f then
    local s = f:read("a"); f:close()
    for entry in s:gmatch("([^%z]+)") do
      local key, val = entry:match("^([^=]*)=(.*)$")
      if key then oset(o, key, sanitize_utf8(val)) end
    end
  end
  environ_cache = o
  return o
end

-- Name resolution before anything runs (jq 1.7.1 block_compile / expand_call_arglist): undefined functions,
-- variables and labels are compile errors (exit 3, no output). As in jq, a block's own code is checked first and
-- its subfunctions (def bodies, call arguments) only when that found nothing; a def nothing calls is dropped
-- unchecked (block_drop_unreferenced). -> list of {msg, pos}
local function resolve_names(ast, globals)
  local all = {}
  local function has_func(sc, key)
    while sc do
      if sc.funcs and sc.funcs[key] then return sc.funcs[key] end
      sc = sc.parent
    end
    return BUILTIN[key] ~= nil or prelude_keys[key] ~= nil
  end
  local function has_name(sc, field, name)
    while sc do
      if sc[field] and sc[field][name] then return true end
      sc = sc.parent
    end
    return false
  end
  local block
  -- a constant key that is not a string (jq: gen_const_object / gen_destructure)
  local function constkey(key, ctx)
    while key.t == "paren" do key = key.e end
    if key.t == "lit" and key.pos and kind(key.v) ~= "string" then
      ctx.errs[#ctx.errs + 1] = { msg = "Cannot use " .. kind(key.v) .. " (" .. tojson(key.v) .. ") as object key", pos = key.pos, len = key.len }
    end
  end
  local function walk(n, sc, ctx)
    if type(n) ~= "table" then return end
    local t = n.t
    if t == "call" then
      local key = n.name .. "/" .. #n.args
      local f = has_func(sc, key)
      if not f then
        -- a jq 1.7.1 builtin this engine lacks compiles (jq would run it) and fails loudly only when evaluated
        if not JQ18[key] then
          ctx.errs[#ctx.errs + 1] = { msg = key .. " is not defined", pos = n.pos, len = n.len }
        end
      elseif type(f) == "table" and not f.queued then
        f.queued = true
        ctx.subs[#ctx.subs + 1] = { f.body, f.sc }
      end
      for _, a in ipairs(n.args) do ctx.subs[#ctx.subs + 1] = { a, sc } end
    elseif t == "var" then
      if n.name ~= "ENV" and not globals[n.name] and not has_name(sc, "vars", n.name) then
        ctx.errs[#ctx.errs + 1] = { msg = "$" .. n.name .. " is not defined", pos = n.pos, len = n.len }
      end
    elseif t == "break" then
      if not has_name(sc, "labels", n.name) then
        ctx.errs[#ctx.errs + 1] = { msg = "$*label-" .. n.name .. " is not defined", pos = n.pos }
      end
    elseif t == "def" then
      local key = n.name .. "/" .. #n.params
      local rec = { body = n.body }
      local outer = { parent = sc, funcs = { [key] = rec } }
      local inner = { parent = outer, funcs = {}, vars = {} }
      for _, p in ipairs(n.params) do
        inner.funcs[p.name .. "/0"] = true
        if p.var then inner.vars[p.name] = true end
      end
      rec.sc = inner
      walk(n.rest, outer, ctx)
    elseif t == "as" or t == "asalt" or t == "reduce" or t == "foreach" then
      walk(n.src, sc, ctx)
      local psc = { parent = sc, vars = {} }
      local function pat(p)
        if p.t == "pvar" then psc.vars[p.name] = true
        elseif p.t == "parr" then for _, e in ipairs(p.elems) do pat(e) end
        elseif p.t == "pobj" then
          for _, e in ipairs(p.entries) do
            if e.bind then psc.vars[e.bind] = true end
            constkey(e.key, ctx)
            if e.key.t ~= "lit" then walk(e.key, psc, ctx) end
            if e.pat then pat(e.pat) end
          end
        end
      end
      for _, p in ipairs(n.pats or { n.pat }) do pat(p) end
      if t == "as" or t == "asalt" then walk(n.body, psc, ctx)
      else walk(n.init, sc, ctx); walk(n.upd, psc, ctx); walk(n.ext, psc, ctx) end
    elseif t == "label" then
      walk(n.body, { parent = sc, labels = { [n.name] = true } }, ctx)
    elseif t == "str" then
      for _, part in ipairs(n.parts) do if type(part) == "table" then walk(part.e, sc, ctx) end end
    elseif t == "object" then
      for _, e in ipairs(n.entries) do constkey(e.key, ctx); walk(e.key, sc, ctx); walk(e.val, sc, ctx) end
    elseif t == "if" then
      for _, c in ipairs(n.conds) do walk(c[1], sc, ctx); walk(c[2], sc, ctx) end
      walk(n.els, sc, ctx)
    else
      for _, f in ipairs({ "target", "key", "from", "to", "a", "b", "e", "body", "catch", "lhs", "rhs" }) do
        if n[f] then walk(n[f], sc, ctx) end
      end
    end
  end
  block = function(n, sc)
    local ctx = { errs = {}, subs = {} }
    walk(n, sc, ctx)
    for _, e in ipairs(ctx.errs) do all[#all + 1] = e end
    if #ctx.errs == 0 then for _, sub in ipairs(ctx.subs) do block(sub[1], sub[2]) end end
  end
  block(ast, nil)
  return all
end
-- "MSG at <top-level>, line N:\nLINE" + one space per byte before the location (locfile_locate)
local function locate(src, pos, msg, len)
  if pos > #src then pos = math.max(#src, 1) end
  local ls, line = 1, 1
  while true do
    local nl = src:find("\n", ls, true)
    if not nl or nl >= pos then break end
    ls = nl + 1; line = line + 1
  end
  local le = src:find("\n", ls, true)
  local text = src:sub(ls, le and le - 1 or #src)
  text = text:match("^[^%z]*")
  len = math.max(1, math.min(len or 1, #text - (pos - ls)))
  return msg .. " at <top-level>, line " .. line .. ", column " .. (pos - ls + 1) .. ":\n    " .. text .. "\n    "
    .. string.rep(" ", pos - ls) .. string.rep("^", len)
end
---------------------------------------------------------------------------------------------------------------
-- public API
---------------------------------------------------------------------------------------------------------------
-- compile: returns prog = {ast, env}
function M.compile(src, opts)
  opts = opts or {}
  -- (jq reads the program text as a jv string: bad UTF-8 becomes U+FFFD)
  src = sanitize_utf8(src)
  local okp, ast = pcall(parse_program, src)
  if not okp then
    local e = ast
    if type(e) == "table" and e.compile and e.pos then error({ compile_errors = { locate(src, e.pos, "jq: error: " .. e.compile, e.len) } }, 0) end
    error(e, 0)
  end
  local env = { parent = prelude_env(), vars = {} }
  local named = newobj()
  for _, kv in ipairs(opts.named or {}) do env.vars[kv[1]] = kv[2]; oset(named, kv[1], kv[2]) end
  local globals = { ARGS = true }
  for key in pairs(env.vars) do globals[key] = true end
  local errs = resolve_names(ast, globals)
  if #errs > 0 then
    local msgs = {}
    for i, e in ipairs(errs) do msgs[i] = locate(src, e.pos, "jq: error: " .. e.msg, e.len) end
    error({ compile_errors = msgs }, 0)
  end
  local args = newobj()
  oset(args, "positional", newarr(opts.positional or {}))
  oset(args, "named", named)
  env.vars["ARGS"] = args
  env.vars["__prog_name"] = nil
  return { ast = ast, env = env }
end
-- the program's syntax and names, nothing compiled (dialectsh --check on a dsh jq { } block): -> a list of
-- {pos = byte index in src, msg = text}, empty when it is good; vars: the names of the variables bound from outside
function M.syntax(src, vars)
  if src:find("[\128-\255]") then src = sanitize_utf8(src) end
  local okp, ast = pcall(parse_program, src)
  if not okp then
    local e = ast
    if type(e) == "table" and e.compile then return { { pos = e.pos or #src + 1, msg = e.compile } } end
    if type(e) == "table" and e.unsupported then return { { pos = #src + 1, msg = "unsupported: " .. tostring(e.unsupported) } } end
    error(e, 0)
  end
  local globals = { ARGS = true }
  for _, n in ipairs(vars or {}) do globals[n] = true end
  local o = {}
  for i, e in ipairs(resolve_names(ast, globals)) do o[i] = { pos = e.pos, msg = e.msg } end
  return o
end
-- exec: calls emit(value) for each output; errors propagate as {jqerr=}, {unsupported=}, {compile=}
function M.exec(prog, input, emit, ctx)
  local saved = CTX
  ctx = ctx or {}
  if not ctx.err then ctx.err = stderr_write end
  CTX = ctx
  local ok, e = pcall(ev, prog.ast, input, prog.env, function(v) emit(v) end, nil)
  CTX = saved
  if not ok then
    if type(e) == "table" and e.brk then error({ jqerr = "break" }, 0) end
    -- jq's own stack lives on the heap; ours is Lua's, so very deep non-tail recursion is refused loudly
    if type(e) == "string" and (e:find("stack overflow", 1, true) or e:find("error in error handling", 1, true)) then
      unsupported("recursion or nesting deeper than dialectsh's jq evaluator allows (Lua stack exhausted)")
    end
    error(e, 0)
  end
end

-- the stream events of a value ([path, leaf] and closing [path]), as --stream hands them out
function M.tostream_list(v)
  local out = {}
  M.tostream(v, function(e) out[#out + 1] = e end)
  return out
end
-- -C colours: jq 1.8's defaults for null:false:true:numbers:strings:arrays:objects:object keys, then $JQ_COLORS
-- over them field by field; a field other than digits and ';' rejects the whole setting (defaults + jq's warning)
local DEFCOLORS = { "0;90", "0;39", "0;39", "0;39", "0;32", "1;39", "1;39", "1;34" }
function M.colors(spec)
  local c, warn = {}, nil
  for i, d in ipairs(DEFCOLORS) do c[i] = d end
  if spec and spec ~= "" then
    local i = 0
    for f in (spec .. ":"):gmatch("([^:]*):") do
      i = i + 1
      if i > 8 then break end
      if not f:match("^[0-9;]*$") or #f > 12 then
        for j, d in ipairs(DEFCOLORS) do c[j] = d end
        warn = "Failed to set $JQ_COLORS\n"
        break
      end
      -- (an empty object-key field keeps its default)
      if not (i == 8 and f == "") then c[i] = f end
    end
  end
  for i = 1, 8 do c[i] = "\27[" .. c[i] .. "m" end
  return c, warn
end
function M.errmsg(e)
  if type(e) ~= "table" then return tostring(e) end
  if e.unsupported then return "jq-lite: unsupported: " .. e.unsupported end
  if e.compile then return "jq: error: " .. e.compile end
  if e.parse then return "jq: error: " .. e.parse end
  if e.jqerr ~= nil then
    if kind(e.jqerr) == "string" then return "jq: error: " .. e.jqerr end
    return "jq: error (not a string): " .. tojson(e.jqerr)
  end
  return tostring(e)
end

return M
