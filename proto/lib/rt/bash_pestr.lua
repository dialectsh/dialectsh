-- SPDX-License-Identifier: MIT
-- rt/bash_pestr.lua - ${name op word} of a set scalar as a string, without X.pe's fragment lists.
-- fe_bash.lua emits R.bx.pestr for an assignment's value or a quoted argument that is one ${...} with no subscript
-- and no !, and only for the operators X.pe answers for a set scalar before anything else (rt/bash.lua pe0): #, ##,
-- %, %%, //, len, sub with two numbers, ^^ and ,, with no pattern; and - and +, whose word is taken as pe0 takes it.
-- Anything else (an unset or special name, a name reference) goes to X.pe and R.str or R.astr of its result, as
-- before; the name is read once either way.
return function(X, L)
  local scalar, trim, replace, casemod, usub, utf8len = L.scalar, L.trim, L.replace, L.casemod, L.usub, L.utf8len
  local R = R
  local str
  local function out(S, to, fr)
    if to == true then return R.astr(S, fr) end
    if to then return R.fields(S, to, {{6, fr}}) end
    return R.str(S, fr)
  end
  -- (pe0's alt: a quoted ${x-word} is one field even when word expands to nothing)
  local function alt(S, w, q)
    local r = w(S)
    if q then
      table.insert(r, 1, {3, ""})
    elseif not S.zsh and scalar(S, "IFS") ~= "" then
      R.join_alt_lists(r)
    end
    return r
  end
  -- to: true for the value of an assignment (R.astr), false for one word (R.str), or the argument list a quoted
  -- word goes to (R.fields)
  function X.pestr(S, to, n, op, flags, w, w2)
    local r = S.vars[n]
    local v = (not (r and r.n) and n ~= "@" and n ~= "*") and scalar(S, n) or nil
    if op == "-" or op == "+" then
      if r and r.n then return out(S, to, X.pe(S, n, op, flags, nil, w, w2)) end
      local null = v == nil or (flags & 2 ~= 0 and v == "")
      if op == "-" and null or op == "+" and not null then return out(S, to, alt(S, w, flags & 1 ~= 0)) end
      if op == "+" then v = "" end
      if type(to) == "table" then to[#to + 1] = v return to end
      return v
    end
    if v == nil then return out(S, to, X.pe(S, n, op, flags, nil, w, w2)) end
    if type(to) == "table" then to[#to + 1] = str(S, v, op, w, w2) return to end
    return str(S, v, op, w, w2)
  end
  -- whether none of the names is a name reference (fe_bash.lua catx)
  function X.noref(S, ...)
    local V = S.vars
    for i = 1, select("#", ...) do
      local r = V[select(i, ...)]
      if r and r.n then return false end
    end
    return true
  end
  function str(S, v, op, w, w2)
    if op == "#" or op == "##" or op == "%" or op == "%%" then
      if v == "" then return "" end
      return trim(S, v, op, w(S))
    elseif op == "//" then
      local p = w(S)
      return replace(S, v, op, p, w2 and w2(S) or "")
    elseif op == "len" then
      return tostring(utf8len(S, v))
    elseif op == "sub" then
      return usub(S, v, w + 1, w + w2)
    end
    return casemod(S, v, op)
  end
end
