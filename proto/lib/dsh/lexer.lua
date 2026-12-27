-- SPDX-License-Identifier: MIT
-- Tokens, string parts and interpolation spans for lib/fe_dsh.lua. I holds the shared locals.
return function(I, subexpr)
  local KW, OPS1, OPS2, OPS3, concat, exactnum = I.KW, I.OPS1, I.OPS2, I.OPS3, I.concat, I.exactnum
  local fail, find, lineof, match, sink, src = I.fail, I.find, I.lineof, I.match, I.sink, I.src
  local sub = I.sub
  local lex
  local span = sink and function(c, a, z, x)
    sink(c, a, z, x)
  end  -- strings swap the sink while their ${ } is read
  -- lexer -------------------------------------------------------------------
  local icache = {}  -- ${ } of strings: position of '{' -> {node, after, spans}
  local function interp(p)  -- read with the whole grammar (blocks too), once; returns the position after '}'
    local c = icache[p]
    if c then
      return c.after
    end
    local saved, buf = sink, nil
    if sink then
      buf = {}
      sink = function(...)
        buf[#buf + 1] = table.pack(...)
      end
    end
    local ok, node, after = pcall(subexpr, p)
    sink = saved
    if not ok then
      if type(node) == "table" and node.eof then
        fail(p, "D1", "unfinished ${", true)
      end
      error(node, 0)
    end
    icache[p] = {node = node, after = after, spans = buf}
    return after
  end
  function lex(p)
    local nl = false
    if p == 1 and sub(src, 1, 3) == "\239\187\191" then
      p = 4
    end  -- a UTF-8 BOM before line 1 (an editor's), as Kotlin's compiler takes it
    while true do
      p = match(src, "^[ \t\r\f\v]*()", p)
      local c, d = sub(src, p, p), sub(src, p + 1, p + 1)
      if c == "\n" then
        nl = true
        p = p + 1
      elseif c == "/" and d == "/" then
        -- Python's a // 2 (and x //= 2) would be a comment that quietly leaves a: after an operand, a comment
        -- that starts like a divisor (a number, a '(', a name before ')' ']' ',' or an operator) is refused
        -- (a result comment, println(x)    // 3 4 5, has more blanks before it and no open bracket: it stays a comment)
        local ln = match(sub(src, 1, p - 1), "[^\n]*$")
        local gap, after = match(ln, "[%w_%)%]]([ \t]*)$"), sub(src, p + 2, p + 40)
        local open = 0
        for ch in ln:gsub('"[^"]*"', ""):gmatch("[%(%)%[%]]") do
          open = open + ((ch == "(" or ch == "[") and 1 or -1)
        end
        local divisor = match(after, "^[ \t]*%-?[%d(]") or match(after, "^[ \t]*[%a_][%w_%.]*[ \t]*[%)%],%+%-%*/%%]")
        if gap and (match(after, "^=") or (divisor and (open > 0 or #gap <= 1))) then
          -- what makes a real comment pass: two blanks before it, or outside brackets /* … */
          local keep = match(after, "^=") and "" or open > 0 and "; a comment here goes in /* … */ or on a line of its own"
            or "; for a comment here put two blanks before '//'"
          fail(p, "D2", "'//' starts a comment in dialectsh script, so this line would end before it; for integer \z
            division write a div b (x = x div 2 for //=; a.floorDiv(b) rounds down)" .. keep)
        end
        p = find(src, "\n", p, true) or #src + 1
      elseif c == "/" and d == "*" then
        local depth, x = 1, p + 2
        while depth > 0 do
          local a, _, w = find(src, "([/*])", x)
          if not a then
            fail(p, "D1", "unfinished comment", true)
          end
          if w == "/" and sub(src, a + 1, a + 1) == "*" then
            depth = depth + 1
            x = a + 2
          elseif w == "*" and sub(src, a + 1, a + 1) == "/" then
            depth = depth - 1
            x = a + 2
          else
            x = a + 1
          end
        end
        if find(sub(src, p, x - 1), "\n", 1, true) then
          nl = true
        end
        p = x
      else
        break
      end
    end
    if p > #src then
      return {t = "eof", v = "<eof>", a = p, z = p - 1, nl = true}
    end
    local c = sub(src, p, p)
    local n = match(src, "^[%a_][%w_]*", p)
    if n then
      return {t = KW[n] and "kw" or "name", v = n, a = p, z = p + #n - 1, nl = nl}
    end
    if find(c, "%d") then
      local h = match(src, "^0[xX][%x_]+", p)
      local s = h or match(src, "^%d[%d_]*", p)
      local e = p + #s
      local float = false
      if not h then
        local fr = match(src, "^%.%d[%d_]*", e)
        if fr then
          s = s .. fr
          e = e + #fr
          float = true
        end
        local ex = match(src, "^[eE][+-]?%d+", e)
        if ex then
          s = s .. ex
          e = e + #ex
          float = true
        end
      end
      if find(src, "^[%a_]", e) then
        local w = match(src, "^(%a+)", e)
        local hint = (w == "ms" or w == "s" or w == "m" or w == "h" or w == "us" or w == "ns" or w == "min")
          and "; durations are numbers of seconds: 1.5, not 1500ms"
          or (w and find(w, "^[bBoO]") and sub(src, e - 1, e - 1) == "0") and "; dialectsh script has no binary or octal literals (hex is 0x1F)" or ""
        fail(e, "D2", "a number cannot be followed by a letter" .. hint)
      end
      local clean = s:gsub("_", "")
      -- 2^63 itself is the magnitude of the least integer: the parser takes it after a unary minus only (edge)
      local edge = false
      if float and not exactnum(clean) and exactnum("-" .. clean) then
        edge = true
      end
      if not float then
        local v = tonumber(clean)  -- Lua would make a big one a float (decimal) or wrap it (hex): a quiet guess
        if not h and clean:gsub("^0+(%d)", "%1") == "9223372036854775808" then
          edge = true
          clean = "9223372036854775808"
        elseif math.type(v) ~= "integer" or v < 0 or (h and #clean:gsub("^0[xX]0*", "") > 16) then
          fail(p, "D2", "the integer " .. s .. " does not fit in dialectsh's integers (64 bits, the largest is \z
            9223372036854775807); for an approximate value write a Double: " .. (h and "1.0e19" or clean .. ".0") .. ".toDouble()")
        end
      end
      return {t = "num", v = clean, float = float, a = p, z = e - 1, nl = nl, edge = edge}
    end
    local ips  -- positions of the ${ } of a string
    if c == '"' and sub(src, p, p + 2) == '"""' then
      local x = p + 3
      while true do
        local a = find(src, '["$]', x)
        if not a then
          fail(p, "D1", "unfinished \"\"\" string", true)
        end
        if sub(src, a, a + 2) == '"""' then
          while sub(src, a + 3, a + 3) == '"' do
            a = a + 1
          end
          return {t = "str", kind = "raw", a = p, z = a + 2, nl = nl, ips = ips}
        elseif sub(src, a, a + 1) == "${" then
          x = interp(a + 1)
          ips = ips or {}
          ips[#ips + 1] = a + 1
        else
          x = a + 1
        end
      end
    elseif c == '"' then
      local x = p + 1
      while true do
        local a = find(src, '["$\\\n]', x)
        if not a or sub(src, a, a) == "\n" then
          fail(p, "D1", "unfinished string; a \"…\" string ends on its line, \"\"\"…\"\"\" may span lines", not a)
        end
        local w = sub(src, a, a)
        if w == '"' then
          return {t = "str", kind = "dq", a = p, z = a, nl = nl, ips = ips}
        elseif w == "\\" then
          x = a + 2
        elseif sub(src, a + 1, a + 1) == "{" then
          x = interp(a + 1)
          ips = ips or {}
          ips[#ips + 1] = a + 1
        else
          x = a + 1
        end
      end
    elseif c == "'" then
      local x = p + 1
      while true do
        local a = find(src, "['\\\n]", x)
        if not a or sub(src, a, a) == "\n" then
          fail(p, "D1", "unfinished string", not a)
        end
        if sub(src, a, a) == "'" then
          return {t = "str", kind = "sq", a = p, z = a, nl = nl}
        end
        x = a + 2
      end
    end
    local o3, o2 = sub(src, p, p + 2), sub(src, p, p + 1)
    -- dsh has no '~' operator
    if o3 == "==~" then
      fail(p, "D2", "dialectsh script has no '==~' (Groovy's whole match): write re { … }.matches(s)")
    end
    if o2 == "~/" then
      fail(p, "D2", "dialectsh script has no '~/' (Dart's): integer division is a div b (toward zero, as Kotlin's Int / \z
        Int and Groovy's intdiv); a.floorDiv(b) rounds down")
    end
    if o2 == "=>" then
      fail(p, "D2", "dialectsh script has no '=>': a lambda is { x -> x * 2 }, a function fun f(x) = x * 2")
    end
    if o2 == "=~" then
      fail(p, "D2", "dialectsh script has no '=~' (Groovy's find): write re { … }.find(s), or re { … }.containsMatchIn(s) for a Boolean")
    end
    if OPS3[o3] then
      return {t = "op", v = o3, a = p, z = p + 2, nl = nl}
    end
    if OPS2[o2] then
      return {t = "op", v = o2, a = p, z = p + 1, nl = nl}
    end
    if OPS1[c] then
      return {t = "op", v = c, a = p, z = p, nl = nl}
    end
    if c:byte() >= 0x80 then  -- a whole UTF-8 character, not its first byte
      local ch = src:match("^[\192-\247][\128-\191]*", p)
      if not ch or utf8.len(ch) ~= 1 then
        fail(p, "D2", ("unexpected byte \\x%02X (not UTF-8 text)"):format(c:byte()))
      end
      fail(p, "D2", "unexpected character '" .. ch .. "': names are ASCII letters, digits and _; write text in quotes (a map key as [\"" .. ch .. "\": …])")
    end
    fail(p, "D2", "unexpected character '" .. c .. "'")
  end
  local LP, LT  -- the last token lexed (a peek is usually advanced next)
  local function lexat(p)
    if p ~= LP then
      LT = lex(p)
      LP = p
    end
    return LT
  end
  local function strparts(tok)  -- list of {lit = text, line} | {node, paren}
    local kind, parts = tok.kind, {}
    local a, z = tok.a + (kind == "raw" and 3 or 1), tok.z - (kind == "raw" and 3 or 1)
    if kind == "raw" then
      while sub(src, z + 1, z + 1) == '"' and z + 3 < tok.z do
        z = z + 1
      end
    end
    local buf, bl = {}, lineof(a)
    local function flush()
      if #buf > 0 then
        parts[#parts + 1] = {lit = concat(buf), line = bl}
        buf = {}
      end
    end
    local p = a
    while p <= z do
      local c = sub(src, p, p)
      if c == "\n" then
        buf[#buf + 1] = "\n"
        flush()
        p = p + 1
        bl = lineof(p)
      elseif c == "\\" and kind ~= "raw" then
        local x = sub(src, p + 1, p + 1)
        local E = {n = "\n", t = "\t", r = "\r", ["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["$"] = "$", ["0"] = "\0", b = "\b"}
        if E[x] then
          buf[#buf + 1] = E[x]
          p = p + 2
        elseif x == "u" then
          local h = match(src, "^%x%x%x%x", p + 2)
          if not h then
            fail(p, "D7", "\\u needs four hex digits")
          end
          -- a UTF-16 surrogate pair (Kotlin's "\uD83D\uDE00") is one character; half of one is no character
          local cp, lo = tonumber(h, 16), match(src, "^\\u([dD][c-fC-F]%x%x)", p + 6)
          if cp >= 0xD800 and cp < 0xDC00 and lo then
            cp = 0x10000 + (cp - 0xD800) * 0x400 + (tonumber(lo, 16) - 0xDC00)
            p = p + 6
          elseif cp >= 0xD800 and cp < 0xE000 then
            fail(p, "D7", "\\u" .. h .. " is half of a UTF-16 surrogate pair, not a character; write the pair (\\uD83D\\uDE00) or the character itself")
          end
          buf[#buf + 1] = utf8.char(cp)
          p = p + 6
        else
          fail(p, "D7", "unknown escape '\\" .. x .. "'; the escapes are \\n \\t \\r \\b \\0 \\\\ \\\" \\' \\$ and \\uXXXX (a backslash itself is \\\\)")
        end
      elseif c == "$" and kind ~= "sq" and sub(src, p + 1, p + 1) == "{" then
        flush()
        interp(p + 1)
        local ic = icache[p + 1]
        parts[#parts + 1] = {node = ic.node, paren = true, src = match(sub(src, p + 2, ic.after - 2), "^%s*(.-)%s*$")}
        p = ic.after
        bl = lineof(p)
      elseif c == "$" and kind ~= "sq" and find(src, "^[%a_]", p + 1) then
        local n = match(src, "^[%a_][%w_]*", p + 1)
        flush()
        parts[#parts + 1] = {node = {k = "name", n = n, at = p + 1}, src = n}
        p = p + 1 + #n
        bl = lineof(p)
        -- "$m.key": the value is checked when the template runs (__d.tdot): a map, a list or a value with that member
        -- is an error naming ${m.key}; text and numbers keep Kotlin's meaning ("$name.txt")
        local dw = match(src, "^%.([%a_][%w_]*)", p)
        if dw and p + #dw <= z then
          parts[#parts].dot = dw
        end
      else
        -- (up to a quote, which can only be the end or a character of a raw text: not to the end of the line each time)
        local s = match(src, kind == "sq" and "^[^\\\n']+" or kind == "raw" and "^[^$\n\"]+" or "^[^\\$\n\"]+", p) or c
        if p + #s - 1 > z then
          s = sub(src, p, z)
        end
        buf[#buf + 1] = s
        p = p + #s
      end
    end
    flush()
    if kind == "raw" then  -- trimIndent: drop a blank first and last line, remove the common indentation
      local lines, cur = {}, {}
      for _, x in ipairs(parts) do
        cur[#cur + 1] = x
        if x.lit and sub(x.lit, -1) == "\n" then
          lines[#lines + 1] = cur
          cur = {}
        end
      end
      lines[#lines + 1] = cur
      local function blank(l)
        for _, x in ipairs(l) do
          if x.node or find(x.lit, "%S") then
            return false
          end
        end
        return true
      end
      if #lines > 1 and blank(lines[1]) then
        table.remove(lines, 1)
      end
      if #lines > 1 and blank(lines[#lines]) then
        table.remove(lines)
        local l = lines[#lines]
        if l and #l > 0 then
          local x = l[#l]
          if x.lit then
            x.lit = x.lit:gsub("\n$", "")
          end
        end
      end
      local ind
      for _, l in ipairs(lines) do
        if not blank(l) then
          local w = l[1] and l[1].lit and #match(l[1].lit, "^[ \t]*") or 0
          if not ind or w < ind then
            ind = w
          end
        end
      end
      ind = ind or 0
      parts = {}
      for _, l in ipairs(lines) do
        for i, x in ipairs(l) do
          if i == 1 and x.lit then
            x.lit = sub(x.lit, math.min(ind, #match(x.lit, "^[ \t]*")) + 1)
          end
          if not x.lit or x.lit ~= "" then
            parts[#parts + 1] = x
          end
        end
      end
    end
    return parts
  end
  return span, lex, lexat, icache, strparts
end
