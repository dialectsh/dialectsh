-- SPDX-License-Identifier: MIT
-- Code object flags for function creation, generators and async conversion.
local flags = {
  CO_OPTIMIZED = 0x01,
  CO_NEWLOCALS = 0x02,
  CO_VARARGS = 0x04,
  CO_VARKEYWORDS = 0x08,
  CO_NESTED = 0x10,
  CO_GENERATOR = 0x20,
  CO_COROUTINE = 0x80,
  CO_ITERABLE_COROUTINE = 0x100,
  CO_ASYNC_GENERATOR = 0x200,
}

flags.BASE = flags.CO_OPTIMIZED | flags.CO_NEWLOCALS
function flags.base(nested)
  return flags.BASE | (nested and flags.CO_NESTED or 0)
end

return flags
