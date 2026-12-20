-- SPDX-License-Identifier: MIT
-- The editor owns the entire statement, including continuation lines.
local editor = R.need("../edit/editor")
local history = R.need("../edit/history")
local facts = R.need("../edit/facts")
local M = {}

function M.new(P, globals, compile)
  local complete = R.need("python/repl_complete").new(P, globals)
  local hist = history.session("python")
  local result
  local ed = editor.new{
    fd = 2, history = hist, facts = facts.new(), searchrun = true,
    prompt = function() return {{">>> "}} end,
    cont = "... ",
    spans = function() return {} end,
    complete = function(buf, cur)
      local ok, matches = pcall(complete, buf, cur)
      if ok then return matches end
    end,
    enter = function(buf)
      if not buf:find("\n") and (buf:match("^%s*$") or buf:match("^%s*#")) then return "run" end
      result = table.pack(compile(buf .. "\n"))
      local compiled, unit = result[1], result[2]
      -- Only a successful compile with no unit needs a continuation line.
      if compiled and not unit then return "more" end
      return "run"
    end,
  }
  return function()
    hist:reset()
    hist.dir = vp.getcwd() or ""
    result = nil
    local action, buf = ed:read()
    if action == "line" then
      hist:add(buf, hist.dir)
      return action, result
    end
    return action
  end
end

function M.help()
  local ed = editor.new{
    fd = 2, history = history.open(nil), facts = facts.new(),
    prompt = function() return {{"help> "}} end,
    spans = function() return {} end,
    complete = function() end,
    enter = function() return "run" end,
  }
  return function()
    local action, buf = ed:read()
    if action == "line" then return buf end
  end
end
return M
