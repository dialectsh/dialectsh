-- SPDX-License-Identifier: MIT
-- nucli.lua: the command line of dialectsh-nu, the part of nu 0.117's that scripts and tests use (`^$nu.current-exe ...`).
-- Options come first; the first word that is not one is the script file, and every word after it (or after the value
-- of -c) is an argument of the script's `def main`. A nu option this frontend does not implement fails loudly. MIT
local R, vp = R, vp
local M = {}
M.VERSION = "0.117.0"

local function nuerr(code, msg, help)
  vp.write(2, "Error: " .. code .. "\n\n  x " .. msg .. "\n" .. (help and ("  help: " .. help .. "\n") or "") .. "\n")
  return 1
end
local function unsupported(what)
  vp.write(2, "Error: nu::shell::error\n\n  x unsupported: " .. R.need("hints").text("nu", what) .. "\n\n")
  return 1
end

-- nu's experimental options in 0.117 and their defaults; dialectsh-nu behaves as the defaults only
local EXPERIMENTAL = {example = false, ["dc-glob"] = false, ["reorder-cell-paths"] = true, pipefail = true,
  ["enforce-runtime-annotations"] = true, ["native-clip"] = false, ["cell-path-types"] = false}
local EXPNAMES = "example, dc-glob, reorder-cell-paths, pipefail, enforce-runtime-annotations, native-clip, cell-path-types"
local function experimental(v)
  local body = v:match("^%s*%[(.*)%]%s*$") or v
  for item in body:gmatch("[^,%s]+") do
    local name, val = item:match("^([^=]+)=(.*)$")
    name = name or item
    local on = true
    if val == "true" then on = true elseif val == "false" then on = false
  elseif val then
    vp.write(2, "Warning: nu::experimental_option::invalid_assignment\n\n  ! Invalid assignment for `" .. name .. "`, expected `true` or `false`, got `"
        .. val .. "`\n\n") on = nil
  end
    if name == "all" then
      if on ~= nil then for n, d in pairs(EXPERIMENTAL) do if n ~= "example" and d ~= on then return unsupported("--experimental-options " .. item) end end end
    elseif EXPERIMENTAL[name] == nil then
      return nuerr("nu::shell::error", "Invalid value for `--experimental-options`", "Valid experimental options: " .. EXPNAMES)
    elseif on ~= nil and name ~= "example" and EXPERIMENTAL[name] ~= on then
      return unsupported("--experimental-options " .. item)
    end
  end
end

-- nu options that take a value and are accepted without effect here (no config is ever read, tables are not drawn)
local IGNORED_VAL = {["table-mode"] = true, m = true, ["log-level"] = true, ["log-target"] = true}
local IGNORED = {["no-config-file"] = true, n = true, ["no-history"] = true, ["no-std-lib"] = true}
-- nu options that exist but are not implemented
local KNOWN = {i = true, interactive = true, l = true, login = true, e = true, execute = true, ["no-newline"] = true, mcp = true,
  ["mcp-transport"] = true, ["mcp-port"] = true, ["mcp-host"] = true, ["mcp-allowed-hosts"] = true, ["mcp-allowed-origins"] = true,
  I = true, ["include-path"] = true, config = true, ["env-config"] = true, ["config-home"] = true, ["log-file"] = true,
  ["log-include"] = true, ["log-exclude"] = true, lsp = true, dap = true, ["ide-goto-def"] = true, ["ide-hover"] = true,
  ["ide-complete"] = true, ["ide-check"] = true, ["ide-ast"] = true, ["plugin-config"] = true, plugins = true, t = true, threads = true}
local TAKES = {c = true, commands = true, ["error-style"] = true, ["experimental-options"] = true}
for k in pairs(IGNORED_VAL) do TAKES[k] = true end

-- -> a status to exit with, or nil after setting S.script or S.file, S.pos and S.dialect
function M.cli(S, argv, own)
  S.dialect = "nu"
  local i, cmd, stdin = 1, nil, false
  local function opt(name, val, dash)
    if name == "h" or name == "help" then vp.write(1, R.usage(own, "nu")) return 0 end
    if name == "v" or name == "version" then
      -- as `nu` (a compatibility name), nu's own form, which scripts compare; as dialectsh-nu, dialectsh's name first
      vp.write(1, (own == "nu" and M.VERSION or ("dialectsh " .. R.VERSION .. " (nu " .. M.VERSION .. " compatible subset)")) .. "\n")
      return 0
    end
    if name == "c" or name == "commands" then cmd = val
    elseif name == "stdin" then stdin = true
    elseif name == "error-style" then
      if val ~= "fancy" and val ~= "plain" and val ~= "short" then
        return nuerr("nu::shell::error", "Invalid value for `--error-style`", "Valid error style values: fancy, plain, short")
      end
    elseif name == "experimental-options" then return experimental(val)
    elseif IGNORED[name] or IGNORED_VAL[name] then
    elseif KNOWN[name] then return unsupported("the option " .. dash .. name)
    else return nuerr("nu::shell::error", "Unknown flag '" .. dash .. name .. "'", "Use `nu --help` to see available flags.") end
  end
  while argv[i] and cmd == nil do
    local x = argv[i]
    -- dialectsh's own options, before nu's
    if x == "--untrusted" or x == "--untrusted=2" then vp.untrusted(true) i = i + 1
    elseif x == "--untrusted=3" then return R.nolevel3()
    elseif x == "--" then i = i + 1 break
    elseif x:match("^%-%-[%a]") then
      local name, val = x:match("^%-%-([^=]+)=(.*)$")
      name = name or x:sub(3)
      if TAKES[name] and val == nil then
        val = argv[i + 1] i = i + 1
        if val == nil then
          return nuerr("nu::shell::error", "--" .. name .. " expects a value", "Provide a value: `--" .. name .. " <value>` or `--" .. name .. "=<value>`.")
        end
      end
      local r = opt(name, val, "--") if r then return r end
      i = i + 1
    elseif x:match("^%-[%a]") then
      -- a cluster of short options (-nc 'src'); the last may take a value, given after it or as -c=value
      local letters, val = x:match("^%-([^=]+)=(.*)$")
      letters = letters or x:sub(2)
      for k = 1, #letters do
        local c = letters:sub(k, k)
        local v
        if TAKES[c] then
          if k < #letters then
            return nuerr("nu::shell::error", "-" .. c .. " expects a value", "Provide a value: `-" .. c .. " <value>` or `-" .. c .. "=<value>`.")
          end
          v = val
          if v == nil then v = argv[i + 1] i = i + 1
            if v == nil then
              return nuerr("nu::shell::error", "-" .. c .. " expects a value", "Provide a value: `-" .. c .. " <value>` or `-" .. c .. "=<value>`.")
            end
          end
        end
        local r = opt(c, v, "-") if r then return r end
      end
      i = i + 1
    else break end
  end
  if cmd ~= nil then
    S.script = cmd
    S.pos = table.move(argv, i, #argv, 1, {})
  elseif argv[i] then
    local f = argv[i]
    local st = vp.stat(f)
    if not st then return nuerr("nu::shell::io::file_not_found", "File not found", "'" .. f .. "' does not exist") end
    if st.type == "d" then return nuerr("nu::shell::io::is_a_directory", "I/O error", "The error occurred at '" .. f .. "'") end
    if not vp.access(f, "r") then return nuerr("nu::shell::io::permission_denied", "I/O error: Permission denied", "The error occurred at '" .. f .. "'") end
    S.file = f S.arg0 = f
    S.pos = table.move(argv, i + 1, #argv, 1, {})
  elseif not stdin and vp.isatty(0) then
    -- no script and a terminal: there is no nu prompt, so say so rather than wait for a script on stdin
    vp.write(2, (own or "dialectsh-nu") .. ": there is no interactive nu prompt; run a script file, -c COMMAND, or a script on stdin\n")
    return 2
  end
  -- --stdin: the whole of stdin is $in of the script, as a string; input that is not UTF-8 would be binary in nu
  if stdin then
    local t = {}
    while true do local d, e = vp.read(0, 65536)
      if not d then return nuerr("nu::shell::io::io_error", "I/O error", "standard input: " .. tostring(e)) end
      if d == "" then break end t[#t + 1] = d end
    local s = table.concat(t)
    if not utf8.len(s) then return unsupported("--stdin with input that is not UTF-8") end
    S.nustdin = s
  end
end
return M
