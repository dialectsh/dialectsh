-- SPDX-License-Identifier: MIT
-- rt/bash_local.lua - local NAME[=VALUE]... in a function, the common form, made without declare's general steps
-- (rt/bash_declare.lua calls it first): every name has a small letter (none of the shell's own variables), is not a
-- local of this frame yet, and hides nothing temporary, read-only or a name reference; no option, no subscript,
-- no +=, no array value. The records come out as declare makes them: a fresh unset local (exported if the variable it
-- hides was), then the value. 0 when done, nil to leave it all to declare.
local R = R
local X = R.need("bash")
local match, find = string.match, string.find
local function fastlocal(S, a)
  local n = #a
  if n < 2 or S.zsh or S.darr or a.literalKeys or S.opts.posix or S.shopt.localvar_inherit then return nil end
  local frames = S.frames
  local fr = frames and frames[#frames]
  if not fr then return nil end
  local seen
  for i = 2, n do
    local w = a[i]
    local nm, v = match(w, "^([%a_][%w_]*)=(.*)$")
    if not nm then nm = match(w, "^[%a_][%w_]*$") end
    if not nm or not find(nm, "%l") or nm == "argv" or fr[nm] ~= nil or v and find(v, "\0", 1, true) then return nil end
    local o = S.vars[nm]
    if o and (o.tmp or o.ro or o.n) then return nil end
    if n > 2 then
      seen = seen or {}
      if seen[nm] then return nil end
      seen[nm] = true
    end
  end
  local allx = S.opts.allexport
  for i = 2, n do
    local w = a[i]
    local nm, v = match(w, "^([%a_][%w_]*)=(.*)$")
    nm = nm or w
    local o = S.vars[nm]
    fr[nm] = o or false
    local x = o and o.x or nil
    if v then
      S.vars[nm] = {v = v, x = x or allx or nil}
    else
      S.vars[nm] = {decl = true, x = x}
    end
  end
  return 0
end
X.fastlocal = fastlocal
return fastlocal
