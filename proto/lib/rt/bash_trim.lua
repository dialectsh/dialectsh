-- Bash pattern removal and substitution. SPDX-License-Identifier: MIT
local R = R
local sub, find, match, gsub = string.sub, string.find, string.match, string.gsub
local concat = table.concat

return function(X, mb, patmatch)
-- the places a value may be cut: between characters (in a multibyte locale a character is a UTF-8 sequence; a byte
-- that starts none is one by itself)
local function cuts(S, v, bytes)
  local o = {0}
  if bytes or not (mb(S) and find(v, "[\128-\255]")) then for i = 1, #v do o[#o + 1] = i end return o end
  local i = 1
  while i <= #v do
    local m = match(v, "^[\194-\244][\128-\191]*", i)
    local n = m and #m or 1
    if m and (n < 2 or not utf8.len(sub(v, i, i + n - 1))) then n = 1 end
    i = i + n o[#o + 1] = i - 1
  end
  return o
end
-- a pattern that is plain text: the text (its \ escapes undone), else nil. Not with a byte beyond ASCII, nocasematch,
-- an extglob group, or a locale other than UTF-8 or C (the second byte of a character can be ASCII there)
local function litpat(S, p)
  if S.dialect == "sh" and R.shext(S, p) then return nil end
  local bare = find(p, "\\", 1, true) and gsub(p, "\\.", "") or p
  if find(bare, "[%*%?%[]") or find(p, "[\128-\255]") then return nil end
  local sh = S.shopt
  if sh and (sh.nocasematch or sh.extglob and find(bare, "[@!+]%(")) then return nil end
  local l = X.ctypename(S)
  if l and l ~= "C" and l ~= "POSIX" and not find(string.upper(l), "UTF%-?8") then return nil end
  if bare == p then return p end
  return (gsub(p, "\\(.)", "%1"))
end
local function trim(S, v, op, p)
  -- For *c on the left or c* on the right, a literal ASCII separator
  -- is a character boundary even in UTF-8. Find the first or last copy
  -- directly instead of testing a pattern at every possible cut.
  if #p == 2 and not S.zsh then
    local left = op == "#" or op == "##"
    local sep = left and match(p, "^%*(.)$") or not left and match(p, "^(.)%*$")
    if sep and sep ~= "(" and sep ~= "\\" and litpat(S, sep) then
      return R.trimsep(v, op, sep, left)
    end
  end
  local lit = litpat(S, p)
  if lit then
    if op == "#" or op == "##" then if sub(v, 1, #lit) == lit then return sub(v, #lit + 1) end return v end
    if lit ~= "" and sub(v, -#lit) == lit then return sub(v, 1, #v - #lit) end return v
  end
  -- An invalid multibyte pattern matches bytes, including inside a valid character.
  local c = cuts(S, v, not S.zsh and not utf8.len(p))
  if op == "#" then for k = 1, #c do local i = c[k] if patmatch(S, p, sub(v, 1, i), nil, true) then return sub(v, i + 1) end end
  elseif op == "##" then for k = #c, 1, -1 do local i = c[k] if patmatch(S, p, sub(v, 1, i), nil, true) then return sub(v, i + 1) end end
  elseif op == "%" then for k = #c, 1, -1 do local i = c[k] if patmatch(S, p, sub(v, i + 1), nil, true) then return sub(v, 1, i) end end
  elseif op == "%%" then for k = 1, #c do local i = c[k] if patmatch(S, p, sub(v, i + 1), nil, true) then return sub(v, 1, i) end end end
  return v
end
X.trim = trim
local function replace(S, v, op, p, rep)
  rep = rep or ""
  -- & in the replacement stands for the match (patsub_replacement); \& and \\ (quoted text, R.rep) for themselves
  local on = not (S.shopt and S.shopt.patsub_replacement == false)
  -- With patsub_replacement off, R.rep already left the text as it is.
  local plain = not on or not find(rep, "[\\&]")
  local function r1(m)
    if plain then return rep end
    local o, i = {}, 1
    while i <= #rep do local c = sub(rep, i, i)
      local d = sub(rep, i + 1, i + 1)
      if c == "\\" and (d == "&" or d == "\\") then o[#o + 1] = d i = i + 2
      elseif c == "&" and on then o[#o + 1] = m i = i + 1
      else o[#o + 1] = c i = i + 1 end end
    return concat(o)
  end
  if p == "" then
    if op == "/#" then return r1("") .. v elseif op == "/%" then return v .. r1("") end
    return v
  end
  -- A single ASCII digit range has the same spelling in Lua and Bash.
  -- Pass a function so that replacement text keeps Bash's quoting rules.
  if (op == "/" or op == "//") and match(p, "^%[[0-9]%-[0-9]%]$") then
    return (gsub(v, p, r1, op == "/" and 1 or nil))
  end
  -- litpat only accepts ASCII in a single-byte or UTF-8 locale.
  -- Such a match cannot cut through a multibyte character.
  local lit = (op == "/" or op == "//") and litpat(S, p)
  -- A literal replacement without Lua capture markers can be copied
  -- directly. Escape punctuation so the separator always matches itself.
  if lit and #lit == 1 and plain and not find(rep, "%", 1, true) then
    local pattern = match(lit, "%w") and lit or "%" .. lit
    return (gsub(v, pattern, rep, op == "/" and 1 or nil))
  end
  if lit and lit ~= "" then local o, i = {}, 1
    while true do local a, b = find(v, lit, i, true)
      if not a then break end
      o[#o + 1] = sub(v, i, a - 1) o[#o + 1] = r1(lit) i = b + 1
      if op == "/" then break end end
    if i == 1 then return v end
    o[#o + 1] = sub(v, i) return concat(o) end
  -- (in a multibyte locale a match starts and ends between characters)
  local cut
  if X.ismb(S) and find(v, "[\128-\255]") then cut = {[0] = true} local e = 0 for _, pc in ipairs(X.mbpieces(v)) do e = e + #pc[1] cut[e] = true end end
  local function at(j) return not cut or cut[j] end
  if op == "/#" then for j = #v, 0, -1 do if at(j) and patmatch(S, p, sub(v, 1, j)) then return r1(sub(v, 1, j)) .. sub(v, j + 1) end end return v end
  if op == "/%" then for j = 1, #v + 1 do if at(j - 1) and patmatch(S, p, sub(v, j)) then return sub(v, 1, j - 1) .. r1(sub(v, j)) end end return v end
  local o, i = {}, 1
  local n = #v
  -- An empty match is replaced before each character with no longer match.
  local empty = patmatch(S, p, "")
  -- (an empty value: bash replaces it only for a pattern of stars or one *(...) group)
  if n == 0 then return empty and (match(p, "^%*+$") or match(p, "^%*%b()$")) and r1("") or v end
  local mbon = X.ismb(S)
  -- Without a star or extended group, each pattern byte consumes at most
  -- one byte of single-byte input. Avoid trying every remaining suffix.
  local bounded = not cut and not S.zsh and not find(p, "[*(]")
  while i <= n do
    local hit
    local last = bounded and math.min(n, i + #p - 1) or n
    for j = last, i, -1 do
      if at(j) and patmatch(S, p, sub(v, i, j)) then
        hit = j
        break
      end
    end
    if hit then
      o[#o + 1] = r1(sub(v, i, hit))
      i = hit + 1
      if op ~= "//" then o[#o + 1] = sub(v, i) return concat(o) end
    else
      if empty then o[#o + 1] = r1("") if op ~= "//" then o[#o + 1] = sub(v, i) return concat(o) end end
      local c = mbon and R.chat(true, v, i) or sub(v, i, i) o[#o + 1] = c i = i + #c end
  end
  return concat(o)
end
X.replace = replace
return trim, replace
end
