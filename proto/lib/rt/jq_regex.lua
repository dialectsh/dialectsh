-- SPDX-License-Identifier: MIT
-- rt/jq_regex.lua: the jq regex builtins (match, test, capture, scan, split, sub, gsub) on PCRE2, for
-- lib/rt/jq_builtins.lua; the shared names go through J (rt/jq_value.lua). MIT
local J = R.need("jq_value")
local arith, cartesian, concat, def, each, emitv = J.arith, J.cartesian, J.concat, J.def, J.each, J.emitv
local err, kind, M, newarr, newobj, NULL, OBJ, oset = J.err, J.kind, J.M, J.newarr, J.newobj, J.NULL, J.OBJ, J.oset
local sanitize_utf8, tdesc, unpack, unsupported = J.sanitize_utf8, J.tdesc, J.unpack, J.unsupported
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
    if not r then err("Regex failure: " .. re .. " (at offset " .. (off or 0) .. ") is not a valid regex: " .. msg) end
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

return J
