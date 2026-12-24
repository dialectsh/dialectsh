-- SPDX-License-Identifier: MIT
-- rt/bash_printf.lua: echo and printf.
local R, vp = R, vp
local X = R.need("bash")
local BB = X.BB
local concat = table.concat
local sub, find, match, gsub, byte, char, format = string.sub, string.find, string.match, string.gsub, string.byte, string.char, string.format
local tointeger = math.tointeger
local say = X.say
local Options = R.need("bash_options")
local usage = Options.usage
local out = Options.out

-- echo, printf -------------------------------------------------------------------------------
BB.echo = function(S, a)
  local i, nl, esc = 2, true, S.shopt.xpg_echo or false
  -- (posix mode with xpg_echo: no options, every word is printed)
  local noopt = esc and S.opts.posix
  while a[i] and match(a[i], "^%-[neE]+$") and not noopt do
    for c in sub(a[i], 2):gmatch(".") do
      if c == "n" then
        nl = false
      elseif c == "e" then
        esc = true
      else
        esc = false
      end
    end
    i = i + 1
  end
  local t = concat(a, " ", i)
  if esc then
    local x, stop = X.escapes(t, false)
    if stop then
      out(x)
      return 0
    end
    t = x
  end
  local ok, e, no = vp.write(1, nl and t .. "\n" or t)
  if not ok then
    return X.wfail(S, "echo", e, no)
  end
  return 0
end

-- a failed write: a closed pipe ends the writer as SIGPIPE would (unless ignored or trapped); else bash's message.
-- PIPE ignored when the shell started counts as ignored (the top-level shell keeps it in startign, not in S.traps)
function X.wfail(S, who, e, no)
  -- the EXIT trap runs first (the pending SIGPIPE is taken)
  if no == 32 and S.traps[13] == nil and not R.startign(S, 13) then
    vp.pending(13)
    __onsignal(13)
  end
  say(S, who .. ": write error: " .. tostring(e))
  return 1
end
local function unsigned(x)
  if x >= 0 then
    return tostring(x)
  end
  local q = (x >> 1) // 5
  local r = x - q * 10
  return tostring(q) .. tostring(r)
end
-- a numeric argument of printf
local function pnum(S, s, bad, uns)
  if s == nil then
    return 0
  end
  -- (a plain decimal of up to 18 characters: its value, which the steps below come to)
  if #s <= 18 and find(s, "^%-?[1-9]%d*$") then
    return tointeger(tonumber(s))
  end
  local c = sub(s, 1, 1)
  if c == "'" or c == '"' then
    local r = sub(s, 2)
    if r == "" then
      return 0
    end
    return X.qcode(S, r)
  end
  local t = match(s, "^%s*(.-)$")
  local neg = false
  local body = t
  if sub(body, 1, 1) == "-" then
    neg = true
    body = sub(body, 2)
  elseif sub(body, 1, 1) == "+" then
    body = sub(body, 2)
  end
  -- strtoimax: the longest valid prefix in base 16 (0x), 8 (0) or 10; a decimal beyond 64 bits is clamped
  local base, digits, pat = 10, body, "^%d+"
  -- (bash 5.3 also takes 0b: binary)
  if match(body, "^0[xX]") then
    base, digits, pat = 16, sub(body, 3), "^%x+"
  elseif match(body, "^0[bB]") then
    base, digits, pat = 2, sub(body, 3), "^[01]+"
  elseif match(body, "^0") then
    base, pat = 8, "^[0-7]+"
  end
  local lead = match(digits, pat) or ""
  local v, over = 0, false
  for h in lead:gmatch(".") do
    local d = tonumber(h, 16)
    -- the bits a hex/octal/binary digit shifts out
    local sh = base == 16 and 60 or base == 2 and 63 or 61
    if over then
    elseif uns then
      -- strtoumax: 64 bits unsigned
      if base == 10 and (math.ult(1844674407370955161, v) or (v == 1844674407370955161 and d > 5)) then
        over = true
      elseif base ~= 10 and (v >> sh) ~= 0 then
        over = true
      end
    elseif base ~= 10 then
      -- strtoimax: beyond 2^63-1 (2^63 negated) is out of range
      local nv = v * base + d
      if (v >> sh) ~= 0 or (nv < 0 and not (neg and nv == math.mininteger)) then
        over = true
      end
    elseif base == 10 and v < 0 then
      over = true
      -- (past the least: -2^63 and a digit more)
    elseif base == 10 and (v > (math.maxinteger - d) // 10) then
      if not (neg and v == (math.maxinteger - d + 1) // 10 and (math.maxinteger - d + 1) % 10 == 0) then
        over = true
      end
    end
    v = v * base + d
  end
  local whole = lead ~= "" and #lead == #digits
  -- (out of range told only of a number that is all digits; text after it makes it invalid, the value clamped)
  if over then
    if whole then
      say(S, "printf: " .. s .. ": Numerical result out of range")
      bad[1] = true
    end
    v = uns and -1 or neg and math.mininteger or math.maxinteger
    if whole then
      return v
    end
  else
    if neg then
      v = -v
    end
    if whole then
      return v
    end
  end
  -- (the wording from how the text starts: 0x hex, 0 octal; a sign or a blank before them makes it a number)
  say(S, "printf: " .. s .. ": " .. (match(s, "^0[xX]") and "invalid hex number" or match(s, "^0%d") and "invalid octal number" or "invalid number"))
  bad[1] = true
  return v
end
-- 'c as a number: the character's code in a multibyte locale (a byte of none: the byte), else the first byte
function X.qcode(S, r)
  if X.ismb(S) then
    local p = X.mbpieces(sub(r, 1, 4))[1]
    if #p[1] > 1 or p[3] then
      return utf8.codepoint(p[1])
    end
  end
  return byte(r)
end
-- LC_NUMERIC as the shell's variables set it (LC_ALL, LC_NUMERIC, LANG), nil for C; and its decimal point (one byte)
function X.numname(S)
  local V = S.vars
  for _, n in ipairs({"LC_ALL", "LC_NUMERIC", "LANG"}) do
    local r = V[n]
    if r and r.v and r.v ~= "" then
      if r.v == "C" or r.v == "POSIX" then
        return nil
      end
      return r.v
    end
  end
  return nil
end
function X.radix(S)
  local nm = X.numname(S)
  if not nm then
    return "."
  end
  local r = vp.radix(nm)
  return #r == 1 and r or "."
end
local function pfloat(S, s, bad)
  if s == nil then
    return 0.0
  end
  if s == "" then
    say(S, "printf: : invalid number")
    bad[1] = true
    return 0.0
  end
  local c = sub(s, 1, 1)
  if c == "'" or c == '"' then
    local r = sub(s, 2)
    local v = r == "" and 0 or X.qcode(S, r)
    return v, tostring(v)
  end
  -- strtold: the longest prefix that is a number (blanks before it); what follows makes it invalid, the prefix kept
  local t = match(s, "^%s*(.*)$")
  -- (the decimal point is LC_NUMERIC's, one byte: read as "." here, "." itself then no number's; the text given
  -- to strtold has the locale's again)
  local rx = X.radix(S)
  if rx ~= "." then
    t = gsub(gsub(t, "%.", "\1"), rx:gsub("%p", "%%%0"), ".")
  end
  -- (text: the number as written, for strtold)
  local v, used, text
  local sg, w = match(string.lower(t), "^([+-]?)(%a*)")
  local word = sub(w, 1, 8) == "infinity" and 8 or sub(w, 1, 3) == "inf" and 3 or sub(w, 1, 3) == "nan" and 3 or nil
  -- (nan(chars): its letters, digits and _ in the parentheses taken too)
  if word == 3 and sub(w, 1, 3) == "nan" then
    local p = match(t, "^%([%w_]*%)", #sg + 4)
    if p then
      word = 3 + #p
    end
  end
  if word then
    used = #sg + word
    if sub(w, 1, 1) == "i" then
      v = sg == "-" and -math.huge or math.huge
    else
      local nan = 0 / 0
      -- (x86's 0/0 has the sign set)
      if string.format("%f", nan):sub(1, 1) == "-" then
        nan = -nan
      end
      v = sg == "-" and -nan or nan
    end
  else
    local num = match(t, "^[+-]?0[xX]%x*%.?%x*") or match(t, "^[+-]?%d*%.?%d*")
    if match(num, "^[+-]?0[xX]") then
      local e = match(t, "^[pP][+-]?%d+", #num + 1)
      if e then
        num = num .. e
      end
    else
      local e = match(t, "^[eE][+-]?%d+", #num + 1)
      if e then
        num = num .. e
      end
    end
    -- (0x with no digit: the 0)
    while #num > 0 and not tonumber(num) do
      num = sub(num, 1, -2)
    end
    if #num > 0 and not match(num, "%s") then
      v = tonumber(num) + 0.0
      used = #num
      text = rx ~= "." and gsub(num, "%.", rx) or num
      if v == 0 and match(num, "^%-") then
        v = -0.0
      end
    end
    -- (-0: its sign kept)
  end
  -- (an invalid one is not also told out of range: its value is used as read)
  if not v or used < #t then
    say(S, "printf: " .. s .. ": " .. (match(s, "^0[xX]") and "invalid hex number" or match(s, "^0%d") and "invalid octal number" or "invalid number"))
    bad[1] = true
    return v or 0.0, text, true
  end
  return v, text
end
local function hexfloat(v, prec, up, flags)
  local sign = (v < 0 or 1 / v < 0) and "-" or find(flags, "+", 1, true) and "+" or find(flags, " ", 1, true) and " " or ""
  v = math.abs(v)
  local body
  if v ~= v then
    body = "nan"
  elseif v == math.huge then
    body = "inf"
  else
    local mi, e = 0, 0
    if v > 0 then
      -- v = m * 2^e with m in [8, 16): m * 16^13 is an integer, exactly
      e = math.floor(math.log(v, 2)) - 3
      local function scale(x, k)
        while k > 1000 do
          x = x * 2.0 ^ 1000
          k = k - 1000
        end
        while k < -1000 do
          x = x * 2.0 ^ -1000
          k = k + 1000
        end
        return x * 2.0 ^ k
      end
      local m = scale(v, -e)
      while m >= 16 do
        m = m / 2
        e = e + 1
      end
      while m < 8 do
        m = m * 2
        e = e - 1
      end
      mi = math.tointeger(m * 2.0 ^ 52)
    end
    local nd = 13
    if prec and prec < 13 then
      -- rounded to even, a carry making the leading digit 1
      local q = 1 << (4 * (13 - prec))
      local r = mi % q
      mi = mi // q
      if r > q // 2 or (r == q // 2 and mi % 2 == 1) then
        mi = mi + 1
      end
      nd = prec
      if mi >= 16 << (4 * nd) then
        mi = 1 << (4 * nd)
        e = e + 4
      end
      -- (0x10.. is 0x1.0.. p+4 more)
    end
    local hx = nd > 0 and format("%0" .. (nd + 1) .. "x", mi) or format("%x", mi)
    local lead, fr = sub(hx, 1, 1), sub(hx, 2)
    if not prec then
      fr = gsub(fr, "0+$", "")
    elseif #fr < prec then
      fr = fr .. string.rep("0", prec - #fr)
    end
    body = "0x" .. lead .. ((fr ~= "" or find(flags, "#", 1, true)) and "." .. fr or "") .. "p" .. (e < 0 and "-" or "+") .. math.abs(e)
  end
  if up then
    body = string.upper(body)
  end
  return sign, body
end
-- the escapes of a printf format (not %b): \NNN octal with up to three digits
local function fmtesc(f)
  if not find(f, "\\", 1, true) then
    return f
  end
  local o, i = {}, 1
  while i <= #f do
    local c = sub(f, i, i)
    if c ~= "\\" then
      o[#o + 1] = c
      i = i + 1
    else
      local d = sub(f, i + 1, i + 1)
      local m = ({
        n = "\n",
        t = "\t",
        r = "\r",
        a = "\a",
        b = "\b",
        f = "\f",
        v = "\v",
        e = "\27",
        E = "\27",
        ["\\"] = "\\",
        ['"'] = '"',
        ["'"] = "'",
        ["?"] = "?"
      })[d]
      if m then
        o[#o + 1] = m
        i = i + 2
      elseif match(d, "[0-7]") then
        local h = match(f, "^[0-7][0-7]?[0-7]?", i + 1)
        o[#o + 1] = char(tonumber(h, 8) & 255)
        i = i + 1 + #h
      elseif d == "x" then
        local h = match(f, "^%x%x?", i + 2)
        if h then
          o[#o + 1] = char(tonumber(h, 16))
          i = i + 2 + #h
        else
          o[#o + 1] = "\\x"
          i = i + 2
          if X.onxmiss then
            X.onxmiss()
          end
        end
      elseif d == "u" or d == "U" then
        local h = match(f, d == "u" and "^%x%x?%x?%x?" or "^%x%x?%x?%x?%x?%x?%x?%x?", i + 2)
        if h then
          local n = tonumber(h, 16)
          -- (not ASCII, in a locale without multibyte characters: written back as the escape, bash)
          if n > 127 and R.cur and R.cur.bash and not X.ismb(R.cur) then
            o[#o + 1] = format(n <= 0xFFFF and "\\u%04X" or "\\U%08X", n)
          else
            o[#o + 1] = n <= 0x7FFFFFFF and utf8.char(n) or ""
          end
          i = i + 2 + #h
        else
          o[#o + 1] = "\\" .. d
          i = i + 2
          if X.onumiss then
            X.onumiss(d)
          end
        end
      elseif d == "" then
        o[#o + 1] = "\\"
        i = i + 1
      else
        o[#o + 1] = "\\" .. d
        i = i + 2
      end
    end
  end
  return concat(o)
end
X.fmtesc = fmtesc
-- a format of text and plain %s, %d and %i only (no flags, width, precision or length; escapes \n and \t at most):
-- its pieces, a conversion as 1 (%s) or 2 (%d, %i); false for any other format
local plans, nplans = {}, 0
local function mkplan(f)
  local t, i = {}, 1
  while true do
    local p = find(f, "%", i, true)
    local lit = sub(f, i, p and p - 1 or #f)
    if find(lit, "\\[^nt]") or find(lit, "\\$") then return false end
    if lit ~= "" then t[#t + 1] = fmtesc(lit) end
    if not p then return t end
    local c = sub(f, p + 1, p + 1)
    if c == "%" then t[#t + 1] = "%"
    elseif c == "s" then t[#t + 1] = 1
    elseif c == "d" or c == "i" then t[#t + 1] = 2
    else return false end
    i = p + 2
  end
end
-- one pass of such a format, as printf1 makes it
local function planned(S, plan, args, ai, bad)
  local o, used = {}, 0
  for k = 1, #plan do
    local x = plan[k]
    if x == 1 or x == 2 then
      if bad.emit and o[1] then o = {bad.emit(concat(o))} end
      local v = args[ai]
      if v ~= nil then ai = ai + 1 used = used + 1 end
      if x == 1 then o[#o + 1] = v or ""
      else
        local numl = X.numname(S)
        local n = pnum(S, v, bad)
        if numl then o[#o + 1] = (vp.cfmt("%d", n, numl)) else o[#o + 1] = format("%d", n) end
      end
    else
      o[#o + 1] = x
    end
  end
  return concat(o), ai, false, used
end
-- format one pass; returns text, args used, stop (\c in %b)
local function printf1(S, f, args, ai, bad)
  local plan = plans[f]
  if plan == nil then
    plan = mkplan(f)
    if nplans < 512 then plans[f] = plan nplans = nplans + 1 end
  end
  if plan then return planned(S, plan, args, ai, bad) end
  local o = {}
  -- (what this pass has sent already: %n counts it)
  local sent = 0
  local i, n = 1, #f
  local used = 0
  local function nexta()
    local v = args[ai]
    if v ~= nil then
      ai = ai + 1
      used = used + 1
    end
    return v
  end
  while i <= n do
    local p = find(f, "%", i, true)
    if not p then
      o[#o + 1] = fmtesc(sub(f, i))
      break
    end
    if p > i then
      o[#o + 1] = fmtesc(sub(f, i, p - 1))
    end
    i = p + 1
    if sub(f, i, i) == "%" then
      o[#o + 1] = "%"
      i = i + 1
    else
      -- (the lines done so far go out before a conversion that may tell an error, bash)
      if bad.emit and o[1] then
        local t = concat(o)
        sent = sent + #t
        o = {bad.emit(t)}
      end
      local flags = match(f, "^[-+ #0']*", i)
      i = i + #flags
      local width = match(f, "^%*", i) and "*" or match(f, "^%d*", i)
      i = i + #width
      -- (a * width or precision past an int: out of range, unless the number itself was already told so)
      local function starnum()
        local a0 = nexta()
        local was = bad[1]
        bad[1] = false
        local x = pnum(S, a0, bad)
        local told = bad[1]
        bad[1] = was or told
        if x > 2147483647 or x < -2147483648 then
          if not told then
            say(S, "printf: " .. a0 .. ": Numerical result out of range")
            bad[1] = true
          end
          return nil
        end
        return x
      end
      if width == "*" then
        width = starnum()
        width = width and tostring(width) or ""
      end
      local prec, nodig
      if sub(f, i, i) == "." then
        i = i + 1
        prec = match(f, "^%*", i) and "*" or match(f, "^%d*", i)
        i = i + #prec
        if prec == "*" then
          prec = starnum()
          prec = prec and prec >= 0 and tostring(prec) or nil
        elseif prec == "" then
          prec = "0"
          nodig = true
        end
      end
      local lm = match(f, "^[hlLjzt]*", i)
      i = i + #lm
      local c = sub(f, i, i)
      i = i + 1
      -- %ls %lc %S %C: in a multibyte locale width and precision count characters (bash)
      local mbw = (S.zsh and c == "s" or c == "S" or c == "C" or (find(lm, "l", 1, true) and (c == "s" or c == "c"))) and X.ismb(S)
      if c == "S" then
        c = "s"
      elseif c == "C" then
        c = "c"
      end
      local function mbcut(v, k)
        local ps, t = X.mbpieces(v), {}
        for j = 1, math.min(k, #ps) do
          t[j] = ps[j][1]
        end
        return concat(t)
      end
      -- (' groups digits as LC_NUMERIC says, through C's printf in that locale; none set: dropped)
      local numl = X.numname(S)
      if not numl then
        flags = gsub(flags, "'", "")
      end
      local wnum = tointeger(tonumber(width))
      if wnum and wnum < 0 then
        flags = flags .. "-"
        width = tostring(-wnum)
      end
      local spec = "%" .. flags .. width .. (prec and "." .. prec or "")
      -- (%n takes no width or precision: not checked)
      if c ~= "n" and ((tonumber(width) or 0) > 2147483647 or (tonumber(prec) or 0) > 2147483647) then
        say(S, "printf: Value too large for defined data type")
        bad[2] = true
        return concat(o), ai, true
      end
      -- Lua's format takes at most two digits of width and precision: longer ones go to C
      -- (and flags Lua's format refuses, which C takes and ignores where they mean nothing: %+x, %#d)
      local function cf(sp, v)
        if numl or #width > 2 or (prec and #prec > 2) then
          return (vp.cfmt(sp, v, numl))
        end
        local ok, r = pcall(format, sp, v)
        if ok then
          return r
        end
        return (vp.cfmt(sp, v))
      end
      local function pad(v)
        local w = tointeger(tonumber(width)) or 0
        local len = #v
        if w > len then
          if find(flags, "-", 1, true) then
            v = v .. string.rep(" ", w - len)
          else
            v = string.rep(" ", w - len) .. v
          end
        end
        return v
      end
      if c == "s" or c == "q" or c == "b" or c == "Q" then
        local v = nexta() or ""
        -- (%#q: in single quotes)
        local qf = find(flags, "#", 1, true) and X.quote or X.bquote
        if c == "q" then
          v = qf(v)
          -- (%Q: the operand cut to the precision, then quoted; "%.Q", no digits, prints nothing, bash)
        elseif c == "Q" then
          if nodig then
            v = ""
            prec = nil
          elseif prec then
            v = qf(sub(v, 1, tointeger(tonumber(prec))))
            prec = nil
          else
            v = qf(v)
          end
        end
        local stop
        if c == "b" then
          v, stop = X.escapes(v, true)
        end
        -- width and precision count bytes (as bash's printf does)
        if prec then
          v = mbw and mbcut(v, tointeger(tonumber(prec))) or sub(v, 1, tointeger(tonumber(prec)))
        end
        local w = tointeger(tonumber(width)) or 0
        local len = mbw and #X.mbpieces(v) or #v
        if w > len then
          if find(flags, "-", 1, true) then
            v = v .. string.rep(" ", w - len)
          else
            v = string.rep(" ", w - len) .. v
          end
        end
        o[#o + 1] = v
        -- (\c: nothing more is printed, and printf succeeds, an invalid number before it notwithstanding: bash)
        if stop then
          bad[1] = nil
          return concat(o), ai, true
        end
      elseif c == "c" then
        local v = nexta()
        -- (an empty or missing operand: its terminating NUL, bash)
        v = (v == nil or v == "") and "\0" or mbw and mbcut(v, 1) or sub(v, 1, 1)
        local w = tointeger(tonumber(width)) or 0
        local len = mbw and 1 or #v
        if w > len then
          if find(flags, "-", 1, true) then
            v = v .. string.rep(" ", w - len)
          else
            v = string.rep(" ", w - len) .. v
          end
        end
        o[#o + 1] = v
      elseif c == "d" or c == "i" then
        o[#o + 1] = cf(spec .. "d", pnum(S, nexta(), bad))
      elseif c == "u" then
        o[#o + 1] = vp.cfmt(spec .. "u", pnum(S, nexta(), bad, true), numl)
      elseif c == "o" or c == "x" or c == "X" then
        o[#o + 1] = cf(spec .. c, pnum(S, nexta(), bad, true))
      elseif c == "a" or c == "A" then
        local sign, body = hexfloat(pfloat(S, nexta(), bad), tointeger(tonumber(prec)), c == "A", flags)
        local w = tointeger(tonumber(width)) or 0
        local fill = w - #sign - #body
        if fill > 0 and find(flags, "-", 1, true) then
          body = body .. string.rep(" ", fill)
        elseif fill > 0 and find(flags, "0", 1, true) and match(body, "^0[xX]") then
          body = sub(body, 1, 2) .. string.rep("0", fill) .. sub(body, 3)
        elseif fill > 0 then
          sign = string.rep(" ", fill) .. sign
        end
        o[#o + 1] = sign .. body
      elseif c == "n" then
        -- the bytes this pass has written, into the variable the argument names
        local nm = nexta()
        -- (an empty name: nothing; one not a name ends printf, status 1)
        if nm ~= nil and nm ~= "" then
          if not match(nm, "^[%a_][%w_]*$") then
            say(S, "printf: `" .. nm .. "': not a valid identifier")
            bad[1] = true
            bad[2] = true
            return concat(o), ai, true
          else
            local ok, err = pcall(X.assign, S, nm, nil, false, tostring(sent + #concat(o)))
            if not ok and type(err) ~= "table" then
              error(err, 0)
            end
          end
          -- (a readonly one: told, and printf goes on)
        end
      elseif c == "e" or c == "E" or c == "f" or c == "F" or c == "g" or c == "G" then
        local a1 = nexta()
        local v, text, inv = pfloat(S, a1, bad)
        local up = c == "F"
        if up then
          c = "f"
        end
        -- (a number as written: read and formatted as a long double, as bash does; out of range told, status 1)
        local r
        -- (posix mode: read as a double, strtod; one beyond its range, or too small for a normal one, told)
        if text and S.opts.posix then
          r = cf(spec .. c, v)
          local hx = match(text, "^[+-]?0[xX]")
          local m = hx and match(sub(text, #hx + 1), "^[^pP]*") or match(text, "^[^eE]*")
          local a = math.abs(v)
          if not inv and (a == math.huge or a < 2.2250738585072014e-308 and find(m, hx and "[1-9a-fA-F]" or "[1-9]")) then
            say(S, "printf: " .. a1 .. ": Numerical result out of range")
            bad[1] = true
          end
        elseif text then
          local er
          r, er = vp.ldfmt(spec .. c, text, numl)
          if er and not inv then
            say(S, "printf: " .. a1 .. ": Numerical result out of range")
            bad[1] = true
          end
        else
          r = cf(spec .. c, v)
        end
        o[#o + 1] = up and string.upper(r) or r
      elseif c == "(" then
        -- (the format ends at the ")" that balances its "(", which must be followed by T: else a warning naming the
        -- character after it, NUL when there is none, and the directive is written as it is)
        local e
        do
          local d = 1
          for j = i, #f do
            local ch = sub(f, j, j)
            if ch == "(" then
              d = d + 1
            elseif ch == ")" then
              d = d - 1
              if d == 0 then
                e = j
                break
              end
            end
          end
        end
        if not e or sub(f, e + 1, e + 1) ~= "T" then
          say(S, "printf: warning: `" .. (e and sub(f, e + 1, e + 1) ~= "" and sub(f, e + 1, e + 1) or "\0") .. "': invalid time format specification")
          o[#o + 1] = spec .. "("
        else
          local tf = sub(f, i, e - 1)
          i = e + 2
          local v = nexta()
          local t
          -- (-1 now, -2 when the shell started, by value: -01 too; an invalid number told, its leading digits used)
          local tn = v ~= nil and pnum(S, v, bad)
          if v == nil or tn == -1 then
            t = os.time()
          elseif tn == -2 then
            t = os.time() - math.floor(vp.now() - (S.t0 or 0))
          else
            t = tn
          end
          -- the zone: the script's exported TZ (a prefix assignment included), when it is not the process's
          local zr = S.vars.TZ
          local zv = zr and zr.x and zr.v ~= nil and tostring(zr.v) or nil
          local zone
          if zv ~= os.getenv("TZ") then
            zone = zv or false
          end
          -- names and %c/%x/%X in the script's LC_TIME (bash follows LC_ALL, LC_TIME, LANG as it assigns them)
          local function lv(n)
            local r = S.vars[n]
            return r and r.v ~= nil and r.v ~= "" and tostring(r.v) or nil
          end
          local loc = lv("LC_ALL") or lv("LC_TIME") or lv("LANG")
          tf = tf == "" and "%X" or tf
          t = tointeger(t) or 0
          local s = vp.strftime(tf, t, zone, loc)
          -- (a time whose year does not fit the C library's is 1970, as in bash)
          if s == "" and vp.strftime("%Y", t, zone) == "" then
            s = vp.strftime(tf, 0, zone, loc)
          end
          -- (bash: a time that does not fit its 128-byte buffer comes out empty)
          if #s >= 128 then
            s = ""
          end
          if prec then
            s = sub(s, 1, tointeger(tonumber(prec)))
          end
          o[#o + 1] = pad(s)
        end
      elseif c == "" then
        say(S, "printf: `" .. sub(f, p) .. "': missing format character")
        bad[2] = true
        return concat(o), ai, true
      else
        say(S, "printf: `" .. c .. "': invalid format character")
        bad[2] = true
        return concat(o), ai, true
      end
    end
  end
  return concat(o), ai, false, used
end
local printf0
-- (printf: a \x with no hex digit after it, in the format or a %b argument, is told; the status stays)
-- (the handlers tell of it for the printf running, xS; one run within this one, through %n's subscript, has its own,
-- then this one's comes back)
local xS
local function onx() say(xS, "printf: missing hex digit for \\x") end
local function onu(d) say(xS, "printf: missing unicode digit for \\" .. d) end
local function unwind(prev, prevu, ps, ok, ...)
  X.onxmiss, X.onumiss, xS = prev, prevu, ps
  if not ok then error((...), 0) end
  return ...
end
BB.printf = function(S, a)
  local prev, prevu, ps = X.onxmiss, X.onumiss, xS
  X.onxmiss, X.onumiss, xS = onx, onu, S
  return unwind(prev, prevu, ps, pcall(printf0, S, a))
end
printf0 = function(S, a)
  local i = 2
  local var
  while a[i] do
    local x = a[i]
    if x == "--" then
      i = i + 1
      break
    end
    if x == "-v" then
      var = a[i + 1]
      i = i + 2
      if not var then
        return usage(S, "printf", "-v: option requires an argument")
      end
    elseif sub(x, 1, 2) == "-v" then
      var = sub(x, 3)
      i = i + 1
    elseif match(x, "^%-.") and x ~= "--help" then
      say(S, "printf: " .. sub(x, 1, 2) .. ": invalid option")
      vp.write(2, "printf: usage: printf [-v var] format [arguments]\n")
      return 2
    else
      break
    end
    if not X.lvname(S, var, a, i - 1) then
      say(S, "printf: `" .. var .. "': not a valid identifier")
      return 2
    end
  end
  local f = a[i]
  if not f then
    vp.write(2, "printf: usage: printf [-v var] format [arguments]\n")
    return 2
  end
  local args = table.move(a, i + 1, #a, 1, {})
  local bad = {}
  local o = {}
  local ai = 1
  local wok, we, wno = true
  -- (the output goes as bash's stdio sends it: up to the last newline after each pass, the rest at the end, so
  -- an error told on a later pass comes after the lines before it)
  -- (what is pending is kept in pieces, and 64 KiB of it without a newline is written: one long line was quadratic)
  local pend, plen = {}, 0
  local function emit(t)
    if wok and t ~= "" then
      local nl = match(t, "^.*\n()")
      if nl then
        pend[#pend + 1] = sub(t, 1, nl - 1)
        wok, we, wno = vp.write(1, concat(pend))
        pend, plen = {}, 0
        t = sub(t, nl)
      end
      if t ~= "" then
        pend[#pend + 1] = t
        plen = plen + #t
        if wok and plen >= 65536 then
          wok, we, wno = vp.write(1, concat(pend))
          pend, plen = {}, 0
        end
      end
    end
  end
  -- (within a pass too: emit takes what is done, keeps the part after its last newline, gives back nothing)
  if not var then
    bad.emit = function(t)
      emit(t)
      return ""
    end
  end
  while true do
    local t, nai, stop, used = printf1(S, f, args, ai, bad)
    if var then
      o[#o + 1] = t
    else
      emit(t)
    end
    if stop or bad[2] or not wok then
      break
    end
    if nai == ai or nai > #args then
      break
    end
    ai = nai
  end
  if wok and #pend > 0 then
    wok, we, wno = vp.write(1, concat(pend))
  end
  local text = concat(o)
  if var then
    -- (a variable's value ends at a NUL, bash)
    if not S.zsh then text = match(text, "^[^%z]*") end
    var = X.lvtarget(S, var, "printf")
    if not var then return 1 end
    local n, ix = match(var, "^([%a_][%w_]*)%[(.*)%]$")
    if X.noasg(S, n or var) then
      return 1
    end
    -- (an associative array's @ is a key)
    if n and (ix == "@" or ix == "*") and not (S.vars[X.deref(S, n)] or {}).A then
      say(S, var .. ": bad array subscript")
      return 1
    end
    -- (array_expand_once: the subscript as written; one with no quoting or expansion in it is the key, its bytes its own)
    if n then
      local k = X.aindex(S, n, ix, nil, not S.shopt.array_expand_once, not find(ix, "[$`'\"\\]"))
      if X.emptykey(S, n, k) then
        say(S, var .. ": bad array subscript")
        return 1
      end
      X.assignel(S, n, var, k, false, text)
    else
      if S.zsh and #o > 1 and S.vars[var] and S.vars[var].a then
        X.setarr(S, var, false, function() return o end)
      else
        X.assign(S, var, nil, false, text)
      end
    end
  elseif not wok then
    return X.wfail(S, "printf", we, wno)
  end
  return (bad[1] or bad[2]) and 1 or 0
end
