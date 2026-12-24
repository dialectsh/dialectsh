-- SPDX-License-Identifier: MIT
-- The document type declaration: its identifiers, and from the declarations inside it the entities and the defaults of
-- attributes. The declarations are told from each other and from what may not stand between them. The grammar inside
-- each is not checked.
local lexical = R.need("python/xml_lexical")
local kinds = {ELEMENT = true, ATTLIST = true, ENTITY = true, NOTATION = true}

-- The place of the ">" that ends the declaration at I, or nil and the place of a quote that nothing closes.
local function declaration_end(s, i)
  while true do
    i = s:find("['\">]", i)
    if not i or s:sub(i, i) == ">" then return i end
    local last = s:find(s:sub(i, i), i + 1, true)
    if not last then return nil, i end
    i = last + 1
  end
end

-- INVALID(place) and FAIL(place, message) raise. DECODE resolves the references of an entity's value.
return function(P, s, start, dtd, plain, emit, invalid, fail, decode)
  local N = P.none
  local pos = start + 9
  local function stray(at)
    local place, token = lexical.stray(s, at)
    if token then fail(place, "syntax error") end
    invalid(place, at)
  end
  local function blank()
    local from = pos
    pos = s:match("^%s*()", pos)
    if pos > #s then fail(pos, "no element found") end
    return pos > from
  end
  if not s:find("^%s", pos) then stray(start) end
  blank()
  local stop = lexical.name(s, pos, plain)
  if not stop then
    if s:find("^[%w_:%-%.\128-\255]", pos) then fail(pos, "syntax error") end
    stray(pos)
  end
  local name = s:sub(pos, stop - 1)
  pos = stop
  local spaced = blank()
  local function literal()
    if not s:find("^['\"]", pos) then stray(pos) end
    if not spaced then invalid(pos) end
    local last = s:find(s:sub(pos, pos), pos + 1, true)
    if not last then fail(pos, "unclosed token") end
    local value = s:sub(pos + 1, last - 1)
    pos = last + 1
    if not s:find("^[%s>%[%%]", pos) then invalid(pos, pos) end
    spaced = blank()
    return value
  end
  local public, system = N, N
  local key = spaced and s:match("^(%u+)%f[%W]", pos)
  if key == "PUBLIC" or key == "SYSTEM" then
    pos = pos + 6
    spaced = blank()
    if key == "PUBLIC" then
      local at = pos
      public = literal()
      local bad = public:find("[^%w \n\r%-'()+,./:=?;!*#@$_%%]")
      if bad then fail(at + bad, "illegal character(s) in public id") end
    end
    system = literal()
  end
  dtd.external = system ~= N
  local function attribute_list(text, at)
    local tag, pos = text:match("^<!ATTLIST%s+([^%s>]+)()")
    while tag do
      local attribute, first = text:match("^%s+([^%s]+)%s+()", pos)
      if not attribute then return end
      -- The type is a name, a list in parentheses, or NOTATION and such a list.
      local rest = text:match("^%u*%s*%b()%s*()", first) or text:match("^%u+%s+()", first)
      if not rest then return end
      local key = tag .. " " .. attribute
      local known = dtd.attributes[key]
      dtd.attributes[key] = true
      if not known and not text:find("^CDATA%s", first) then dtd.tokens[key] = true end
      rest = text:match("^#FIXED%s+()", rest) or rest
      local last = text:match("^#%u+()", rest)
      if not last then
        local quote = text:match("^['\"]", rest)
        last = quote and text:find(quote, rest + 1, true)
        if not last then return end
        local value = text:sub(rest + 1, last - 1)
        local less = value:find("<", 1, true)
        if less then invalid(at + rest + less - 1) end
        value = decode(value, at + rest, "attribute")
        if not known then
          local defaults = dtd.defaults[tag] or {}
          dtd.defaults[tag] = defaults
          defaults[#defaults + 1] = {attribute, value}
        end
        last = last + 1
      end
      pos = last
    end
  end
  local function entity(text, at)
    local id, first, value = text:match([[^<!ENTITY%s+([%w_.:-]+)%s+()['"](.*)]])
    if not id then
      local kind
      id, kind, first = text:match("^<!ENTITY%s+([^%s%%]+)%s+(%u+)%s+()")
      if not id or kind ~= "SYSTEM" and kind ~= "PUBLIC" or dtd.entities[id] or dtd.outside[id] then return end
      local function quoted()
        local quote = text:match("^['\"]", first)
        local last = quote and text:find(quote, first + 1, true)
        if not last then return N end
        local found = text:sub(first + 1, last - 1)
        first = text:match("^%s*()", last + 1)
        return found
      end
      local public = kind == "PUBLIC" and quoted() or N
      if public ~= N then public = public:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "") end
      dtd.outside[id] = {public=public, system=quoted(), binary=text:find("^NDATA%s", first) ~= nil}
      return
    end
    value = value:sub(1, value:find(text:sub(first, first), 1, true) - 1)
    if value:find("%%") then return end
    value = decode(value, at + first, "entity")
    if not dtd.outside[id] then dtd.entities[id] = dtd.entities[id] or value end
  end
  if s:sub(pos, pos) == "[" then
    pos = pos + 1
    while true do
      blank()
      local c = s:sub(pos, pos)
      if c == "]" then break end
      local at, bad, declared = nil, pos, nil
      if s:find("^<!%-%-", pos) then
        at, bad = lexical.comment(s, pos)
        if at and emit then emit("comment", bad) end
      elseif s:find("^<%?", pos) then
        at, bad, declared = lexical.instruction(s, pos, plain)
        if declared then fail(pos, "XML or text declaration not at start of entity") end
        if at and emit then emit("pi", bad) end
      elseif c == "%" then
        at, bad = lexical.reference(s, pos, plain)
        dtd.external = true
      else
        local kind = s:match("^<!(%u+)%s", pos)
        if not kinds[kind] then stray(pos) end
        local last, quote = declaration_end(s, pos)
        if quote then invalid(nil, quote) end
        if not last then fail(#s + 1, "no element found") end
        local text = s:sub(pos, last)
        if kind == "ATTLIST" then attribute_list(text, pos) elseif kind == "ENTITY" then entity(text, pos) end
        at = last + 1
      end
      if not at then invalid(bad, pos) end
      pos = at
    end
    pos = pos + 1
    blank()
  end
  if s:sub(pos, pos) ~= ">" then stray(pos) end
  return pos + 1, P.tuple({name, public, system})
end
