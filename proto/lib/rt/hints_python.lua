-- SPDX-License-Identifier: MIT
-- rt/hints_python.lua: Python's messages for a module or a name of a module that dialectsh-python does not have. The
-- exception keeps CPython's words, as scripts read them (str(e), traceback.format_exc()); what to write instead is added
-- when an uncaught exception is printed, where CPython adds its own suggestions. The table: hints/python.lua. MIT
local R = R
local M = {}

local function tail(key, S)
  local H, T = R.need("hints"), R.need("hints/python")
  local hint = H.find("python", key)
  if hint == nil and not T.known[key] then return nil end
  return H.tail("python", hint == nil and "known name" or key, S)
end

-- the printed exception TEXT, with the replacement at its last line when that is about something CPython has
function M.add(text, S)
  local line = text:match("[^\n]*$")
  local key = line:match("^ModuleNotFoundError: No module named '([%w_.]+)'$")
  local module, name = line:match("^AttributeError: module '([%w_.]+)' has no attribute '([%w_]+)'")
  if not module then
    name, module = line:match("^ImportError: cannot import name '([%w_]+)' from '([%w_.]+)' %(unknown location%)$")
  end
  if module then
    key = module .. "." .. name
  else
    -- (a method that a class here lacks, when the table has it)
    local class, method = line:match("^AttributeError: '([%w_]+)' object has no attribute '([%w_]+)'")
    if class and R.need("hints/python")[class .. "." .. method] then key = class .. "." .. method end
  end
  local more = key and tail(key, S)
  return more and text .. "; " .. more or text
end

-- python -m NAME, which cannot run it. here: the module is there, without a command of its own
function M.module(name, here)
  local key = "-m " .. name
  local more = tail(key)
  if not more and (here or R.need("hints").find("python", name) ~= nil) then
    more = R.need("hints").tail("python", "known name")
  end
  local text = here and key .. " is not supported" or "No module named " .. name
  return more and text .. "; " .. more or text
end

return M
