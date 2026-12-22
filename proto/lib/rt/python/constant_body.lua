-- SPDX-License-Identifier: MIT
-- Shared execution template for constant code rebuilt from its constant pool.
return function(P, code)
  -- A compiled module's original initializer closes over its old constants.
  -- Force eval and exec through the new template too.
  code.init = nil
  local t = code.template
  if not t then
    t = {names={}, positional_count=0, posonly_count=0, byname={}}
    code.template = t
  end
  t.body = function(env, fn)
    local frame <close> = P.frame(fn.code, fn.context, env, nil, nil, true)
    local info = fn.code.info
    frame.line = info.lines[#info.lines-1]
    frame.value = info.constants[info.return_slot]
    return frame
  end
  local first = code.info.constants[1]
  t.doc = type(first) == "string" and first or nil
end
