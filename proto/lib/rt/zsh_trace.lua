-- SPDX-License-Identifier: MIT
-- Function and source frames are pushed in call order. zsh exposes the
-- innermost first, with one entry per frame in each of the four arrays.
local Z = R.need("zsh_opts").Z

function Z.trace(S, key)
  local frames, out = S.fstack or {}, {}
  local top = S.cname and "zsh" or S.mainsrc or S.file or "zsh"
  for i = #frames, 1, -1 do
    local f, caller = frames[i], frames[i - 1]
    local file = caller and caller.src or top
    if S.cname and file == "main" then file = top end
    local line = f.line or 0
    local entry
    if key == "funcstack" then
      entry = f.fn and f.name or f.src
    elseif key == "funcsourcetrace" then
      local source = S.cname and f.src == "main" and top or f.src or top
      entry = source .. ":" .. (f.definition or 0)
    elseif key == "funcfiletrace" then
      entry = file .. ":" .. line
    elseif caller and caller.fn then
      entry = caller.name .. ":" .. (line - (caller.definition or 0))
    else
      entry = file .. ":" .. line
    end
    out[#out + 1] = entry
  end
  return out
end
return Z
