-- SPDX-License-Identifier: MIT
-- rt/bash_subscript.lua: the arithmetic of an indexed array's subscript, with what was quoted in it and what an
-- expansion gave (rt/bash_marks.lua).
local find, match = string.find, string.match
local tointeger = math.tointeger
return function(X, aint, amarks)
  -- an error of the arithmetic in a subscript or in an integer variable's assignment ends more than the command line
  -- (bash): it is not caught by eval, source or a trap, but by the reader of the script (whose next line runs), and
  -- under -c it ends the shell (status 1); a subshell ends
  -- pfx: what the message starts with (a subscript's: nothing, not what the command around it reports under)
  -- expanded: a subscript whose expansions are done, v[m[$k]]: a quote or a $( in it is of the key, not looked at again
  -- marks: what is quoted in expr and what an expansion gave
  local function toparith(S, expr, pfx, expanded, marks)
    local p, let, base = S.errpfx, S.inlet, S.abase
    S.errpfx = pfx
    -- (let's own rules end at a subscript: a bad key in it is an error there, not told and 0)
    if (expanded or marks) and let then S.inlet, S.abase = "subscript", S.adepth end
    -- (with marks inside a variable's value too: what its subscript gave is not expanded again)
    if marks then
      marks = amarks.inner(expr, marks)
      S.ixdone = (S.adepth or 0) > (S.abase or 0)
    else
      S.ixdone = expanded and find(expr, "[", 1, true) and find(expr, "[$`'\"\\]")
    end
    local ok, v = pcall(X.arith, S, expr, marks)
    S.errpfx, S.inlet, S.abase = p, let, base
    if ok then return aint(v) end
    if type(v) == "table" and v.k == "abort" and v.arith then v.top = true end
    error(v, 0)
  end
  -- the arithmetic text of the subscript just expanded, when it differs from its expanded text (see idxcode), with its
  -- marks; last, whether its expansions are done and it says nothing of quotes
  local function ixtext(S, ix)
    local xr = S.ixraw
    if xr then S.ixraw = nil if xr[1] == ix then return xr[2], xr[3], S.zsh end end
    return ix, nil, true
  end
  -- an indexed array's subscript: arithmetic (010 is 8); a plain decimal is taken as is
  function X.subint(S, ix)
    local marks, expanded
    ix, marks, expanded = ixtext(S, ix)
    if match(ix, "^[1-9]%d*$") or ix == "0" then local i = tointeger(tonumber(ix)) if i then return i end end
    return toparith(S, ix, nil, expanded, marks)
  end
  return toparith, ixtext
end
