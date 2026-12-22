-- SPDX-License-Identifier: MIT
-- Zsh parameter modifiers use the current input, which can grow as commands are read.
local sub, match, find = string.sub, string.match, string.find
return function(P, ch, zbad, index_text, source)
  local ZCLOSE = {["("] = ")", ["["] = "]", ["{"] = "}", ["<"] = ">"}
  local function zdelim()
    local src = source()
    local d = match(src, "^" .. utf8.charpattern, P.i) or ch()
    if d == "" then zbad() end
    local close = ZCLOSE[d] or d
    local e = find(src, close, P.i + #d, true)
    if not e then zbad() end
    local a = sub(src, P.i + #d, e - 1)
    P.i = e + #close
    return a, d
  end
  local function zsubs(z)
    while ch() == "[" do
      P.i = P.i + 1
      local ix = index_text()
      if not ix then zbad() end
      z.subs = z.subs or {} z.subs[#z.subs + 1] = ix
    end
  end
  local ZFARGS = {j = 1, s = 1, l = 3, r = 3, Z = 1, _ = 1, I = 1, g = 1}
  local function zflags()
    P.i = P.i + 1
    local fl = {}
    while true do
      local c = ch()
      if c == "" then zbad() end
      if c == ")" then P.i = P.i + 1 break end
      P.i = P.i + 1
      local f = {c}
      if ZFARGS[c] then
        local a, d = zdelim() f[2] = a
        if ZFARGS[c] == 3 then while #f < 4 and sub(source(), P.i, P.i + #d - 1) == d do local b = zdelim() f[#f + 1] = b end end
      end
      fl[#fl + 1] = f
    end
    return fl
  end
  -- modifiers after a colon: h t r e a A P l u q Q x c and s/l/r/, gs/l/r/ (letters, as zsh reads them)
  local ZMOD = "^[htreaAPluqQxc]$"
  -- (f before a modifier repeats it until the value stops changing, :fs/a/b/)
  -- (braced: :& too, the last :s done again; after a bare $name, :& is a colon and an &)
  local function zmodsok(braced)
    if ch() ~= ":" then return false end
    if ch(1) == "F" and ch(2) ~= "" and not match(ch(2), "[%w%s}]") then return true end
    local k = ch(1) == "f" and 2 or 1
    local c, d = ch(k), ch(k + 1)
    return match(c, ZMOD)
      or braced and (c == "&" or c == "g" and d == "&")
      or c == "s" and d ~= "" and not match(d, "^[%w%s}]$")
      or c == "g" and d == "s"
  end
  local function zmods(z, braced)
    local src = source()
    z.mods = z.mods or {}
    while zmodsok(braced) do
      P.i = P.i + 1
      local g, rep = false, false
      if ch() == "f" then
        rep = true
        P.i = P.i + 1
      elseif ch() == "F" then
        P.i = P.i + 1
        rep = zdelim()
      end
      if ch() == "g" then g = true P.i = P.i + 1 end
      local c = ch()
      if not match(c, ZMOD) and c ~= "s" and c ~= "&" then zbad() end
      P.i = P.i + 1
      if c == "s" then
        local d = match(src, "^" .. utf8.charpattern, P.i) or ch()
        if d == "" then zbad() end
        P.i = P.i + #d
        local function delim(k) return sub(src, k, k + #d - 1) == d end
        -- (a backslash before the delimiter makes it part of the text, :s/\//+/)
        local function del(k) while k <= #src do local x = sub(src, k, k)
          if x == "\\" then k = k + 2 elseif delim(k) then return k else k = k + 1 end end end
        local function undel(x) return (string.gsub(x, "\\(.)", function(y) if y == d or y == "}" and braced then return y end return "\\" .. y end)) end
        local e1 = del(P.i) if not e1 then zbad() end
        local l = undel(sub(src, P.i, e1 - 1))
        local k = e1 + #d
        while k <= #src do
          local x = sub(src, k, k)
          if x == "\\" then k = k + 2
          elseif delim(k) or find(x, braced and "}" or "[}%s\"]") then break
          elseif sub(src, k, k + 1) == "${" then
            local _, e = find(src, "^%b{}", k + 1)
            if not e then zbad() end
            k = e + 1
          else k = k + 1 end
        end
        local r = sub(src, e1 + #d, k - 1)
        P.i = delim(k) and k + #d or k
        z.mods[#z.mods + 1] = {"s", l, undel(r), g = g, f = rep}
      else
        local n = braced and match(src, "^%d+", P.i) if n and (c == "h" or c == "t") then P.i = P.i + #n else n = nil end
        z.mods[#z.mods + 1] = {c, n and tonumber(n) ~= 0 and tonumber(n) or nil, g = g, f = rep}
      end
    end
  end
  -- In ${##} the first hash measures the count. In ${##pattern}
  -- the count itself is the parameter, followed by a trim operator.
  local function zlength(d)
    if d == "#" or d == "?" or d == "-" then return ch(2) == "}" end
    return not match(d, "^[:}=%+%%/]$")
  end
  return zmodsok, zmods, zflags, zlength, zsubs
end
