-- SPDX-License-Identifier: MIT
local sub, match = string.sub, string.match
local marks = require("marks")
-- an assignment word? returns {n=,idx=,append=,v=pieces} built from the word's pieces (parse.lua). raw: the word as
-- written; parameter(text, i): the parameter's name that starts there
return function(w, raw, zsh, parameter)
  local f = w[1]
  if not f or f.t ~= "lit" or f.q then return nil end
  local n = parameter(f.s, 1)
  local rest = n and sub(f.s, #n + 1)
  -- (zsh: 0=value sets $0)
  if not n and zsh then n, rest = match(f.s, "^(0)(=.*)$") end
  -- (zsh: 1=value sets $1, 1+=value appends to it)
  if not n and zsh then n, rest = match(f.s, "^([1-9]%d*)(%+?=.*)$") end
  if not n then return nil end
  local a = {n = n}
  local tail -- pieces after the "="
  if sub(rest, 1, 1) == "=" or sub(rest, 1, 2) == "+=" then
    a.append = sub(rest, 1, 1) == "+"
    local r = sub(rest, a.append and 3 or 2)
    tail = {} if r ~= "" then tail[1] = {t = "lit", s = r} end
    for k = 2, #w do tail[#tail + 1] = w[k] end
  elseif sub(rest, 1, 1) == "[" then
    -- name[index]=value: the index runs to the matching "]" across pieces
    local idx, d = {}, 0
    local r = sub(rest, 2)
    local k = 1
    local cur = r
    local found
    while true do
      if cur then
        local j = 1
        while j <= #cur do
          local c = sub(cur, j, j)
          if c == "[" then d = d + 1 elseif c == "]" then if d == 0 then found = j break end d = d - 1 end
          j = j + 1
        end
        if found then
          if found > 1 then idx[#idx + 1] = {t = "lit", s = sub(cur, 1, found - 1), q = true} end
          local after = sub(cur, found + 1)
          if sub(after, 1, 1) == "=" then a.append = false after = sub(after, 2)
          elseif sub(after, 1, 2) == "+=" then a.append = true after = sub(after, 3)
          else return nil end
          tail = {} if after ~= "" then tail[1] = {t = "lit", s = after} end
          for m = k + 1, #w do tail[#tail + 1] = w[m] end
          -- (a.pre: the pieces up to and with the "=", for a word that is expanded as a whole: declare a[i]=v)
          local pre = {} for m = 1, k - 1 do pre[m] = w[m] end
          pre[k] = {t = "lit", s = sub(w[k].s, 1, #w[k].s - #after)} a.pre = pre
          break
        end
        if cur ~= "" then idx[#idx + 1] = {t = "lit", s = cur, q = true} end
      end
      k = k + 1
      local p = w[k]
      if not p then return nil end
      if p.t == "lit" and not p.q then
        cur = p.s
      else
        -- (a literal piece that is quoted neither with ' nor with a backslash was in double quotes, lib/bash/marks.lua)
        if p.t == "lit" and not (p.sq or p.ansi or p.esc) then
          p = marks.part(p, 1, #p.s)
          p.dqt = true
        end
        idx[#idx + 1] = p
        cur = nil
      end
    end
    if #idx == 0 then idx[1] = {t = "lit", s = "", q = true} end
    a.idx = idx
    a.lhs = raw and match(raw, "^(.-%])%+?=")
    idx.raw = a.lhs and match(a.lhs, "^[^%[]*%[(.*)%]$") -- (as written: see index_text)
  else return nil end
  a.v = tail
  -- (a bad substitution in the value is told with the value's text)
  if raw then local vr = match(raw, "^[^=]*=(.*)$") for _, p in ipairs(tail) do if p.t == "bad" and p.ctx and p.ctx.word and vr then p.ctx.text = vr end end end
  return a
end
