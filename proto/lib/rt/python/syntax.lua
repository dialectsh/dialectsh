-- SPDX-License-Identifier: MIT
-- Presentation for script execution. --check keeps the compiler's diagnostics.
local M = {}
local semantic = {
  ["return outside function"] = "'return' outside function",
  ["yield outside function"] = "'yield' outside function",
  ["break outside loop"] = "'break' outside loop",
  ["continue outside loop"] = "'continue' not properly in loop",
}

local function location(source, line)
  local previous
  local index = 0
  for text in (source:gsub("\r\n?", "\n") .. "\n"):gmatch("([^\n]*)\n") do
    index = index + 1
    if index == line then return text, previous end
    if text:match("^%s*[^%s#]") then previous = {text:match("^%s*(%w+)"), index} end
  end
  return "", previous
end

local function detail(err, text, previous, line)
  local msg = err.m
  local param = msg:match("^duplicate parameter (.+)$")
  if param then return "duplicate argument " .. param .. " in function definition" end
  if semantic[msg] or msg:match("^keyword argument repeated:") then return semantic[msg] or msg end
  local col = err.col or 1
  local token = text:sub(col):match("^[%w_]+") or ""
  local width = math.max(1, #token)
  if msg == "expected an indented block" and previous and previous[1] then
    local kind = ({def="function definition", class="class definition"})[previous[1]]
    msg = msg .. " after " .. (kind or "'" .. previous[1] .. "' statement") .. " on line " .. previous[2]
  elseif msg == "unexpected indent" then
    width = 0
  elseif msg == "expected an expression" then
    msg = "invalid syntax"
  elseif msg == "unterminated string literal" then
    msg = msg .. " (detected at line " .. line .. ")"
  elseif msg == "invalid assignment target" and token:match("^%d+$") and text:sub(col+#token):match("^%s*=") then
    msg = "cannot assign to literal here. Maybe you meant '==' instead of '='?"
  end
  return msg:gsub("^unclosed ('.')$", "%1 was never closed"), width
end

function M.report(S, source, err)
  local filename = S.file and R.need("python/source").absolute_entry(S.file)
    or (S.script and "<string>" or "<stdin>")
  local line = err.line or 1
  local text, previous = location(source, line)
  local msg, width = detail(err, text, previous, line)
  -- The compiler reports semantic errors without source for command strings.
  -- A script file supplies the offending line even for these errors.
  if S.file and not width then
    local rest = text:sub(err.col or 1)
    local range = rest:match("^[%w_]+") or ""
    if semantic[err.m] then range = rest:match("^[^;#]*") end
    if msg:match("^keyword argument repeated:") then range = rest:match("^[^,)]*") end
    range = range:match("^(.*%S)") or ""
    width = math.max(1, utf8.len(range) or #range)
  end
  local lines = {string.format('  File "%s", line %d', filename, line)}
  if width and text:find("%S") then
    local margin = text:match("^%s*")
    lines[#lines+1] = "    " .. text:sub(#margin+1)
    if width > 0 then
      local prefix = text:sub(#margin+1, (err.col or 1)-1)
      lines[#lines+1] = "    " .. string.rep(" ", utf8.len(prefix) or #prefix) .. string.rep("^", width)
    end
  end
  local cls = (msg:find("^unexpected indent") or msg:find("^expected an indented") or msg:find("^unindent")) and "IndentationError" or "SyntaxError"
  vp.write(2, table.concat(lines, "\n") .. "\n" .. cls .. ": " .. msg .. "\n")
end

return M
