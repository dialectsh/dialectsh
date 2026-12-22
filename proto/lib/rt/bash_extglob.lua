-- SPDX-License-Identifier: MIT
local sub, find, match, gsub = string.sub, string.find, string.match, string.gsub
local concat = table.concat

-- the C library's extended patterns take \) \( \| inside a group as its end, a group or a separator: written as
-- the bracket [)] (as bash means them: the character), and so is \[. Inside a group a ( with no operator before it, its ), and a | in that ( ) are characters too.
-- a bracket expression with [:class:], [=c=] or [.sym.] items before other text: the items moved to its end (the
-- same set; a - that would then start a range moved to the front)
local function egbracket(b)
  local h = match(b, "^%[[!^]?%]?") local body = sub(b, #h + 1, -2)
  if not find(body, "%[[:=.].-[:=.]%].") then return b end
  local cls, rest, k, hy = {}, {}, 1, false
  while k <= #body do local ch = sub(body, k, k)
    local e = ch == "[" and match(body, "^%[([:=.])", k) and find(body, sub(body, k + 1, k + 1) .. "]", k + 2, true)
    if e then cls[#cls + 1] = sub(body, k, e + 1) k = e + 2
      -- (a - right after one is a character: kept, at the end where it starts no range)
      if sub(body, k, k) == "-" and k < #body then hy = true k = k + 1 end
    elseif ch == "\\" then rest[#rest + 1] = sub(body, k, k + 1) k = k + 2
    else rest[#rest + 1] = ch k = k + 1 end end
  local r = concat(rest)
  if sub(r, -1) == "-" and sub(r, -2, -2) ~= "\\" and not match(h, "%]$") then r = "-" .. sub(r, 1, -2) end
  return h .. r .. concat(cls) .. (hy and "-" or "") .. "]"
end
local function egesc(p, korn)
  -- Only extended groups need rewriting, even with escapes or brackets (Korn sh also rewrites bracket literals).
  if not korn and not find(p, "[?*+@!]%(") then return p end
  if not find(p, "[%[(\\]") then return p end
  local o, i, n, st = {}, 1, #p, {}
  while i <= n do local c = sub(p, i, i)
    if c == "\\" then local x = sub(p, i + 1, i + 1)
      if #st > 0 and (x == ")" or x == "(" or x == "|" or x == "[") then o[#o + 1] = "[" .. x .. "]" else o[#o + 1] = c .. x end i = i + 2
    elseif c == "[" then local j = i + 1 if sub(p, j, j) == "!" or sub(p, j, j) == "^" then j = j + 1 end if sub(p, j, j) == "]" then j = j + 1 end
      -- (a [:class:], [=c=] or [.sym.] inside is part of it)
      while j <= n and sub(p, j, j) ~= "]" do
        if sub(p, j, j) == "\\" then j = j + 1
        elseif match(p, "^%[[:=.]", j) then local k = sub(p, j + 1, j + 1) local e = find(p, k .. "]", j + 2, true) if e then j = e + 1 end end
        j = j + 1 end
      -- (in a group, its ( ) and | escaped, and its classes put last: the library would end the group there, or
      -- the bracket after a class)
      if j <= n then
        local b = sub(p, i, j)
        if #st > 0 then b = egbracket(gsub(b, "[()|]", "\\%0")) end
        o[#o + 1] = b
        i = j + 1
      elseif korn and #st > 0 then
        -- An unmatched [ is a literal in a Korn alternative.
        o[#o + 1] = "[[]"
        i = i + 1
      elseif #st > 0 then
        -- An unclosed bracket hides the closing parenthesis from Bash.
        return (gsub(p, "([%*%?%[%(%)\\])", "\\%1"))
      else
        o[#o + 1] = c
        i = i + 1
      end
    elseif find("?*+@!", c, 1, true) and sub(p, i + 1, i + 1) == "(" then st[#st + 1] = true o[#o + 1] = c .. "(" i = i + 2
    elseif korn and c == "(" and #st > 0 then
      -- A nested group without an operator matches exactly once.
      st[#st + 1] = true
      o[#o + 1] = "@("
      i = i + 1
    elseif c == "(" and #st > 0 then st[#st + 1] = false o[#o + 1] = "[(]" i = i + 1
    elseif c == ")" and #st > 0 then o[#o + 1] = st[#st] and c or "[)]" st[#st] = nil i = i + 1
    -- (a | in such a ( ) is a character too, bash)
    elseif c == "|" and #st > 0 and st[#st] == false then o[#o + 1] = "[|]" i = i + 1
    else o[#o + 1] = c i = i + 1 end
  end
  -- Bash accepts an empty suffix after a literal prefix before *!(...).
  -- The library requires the star to leave a character for the group.
  local pattern = concat(o)
  local prefix, tail = match(pattern, "^([^%*%?%[%(\\]*)%*(!%b())$")
  if prefix then
    return prefix .. "?(*" .. tail .. ")"
  end
  return pattern
end

-- [:word:] and [:ascii:] (bash's) as the library's; a class of no known name is an empty set (bash: [[:foo:]x] is
-- x), written as the reversed range ~-!, which matches nothing
local CLASSES = {alnum = 1, alpha = 1, blank = 1, cntrl = 1, digit = 1, graph = 1, lower = 1, print = 1, punct = 1, space = 1, upper = 1, xdigit = 1}
-- Named collating symbols in bracket expressions. Keep single characters in
-- [.x.] form so that punctuation cannot change the bracket expression.
local symbols = {
  space = " ", tab = "\t", newline = "\n", ["vertical-tab"] = "\v",
  ["form-feed"] = "\f", ["carriage-return"] = "\r", hyphen = "-", slash = "/",
  period = ".", comma = ",", colon = ":", semicolon = ";", underscore = "_",
  ["grave-accent"] = "`", ["plus-sign"] = "+", ["equals-sign"] = "=",
  ["number-sign"] = "#", ["dollar-sign"] = "$", ["percent-sign"] = "%",
  ["commercial-at"] = "@", ["question-mark"] = "?", asterisk = "*",
}
local function bracketitem(t, k)
  if t == "[:word:]" then return "_[:alnum:]" end
  if t == "[:ascii:]" then return "\1-\127" end
  local name = sub(t, 3, -3)
  if k == ":" and not CLASSES[name] then return "~-!" end
  if k == "." and utf8.len(name) ~= 1 then
    local c = symbols[name]
    return c and "[." .. c .. ".]" or "~-!"
  end
  return t
end
local function bashclass(p)
  if not find(p, "%[[:.]") then return p end
  local o, i, n, inb = {}, 1, #p, false
  while i <= n do local c = sub(p, i, i)
    if c == "\\" then o[#o + 1] = sub(p, i, i + 1) i = i + 2
    elseif not inb and c == "[" then inb = true o[#o + 1] = c i = i + 1
      local d = sub(p, i, i) if d == "!" or d == "^" then o[#o + 1] = d i = i + 1 end
      if sub(p, i, i) == "]" then o[#o + 1] = "]" i = i + 1 end
    elseif inb and c == "[" and match(p, "^%[[:=.]", i) then
      local k = sub(p, i + 1, i + 1) local e = find(p, k .. "]", i + 2, true)
      if not e then o[#o + 1] = c i = i + 1 else
        local t = sub(p, i, e + 1)
        o[#o + 1] = bracketitem(t, k)
        i = e + 2
      end
    elseif inb and c == "]" then inb = false o[#o + 1] = c i = i + 1
    else o[#o + 1] = c i = i + 1 end
  end
  return concat(o)
end
return {egesc = egesc, bashclass = bashclass}
