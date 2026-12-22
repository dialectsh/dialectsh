-- SPDX-License-Identifier: MIT
local concat, sub, byte, find, match = table.concat, string.sub, string.byte, string.find, string.match

local ANSI = {n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v", e = "\27", E = "\27",
  ["\\"] = "\\", ["'"] = "'", ['"'] = '"', ["?"] = "?"}

-- the text of $'...' decoded (and ${v@E}'s, which takes no \x{...}: braces false); a NUL is kept here
return function(src, braces, nomb, zsh)
  local o, i = {}, 1
  local unicode
  while i <= #src do
    -- Zsh permits stacked Meta and Control prefixes on an escaped byte.
    local meta, ctrl
    if zsh then
      while true do
        local prefix, nextpos = match(src, "^\\([MC])%-?()", i)
        if not prefix or nextpos > #src then break end
        if prefix == "M" then meta = true else ctrl = true end
        i = nextpos
      end
    end
    local k = sub(src, i, i)
    if k ~= "\\" then local j = find(src, "\\", i, true) or #src + 1 o[#o + 1] = sub(src, i, j - 1) i = j
    else
      local d = sub(src, i + 1, i + 1)
      if ANSI[d] then o[#o + 1] = ANSI[d] i = i + 2
      -- (\x{H...}: any number of hex digits, the low byte taken; none is NUL; a closing brace is dropped)
      elseif d == "x" and braces and sub(src, i + 2, i + 2) == "{" then local h = match(src, "^%x*", i + 3)
        local v = 0 for k = 1, #h do v = (v * 16 + tonumber(sub(h, k, k), 16)) & 255 end
        o[#o + 1] = string.char(v) i = i + 3 + #h if sub(src, i, i) == "}" then i = i + 1 end
      elseif d == "x" then local h = match(src, "^%x%x?", i + 2) o[#o + 1] = h and string.char(tonumber(h, 16)) or "\\x" i = i + 2 + #(h or "")
      -- (\u, \U: past U+10FFFF as extended UTF-8, as bash; past 31 bits nothing)
      elseif d == "u" or d == "U" then
        local h = match(src, d == "u" and "^%x%x?%x?%x?" or "^%x%x?%x?%x?%x?%x?%x?%x?", i + 2)
        if h then local n = tonumber(h, 16)
          -- (a character past ASCII in a locale that is not UTF-8 stays an escape, \u00E9, as bash: nomb, the runtime's)
          if n > 127 and zsh and braces then unicode = true end
          if n > 127 and not unicode and nomb and nomb() then
            o[#o + 1] = string.format(n <= 0xFFFF and "\\u%04X" or "\\U%08X", n)
          else
            o[#o + 1] = n <= 0x7FFFFFFF and utf8.char(n) or ""
          end
        else
          o[#o + 1] = "\\" .. d
        end
        i = i + 2 + #(h or "")
      -- (\cX: the low five bits, \c? is DEL; \c\\: control-backslash, both backslashes taken; \c at the end stays)
      elseif d == "c" then local c = sub(src, i + 2, i + 2)
        if c == "" then o[#o + 1] = "\\c" i = i + 2 else o[#o + 1] = string.char(c == "?" and 127 or byte(c) & 31) i = i + 3
          if c == "\\" and sub(src, i, i) == "\\" then i = i + 1 end end
      elseif match(d, "[0-7]") then local h = match(src, "^[0-7][0-7]?[0-7]?", i + 1) o[#o + 1] = string.char(tonumber(h, 8) & 255) i = i + 1 + #h
      elseif d == "" then o[#o + 1] = "\\" i = i + 1
      else o[#o + 1] = "\\" .. d i = i + 2 end
    end
    if meta or ctrl then
      local text = o[#o]
      local b = byte(text)
      if b then
        if ctrl then b = b == 63 and 127 or b & 31 end
        if meta then b = b | 128 end
        o[#o] = string.char(b) .. sub(text, 2)
      end
    end
  end
  if unicode then return concat(o), true end
  return concat(o)
end
