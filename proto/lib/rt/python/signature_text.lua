-- SPDX-License-Identifier: MIT
-- Parse builtin text signatures without evaluating arbitrary defaults.
return function(P,G,parameter,signature,parameter_kind)
  local B,N=P.builtins,P.none
  local POSITIONAL_ONLY, POSITIONAL_OR_KEYWORD = 0, 1
  local VAR_POSITIONAL, KEYWORD_ONLY = 2, 3
  local function value_error(msg) P.fail("ValueError", msg) end
  local function parts(text)
    local result, start, depth, quote, escape = {}, 1, 0, nil, false
    for i = 1, #text do
      local c = text:sub(i, i)
      if quote then
        if escape then escape = false
        elseif c == "\\" then escape = true
        elseif c == quote then quote = nil end
      elseif c == "'" or c == '"' then quote = c
      elseif c == "(" or c == "[" or c == "{" then depth = depth + 1
      elseif c == ")" or c == "]" or c == "}" then depth = depth - 1
      elseif c == "," and depth == 0 then
        result[#result + 1] = text:sub(start, i - 1)
        start = i + 1
      end
    end
    if quote or depth ~= 0 then value_error("invalid builtin signature") end
    if start <= #text then result[#result + 1] = text:sub(start) end
    return result
  end
  local function literal(s)
    s = s:match("^%s*(.-)%s*$")
    if s == "" then return nil end
    if s == "None" then return N end
    if s == "False" then return false end
    if s == "True" then return true end
    if s:sub(1, 1) == "(" and s:sub(-1) == ")" then
      local values = {}
      for _, item in ipairs(parts(s:sub(2, -2))) do values[#values + 1] = literal(item) end
      return P.tuple(values)
    end
    if s == "{}" then return P.dict() end
    if s == "Warning" or s == "getattr" or s == "float" then return B[s] end
    if s == "sys.maxsize" then return math.maxinteger end
    if s == "WRAPPER_ASSIGNMENTS" or s == "WRAPPER_UPDATES" then
      return P.attr(P.import_module("functools",0),s)
    end
    local number = tonumber(s)
    if number then return number end
    if s:match("^[%d+|%s%-]+$") then
      local combined, term, pos = 0, 0, 1
      local op = "+"
      while true do
        local digits, next_op, next_pos = s:match("^%s*([%+%-]?%d+)%s*([|+%-]?)()",pos)
        local value = digits and math.tointeger(digits)
        if not value then value_error("invalid integer default") end
        if op == "|" then combined, term = combined | term, value
        elseif op == "+" then term = term + value
        else term = term - value end
        if next_op == "" then
          if next_pos <= #s then value_error("invalid integer default") end
          return combined | term
        end
        pos, op = next_pos, next_op
      end
    end
    local bytes, str = s:match("^(b?)'(.*)'$")
    if str then
      if str == "\\n" then str = "\n" end
      if bytes == "b" then return P.bytes(str) end
      return str
    end
    value_error("invalid builtin signature")
  end
  local function from_text(text, skip_receiver)
    if not text then value_error("no signature found for builtin") end
    if type(text) ~= "string" or not text:match("^%(.*%)$") then value_error("invalid signature") end
    local params = {}
    local index = text:find("/", 1, true) and POSITIONAL_ONLY or POSITIONAL_OR_KEYWORD
    for _, part in ipairs(parts(text:sub(2, -2))) do
      local arg = part:match("^%s*(.-)%s*$")
      if arg == "/" then index = POSITIONAL_OR_KEYWORD
      elseif arg == "*" then index = KEYWORD_ONLY
      else
        local prefix, name, default = arg:match("^([%$%*]*)([%w_]+)=?(.*)$")
        if not name then value_error("invalid builtin signature") end
        local kind = prefix == "$" and POSITIONAL_ONLY or parameter_kind(prefix, index)
        if skip_receiver or prefix == "$" and name ~= "self" then skip_receiver = false
        else params[#params + 1] = parameter(name, kind, literal(default)) end
        if kind == VAR_POSITIONAL then index = KEYWORD_ONLY end
      end
    end
    return signature(P.list(params))
  end
  G._signature_strip_non_python_syntax = P.native(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    local text=a[1]
    if text==N or text=="" then return P.tuple({text,N}) end
    if type(text)~="string" then P.fail("TypeError", P.must_be("signature","str",text)) end
    local params,receiver={},N
    for _,part in ipairs(parts(text:sub(2,-2))) do
      local arg=part:match("^%s*(.-)%s*$")
      if arg:sub(1,1)=="$" then
        receiver=#params
        arg=arg:sub(2)
      end
      params[#params+1]=arg:gsub("^([%w_]+)%s*=%s*","%1=")
    end
    return P.tuple({"("..table.concat(params,", ")..")",receiver})
  end)
  return from_text
end
