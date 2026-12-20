-- SPDX-License-Identifier: MIT
-- dsh sublanguage `re { … }`: a regular expression (PCRE2 syntax), as a value. MIT
-- `$` is the regex anchor; `${ e }` puts the text of a dsh value in, as literal characters (never as pattern).
-- One line: the text between the braces, blanks at both ends cut. A block that starts with a line end is in
-- extended mode (PCRE2_EXTENDED): blanks are ignored and `#` starts a comment. Literal patterns are compiled
-- when the script loads, so a bad pattern stops the script before it starts.
local sub, find, match = string.sub, string.find, string.match
local M = {}
M.block = {
  parse = function(C, b)
    local src, fail, span = C.src, C.fail, C.span
    local p0 = b.open + 1
    local ext = match(src, "^[ \t\r]*\n", p0) ~= nil
    local parts, p, a, depth = {}, p0, p0, 0
    local function flush(z) if z >= a then parts[#parts + 1] = {t = "lit", s = sub(src, a, z), at = a} end end
    while true do local c = sub(src, p, p)
      if c == "" then fail(b.open, "R1", "unfinished re block", true)
      elseif c == "\\" and sub(src, p + 1, p + 1) == "Q" then   -- \Q…\E: literal text; a value there is already literal
        local e = find(src, "\\E", p + 2, true) local z = e or #src
        local v = find(sub(src, p + 2, z), "${", 1, true)
        if v then fail(p + 1 + v, "R3", "${ } inside \\Q…\\E: a value is always taken as its own characters; write ${…} outside \\Q…\\E") end
        if not e then fail(p, "R1", "\\Q needs its \\E in re { } (the block's '}' would be quoted text)") end
        p = e + 2                                   -- \Q}\E: the text up to \E is literal, braces too
      elseif c == "\\" then p = p + 2
      elseif c == "[" then                          -- a class: ']' first is literal; braces inside are characters
        local q = p + 1 if sub(src, q, q) == "^" then q = q + 1 end if sub(src, q, q) == "]" then q = q + 1 end
        while true do local d = sub(src, q, q)
          if d == "" or d == "\n" then fail(p, "R1", "unfinished [ ] class", d == "") end
          if d == "$" and sub(src, q + 1, q + 1) == "{" then
            fail(q, "R3", "${ } inside a [ ] class would be the characters $ { … } (a class takes no value); for one of a value's characters write (?:${a}|${b}), or build the pattern as text: \"[…]\".toRegex()")
          end
          if d == "[" and sub(src, q + 1, q + 1) == ":" then
            local e = find(src, ":]", q + 2, true)
            if e then
              q = e + 2
            else
              q = q + 1
            end   -- [[:alpha:]]: a POSIX class
          elseif d == "\\" then q = q + 2 elseif d == "]" then break else q = q + 1 end end
        p = q + 1
      elseif c == "#" and ext then p = find(src, "\n", p, true) or #src + 1
    elseif c == "(" and sub(src, p + 1, p + 2) == "?#" then
      local e = find(src, ")", p, true)
      if not e then
        fail(p, "R1", "unfinished (?# comment", true)
      end p = e + 1
      elseif c == "{" then depth = depth + 1 p = p + 1
      elseif c == "}" then if depth == 0 then flush(p - 1) break end depth = depth - 1 p = p + 1
      elseif c == "$" and match(src, "^[%a_]", p + 1) then   -- the anchor before a letter never matches: a value was meant
        local n = match(src, "^[%a_][%w_]*", p + 1)
        fail(p, "R2", "'$" .. n .. "' in re { } is the end anchor, then '" .. n .. "'; a pattern held in a value is " .. n .. ".toRegex(), and ${" .. n
            .. "} puts its text in as plain characters")
      elseif c == "$" and sub(src, p + 1, p + 1) == "{" then
        local before = sub(src, math.max(p0, p - 12), p - 1)   -- a value would finish the token before it: \x41, (?i), {3}
        if match(before, "\\[xogkpPNcu]{?$") or match(before, "%(%?[%a%-^<'P]*$") or match(before, "{%d*,?%d*$") then
          fail(p, "R3", "a value cannot complete the token before it (\\x…, \\p…, (?…), {n}): it goes in as its own characters; for a computed pattern build the text: \"a{${n}}\".toRegex()")
        end
        flush(p - 1) if span then span("interp", p, p + 1) end
        local fr, e = C.expr(p + 1) parts[#parts + 1] = {t = "val", frag = fr, at = p} p = e a = p
      else p = p + 1 end
    end
    if not ext and #parts > 0 then                  -- one line: cut the blanks at both ends
      if parts[1].t == "lit" then local x = parts[1] local k = #match(x.s, "^%s*") x.s, x.at = sub(x.s, k + 1), x.at + k end
      if parts[#parts].t == "lit" then parts[#parts].s = match(parts[#parts].s, "^(.-)%s*$") end end
    if span then span("re", p0, p - 1) end
    return {parts = parts, ext = ext}, p + 1 end,
  -- dialectsh --check: the pattern with a value's place held by an empty group (lib/runtime.lua R.blockcheck)
  verify = function(b, node) return {lang = "re", line = b.line, parts = node.parts, flags = node.ext and "x" or ""} end,
  lower = function(C, b, node)
    local F, J, q = C.F, C.J, C.q
    local flags = node.ext and "x" or ""
    local lits = true for _, x in ipairs(node.parts) do if x.t ~= "lit" then lits = false end end
    if lits then
      local pat = "" for _, x in ipairs(node.parts) do pat = pat .. x.s end
      C.prologue("__d.B.re.check(" .. b.line .. ", " .. q(pat) .. ", " .. q(flags) .. ")")
      local f = F(b.line, "__d.B.re.get(" .. b.line .. ", " .. q(pat) .. ", " .. q(flags) .. ")") f.call = true f.kind = "regex" return f end
    local o = F(b.line, "__d.B.re.make(" .. b.line .. ", " .. q(flags))
    for _, x in ipairs(node.parts) do
      if x.t == "lit" then
        o[#o + 1] = {0, ", " .. q(x.s)}
      else
        o[#o + 1] = {0, ", __d.P("}
        for _, p in ipairs(x.frag) do
          o[#o + 1] = p
        end o[#o + 1] = {0, ")"}
      end
    end
    o[#o + 1] = {0, ")"} o.call = true o.kind = "regex"
    return o end}
return M
