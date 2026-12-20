-- SPDX-License-Identifier: MIT
-- Shared AST operations for the parser, annotation passes and generator.
local M = {repr_conversion=string.byte("r"), no_conversion=-1}

function M.node(at, kind, fields)
  local result = fields or {}
  result.kind, result.line, result.col = kind, at.line, at.col
  return result
end

local function clean_doc(text)
  local lines, margin = {}, nil
  for line in (text .. "\n"):gmatch("(.-)\n") do
    if line:find("\t") then
      local column = 0
      line = line:gsub("([^\t]*)\t",function(part)
        column = column + utf8.len(part,1,-1,true)
        local width = 8 - column % 8
        column = column + width
        return part .. string.rep(" ",width)
      end)
    end
    local start = line:find("[^ ]")
    if #lines == 0 then
      line = line:gsub("^ +","")
    elseif start then
      margin = math.min(margin or #line,start-1)
    end
    lines[#lines+1] = line
  end
  if margin then
    for i=2,#lines do lines[i] = lines[i]:sub(margin+1) end
  end
  return table.concat(lines,"\n")
end

function M.docstring_text(stmt)
  if stmt and stmt.kind == "Expr" and stmt.value.kind == "Constant" then
    local value = stmt.value.value
    if type(value) == "string" then return clean_doc(value) end
  end
end

function M.append_text(parts, at, text)
  if text == "" then return end
  local prev = parts[#parts]
  if prev and prev.kind == "Constant" then
    prev.value = prev.value .. text
  else
    parts[#parts + 1] = M.node(at, "Constant", {value=text})
  end
end

-- Defaults belong to the tail of the combined positional list.
function M.positional_parameters(arguments)
  local split = #arguments.posonlyargs
  local count = split + #arguments.args
  local required = count - #arguments.defaults
  local index = 0
  return function()
    index = index + 1
    if index > count then return end
    local name = arguments.posonlyargs[index] or arguments.args[index - split]
    return index, name, arguments.defaults[index - required]
  end
end

function M.each_target_name(target, bind, other)
  local kind = target.kind
  if kind == "Name" then
    bind(target.id)
  elseif kind == "Starred" then
    M.each_target_name(target.value, bind, other)
  elseif kind == "List" or kind == "Tuple" then
    for _, item in ipairs(target.elts) do M.each_target_name(item, bind, other) end
  elseif other then
    other(target)
  end
end

return M
