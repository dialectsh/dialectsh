-- SPDX-License-Identifier: MIT
-- The words with which Lua itself reports a fault in a program (the errors of its core and its standard library, from
-- third_party/lua-5.4.9/src). A native function that raises one of them did not expect its input, and Python code may
-- catch that. Everything else that comes as a string, such as a limit, a refusal of a policy or a failure of the
-- system, is not named here and stays out of Python's reach.
local WORDS = {
  -- lvm.c, ldebug.c, ldo.c, ltm.c
  "attempt to index a", "attempt to call a", "attempt to concatenate a", "attempt to get length of a",
  "attempt to perform arithmetic on a", "attempt to perform bitwise operation on a", "attempt to compare two ",
  "attempt to divide by zero", "attempt to perform 'n%",
  "attempt to yield across a C-call boundary", "attempt to yield from outside a coroutine",
  "number has no integer representation", "string length overflow", "'for' step is zero",
  "bad 'for' initial value (", "bad 'for' limit (", "bad 'for' step (",
  "'__index' chain too long; ", "'__newindex' chain too long; ",
  "table index is nil", "table index is NaN", "table overflow", "invalid key to 'next'",
  "memory allocation error: block too big",
  -- lauxlib.c, lbaselib.c, lcorolib.c
  "bad argument #", "stack overflow (", "buffer too large", "object length is not an integer",
  "'__tostring' must return a string", "cannot change a protected metatable", "assertion failed!",
  "cannot resume dead coroutine", "cannot resume non-suspended coroutine", "too many arguments to resume",
  "too many results to resume",
  -- lstrlib.c, ltablib.c, lutf8lib.c, loslib.c
  "invalid value (", "invalid order function for sorting", "too many results to unpack",
  "wrong number of arguments to 'insert'", "resulting string too large", "string slice too long",
  "malformed pattern (", "missing '[' after '%f' in pattern", "pattern too complex", "too many captures",
  "unfinished capture", "invalid pattern capture", "invalid capture index %", "invalid use of '%' in replacement string",
  "invalid replacement value (a ", "invalid conversion '%", "invalid format (too long)", "invalid format option '",
  "missing size for format option 'c'", "specifier '%q' cannot have modifiers",
  "modifiers for format '%a'/'%A' not implemented", "invalid UTF-8 code", "initial position is a continuation byte",
  "invalid conversion specification: '",
}
-- words with a value in the middle
local PATTERNS = {
  "^attempt to compare %a[%w_. ]* with ", "^number %(.-%) has no integer representation",
  "^number [^\n]- has no integer representation", "^variable '.-' got a non%-closable value",
  "^%d+%-byte integer does not fit into Lua Integer", "^integral size %(%-?%d+%) out of limits",
  "^field '.-' is not an integer$", "^field '.-' is out%-of%-bound$", "^field '.-' missing in date table$",
}

local M = {}

-- The message without the source position that Lua puts before it. A position is a name, a line number and nothing
-- else: a message that quotes another one ("policy hook failed: p.lua:1: ...") is not a fault of the code that runs.
function M.body(text)
  local name, rest = text:match("^([^\n]-):[%d?]+: (.*)$")
  if name and not name:find(": ", 1, true) then return rest end
  return text
end

function M.is(body)
  for _, words in ipairs(WORDS) do
    if body:sub(1, #words) == words then return true end
  end
  for _, pattern in ipairs(PATTERNS) do
    if body:find(pattern) then return true end
  end
  return false
end

return M
