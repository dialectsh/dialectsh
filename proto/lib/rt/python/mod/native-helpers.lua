-- SPDX-License-Identifier: MIT
-- Shared by native module initializers. The hyphen keeps this path private to Lua.
local M = {}

function M.defineDictClass(P, name, bases, namespace, orderedNames)
  local cls = P.class(name, bases, namespace, orderedNames)
  cls.has_dict = true
  return cls
end

function M.checkPositional(P, args, keywords, count)
  if #args ~= count or #keywords > 0 then P.bad_call(args, keywords, count, count) end
end

function M.copyNonDunderNames(P, G, source)
  for _,key in ipairs(R.need("python/stdlib")(P).array(source)) do
    if key:sub(1,2) ~= "__" then G[key] = P.lookup(source,key) end
  end
end

-- Invoke the Python constructor so custom initialization runs.
function M.raiseConstructed(P, H, cls, ...)
  P.raise(H.call(cls, ...))
end

-- P.make_exception builds the exception without calling the class.
function M.raiseDirect(P, cls, ...)
  P.raise(P.make_exception(cls, {...}))
end

return M
