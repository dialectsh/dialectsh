-- SPDX-License-Identifier: MIT
-- rt/shfast.lua: the sh command path's short cut for builtins and functions, called by R.simple (lib/rt/exec.lua)
-- with its invoke. Loaded by rt/exec.lua.
local vp, R = vp, R
local pcall = pcall
local hooks = R.need("policy").hooks
-- sh: a special builtin, function or builtin without assignments, run as R.exec would with nothing to trace, ask or
-- launch; nil when R.exec must decide (R.resolve's order; its sh-only names go there)
local SHNAMES = {typeset = 1, integer = 1, print = 1, builtin = 1, whence = 1, source = 1, chdir = 1}
return function(S, argv, invoke)
  if S.opts.xtrace or #hooks > 0 or S.restricted or S.lsh or S.tail or S.oneshot or S.rdl or S.xtdone or S.stagefn
        or R.direct then
    return nil
  end
  local name = argv[1]
  if name:find("\0", 1, true) then return nil end
  local B = R.builtin
  if R.special[name] then
    local impl = B[name]
    if not impl then return nil end
    S.wfail = nil
    local r = impl(S, argv) or 0
    if S.wfail then r = R.shwfail(S, name) end
    return r
  end
  local fn = S.funcs[name]
  if fn then
    local ok, r = invoke(S, argv, "function", fn)
    if not ok then error(r, 0) end
    return r or 0
  end
  local impl = not SHNAMES[name] and B[name]
  if not impl then return nil end
  -- invoke's work for an sh builtin: the rest it saves and sets is for functions, utilities and bash
  S.wfail = nil
  local ob, obk = S.bltn, S.bltnk
  S.bltn, S.bltnk = name, "b"
  vp.crashtag(name, "b")
  local ok, r = pcall(impl, S, argv)
  S.bltn, S.bltnk = ob, obk
  vp.crashtag(ob, obk)
  if S.wfail then
    if ok then
      r = R.shwfail(S, name)
    else
      S.wfail = nil
    end
  end
  if not ok then error(r, 0) end
  return r or 0
end
