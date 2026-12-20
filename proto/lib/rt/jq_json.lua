-- SPDX-License-Identifier: MIT
-- rt/jq_json.lua: JSON text to jq values (a port of jq 1.7.1's jv_parse.c) and values to JSON text (jq.dump),
-- for lib/rt/jq.lua; the shared names come and go through J (rt/jq_value.lua). MIT
local J = R.need("jq_value")
local ARR, concat, fmt, fmt_double, kind, LNUM, M = J.ARR, J.concat, J.fmt, J.fmt_double, J.kind, J.LNUM, J.M
local make_number, newarr, newobj, NULL, numstr, OBJ = J.make_number, J.newarr, J.newobj, J.NULL, J.numstr, J.OBJ
local oset = J.oset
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
  if c == "'" then return nil, [[Invalid string literal; expected ", but got ']] end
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
    if p.sp >= J.MAX_DEPTH then return "Exceeds depth limit for parsing" end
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
    if depth >= J.MAX_DEPTH then error(FAST_BAD, 0) end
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
    if depth >= J.MAX_DEPTH then error(FAST_BAD, 0) end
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
local TOO_DEEP = "<skipped: too deep>"
local function cdump(v, opts, out, level)
  if level > J.MAX_DEPTH then out[#out + 1] = TOO_DEEP; return end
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
    if level > J.MAX_DEPTH then n = n + 1; out[n] = TOO_DEEP; return end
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
J.esc_in, J.sanitize_utf8, J.sorted_keys, J.tojson = esc_in, sanitize_utf8, sorted_keys, tojson
return J
