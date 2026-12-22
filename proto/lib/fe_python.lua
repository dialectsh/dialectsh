-- SPDX-License-Identifier: MIT
-- File and dynamic callers compile statements (exec), an expression (eval) or
-- interactive input (single). Resolve flags and rewrite postponed annotations
-- before the generator mangles private names.
local diagnostics = require("diagnostics")
local parser = require("parser")
local gen = require("gen")
local future = require("future")
local fe = {program=true, chunk=true, trace_source=true, environment="python"}
fe.tokens = require("lex").tokens
fe.parse = parser.parse
fe.operations = require("codeinfo").operations

function fe.compile(src, mode, inherited, optimize, interactive, digit_limit)
  local body = parser.parse(src, mode, interactive, digit_limit)
  local flags = future.prepare(body, inherited)
  return gen.compile(body, mode, flags, optimize), flags
end

function fe.units(src, opts)
  local code = fe.compile(src, "exec", nil, nil, nil, opts and opts.digit_limit)
  return function()
    local unit = code
    code = nil
    return unit
  end
end

-- check returns Lua for the caller to load to verify VM limits, without running it.
function fe.check(src, opts)
  local ok, next_unit = pcall(fe.units, src, opts)
  if ok then return {}, next_unit() end
  if diagnostics.is_syntax_error(next_unit) then return {next_unit} end
  error(next_unit, 0)
end

return fe
