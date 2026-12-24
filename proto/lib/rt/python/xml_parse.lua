-- SPDX-License-Identifier: MIT
-- Read an XML document, or a part of one that ends between tokens, as events and as a tree of elements.
local lexical = R.need("python/xml_lexical")
local doctype = R.need("python/xml_doctype")
local MAX_TREE_DEPTH = 300
local EXPANSION_FREE, EXPANSION_FACTOR = 8388608, 100
-- What a default counts, whatever its length: the elements share its text.
local DEFAULT_COST = 10
local predefined = {amp="&", lt="<", gt=">", apos="'", quot='"'}

-- FAIL raises ParseError with a message of expat. ELEMENT makes an element. SOURCE gives the text of the data.
return function(P, H, fail, element, source)
  local N = P.none
  -- PLAIN in STATE: names are not split into prefix and name.
  local function parse(data, emit, state, final)
    local s = source(data)
    state = state or {}
    local plain, stack = state.plain, state.stack or {}
    local dtd, declared, root, last = state.dtd, state.declared, state.root, state.last
    local pieces = state.pieces or {}
    local forbidden = lexical.forbidden(s)
    local here = 1
    local function mark(pos)
      here = pos
      if state.position then state.position(pos) end
    end
    local function raise(pos, message)
      mark(pos)
      fail(message)
    end
    -- At AT the token that begins at START is not well-formed. Without AT the text ends inside the token.
    local function invalid(at, start)
      if at and at < forbidden then raise(at, "not well-formed (invalid token)") end
      if forbidden <= #s then raise(forbidden, "not well-formed (invalid token)") end
      raise(start, "unclosed token")
    end
    local resolve
    local function add(text)
      if text == "" then return end
      if emit then emit("data", text) end
      pieces[#pieces + 1] = text
    end
    -- What entities and defaults add may be 8 MB, and more only up to a multiple of the document read so far.
    local function count(added)
      dtd.added = dtd.added + added
      if dtd.added > EXPANSION_FREE and dtd.added > (EXPANSION_FACTOR - 1) * ((state.read or 0) + here) then
        fail("limit on input amplification factor (from DTD and entities) breached")
      end
    end
    -- The text of the named entity. VALUE: the reference stands in an attribute's value. AT is its place, or nil.
    -- PARTS: the text of the element before the reference.
    local function entity(key, value, at, parts)
      if predefined[key] then return predefined[key] end
      local text = dtd and dtd.entities[key]
      if text then
        count(#text)
        if dtd.open[key] then fail("recursive entity reference") end
        if text:find("<", 1, true) then fail(value and "not well-formed (invalid token)" or "undefined entity") end
        if not value and text:find("]]>", 1, true) then fail("not well-formed (invalid token)") end
        dtd.open[key] = true
        text = resolve(text, 1, #text + 1, nil, nil, value, parts)
        dtd.open[key] = nil
        return text
      end
      if parts then
        add(table.concat(parts))
        for i = #parts, 1, -1 do parts[i] = nil end
      end
      local outside = dtd and dtd.outside[key]
      if outside then
        if at then mark(at) end
        if outside.binary then fail("reference to binary entity") end
        if value then fail("reference to external entity in attribute") end
        if not state.custom and emit then
          local context = {key}
          for name in pairs(dtd.open) do context[#context + 1] = name end
          emit("external", {context=table.concat(context, "\f"), system=outside.system, public=outside.public})
        end
      elseif not dtd or not dtd.external or state.standalone then fail("undefined entity") end
      -- One that an external part may declare is left out.
      if value or state.skip and not state.custom then return "" end
      text = state.custom and P.lookup(state.custom, key)
      if text == nil then
        dtd.undefined = key
        fail("undefined entity")
      end
      if type(text) ~= "string" then P.fail("TypeError", "entity replacement must be text") end
      return text
    end
    -- TEXT from FROM up to but not with STOP, its references resolved. OFFSET is the place in the document before that
    -- of TEXT, or nil. EACH is told the place of each reference. VALUE: "attribute" for the value of an attribute, where
    -- a line end or a tab as such is a blank, but not one written as a reference; "entity" for the value of an entity,
    -- where references to entities stay. PARTS gets the pieces of the text of an element.
    function resolve(text, from, stop, offset, each, value, outer)
      local parts, pos = outer or {}, from
      local function literal(last)
        local part = text:sub(pos, last)
        parts[#parts + 1] = value == "attribute" and part:gsub("[\t\n\r]", " ") or part
      end
      while true do
        local at = text:find("&", pos, true)
        if not at or at >= stop then break end
        literal(at - 1)
        if each then each(at) end
        local after, key, character = lexical.reference(text, at, plain)
        if not after then
          if not offset then fail(not key and not value and "unclosed token" or "not well-formed (invalid token)") end
          if offset ~= 0 then key = key or at end
          invalid(key and key + offset, at + offset)
        end
        if character == false then
          if offset then mark(at + offset) end
          fail("reference to invalid character number")
        end
        -- (first the text: an entity adds its pieces to PARTS too)
        local found = character or value == "entity" and text:sub(at, after - 1)
          or entity(key, value, offset and at + offset, outer)
        parts[#parts + 1] = found
        pos = after
      end
      literal(stop - 1)
      return outer and "" or table.concat(parts)
    end
    -- The element gets its text at the next tag, all pieces at once, as in CPython.
    local function settle()
      if not pieces[1] then return end
      -- Text after a child closes belongs to its tail until the next element.
      P.setattr(last or stack[#stack], last and "tail" or "text", table.concat(pieces))
      pieces = {}
    end
    local function text(from, stop)
      if not stack[1] then
        local at = s:find("%S", from)
        if not at or at >= stop then return end
        if at >= forbidden then invalid() end
        local place, token = lexical.stray(s, at)
        if not token then invalid(place, at) end
        raise(place, root and "junk after document element" or "syntax error")
      end
      local close = s:find("]]>", from, true)
      if close and close + 3 <= stop then forbidden = math.min(forbidden, close + 2) end
      local good = math.min(stop, forbidden)
      local parts = {}
      resolve(s, from, good, 0, mark, nil, parts)
      add(table.concat(parts))
      if good < stop then invalid() end
    end
    local function attributes(e, found)
      local values, tag = P.attr(e, "attrib"), P.attr(e, "tag")
      local function assign(key, value)
        if dtd and dtd.tokens[tag .. " " .. key] then
          value = value:gsub(" +", " "):gsub("^ ", ""):gsub(" $", "")
        end
        P.set(values, key, value)
      end
      for _, item in ipairs(found) do
        local key, value, place, first = table.unpack(item)
        if P.lookup(values, key) then raise(place, "duplicate attribute") end
        assign(key, resolve(s, first, first + #value, 0, nil, "attribute"))
      end
      for _, pair in ipairs(dtd and dtd.defaults[tag] or {}) do
        if not P.has(values, pair[1]) then
          count(DEFAULT_COST)
          assign(pair[1], pair[2])
        end
      end
    end
    local function close(name, at)
      local e = stack[#stack]
      if (e.source_name or P.attr(e, "tag")) ~= name then raise(at, "mismatched tag") end
      settle()
      stack[#stack] = nil
      last = e
      if emit then emit("end", e) end
    end
    local function open(at)
      if root and not stack[1] then
        if not s:find("^<[%a_:\128-\255]", at) then invalid(at < #s and at + 1 or nil, at) end
        fail("junk after document element")
      end
      local stop, name, found, single = lexical.tag(s, at, plain)
      if not stop or stop > forbidden then invalid(not stop and name or nil, at) end
      settle()
      local e = element(name)
      attributes(e, found)
      if stack[1] then H.method(stack[#stack].children, "append", e) else root = e end
      stack[#stack + 1], last = e, nil
      if #stack > MAX_TREE_DEPTH then P.fail("RecursionError", "maximum recursion depth exceeded") end
      if emit then emit("start", e) end
      if single then
        mark(stop)
        close(name)
      end
      return stop
    end
    local function instruction(at)
      local stop, value, declaration = lexical.instruction(s, at, plain)
      if not stop or stop > forbidden then invalid(not stop and value or nil, at) end
      if declaration then
        if at > 1 or state.begun then
          fail(root and not stack[1] and "junk after document element" or "XML or text declaration not at start of entity")
        end
        local bad = lexical.declaration(s, at)
        if bad then raise(bad, "XML declaration not well-formed") end
        state.standalone = value:find("%sstandalone%s*=%s*['\"]yes") ~= nil
      end
      if emit then emit("pi", value) end
      return stop
    end
    local function cdata(at)
      local quiet = not (emit and state.cdata)
      if not quiet then emit("start-cdata", N) end
      mark(at + 9)
      local stop = s:find("]]>", at + 9, true)
      if (stop or #s) >= forbidden then invalid() end
      if not stop then raise(#s + 1, "unclosed CDATA section") end
      add(s:sub(at + 9, stop - 1))
      mark(stop)
      if not quiet then emit("end-cdata", N) end
      return stop + 3
    end
    local function markup(at)
      local second = s:sub(at + 1, at + 1)
      if second == "?" then return instruction(at) end
      if second == "/" then
        if not stack[1] then invalid(at + 1) end
        local stop, name = lexical.end_tag(s, at, plain)
        if not stop or stop > forbidden then invalid(not stop and name or nil, at) end
        close(name, at + 2)
        return stop
      end
      if second ~= "!" then return open(at) end
      if s:find("^%-", at + 2) then
        local stop, value = lexical.comment(s, at)
        if not s:find("^%-", at + 3) then stop, value = nil, at + 3 <= #s and at + 3 or nil end
        if not stop or stop > forbidden then invalid(not stop and value or nil, at) end
        if emit then emit("comment", value) end
        return stop
      end
      if stack[1] then
        local open_cdata, n = "<![CDATA[", 3
        while n <= 9 and s:sub(at + n - 1, at + n - 1) == open_cdata:sub(n, n) do n = n + 1 end
        if n > 9 then return cdata(at) end
        invalid(at + n - 1 <= #s and at + n - 1 or nil, at)
      end
      if s:find("^<!DOCTYPE", at) and not root and not declared then
        dtd = {defaults={}, attributes={}, tokens={}, entities={}, outside={}, open={}, added=0}
        state.dtd, declared = dtd, true
        local stop, ids = doctype(P, s, at, dtd, plain, emit, invalid, raise, function(value, place, kind)
          mark(place - 1)
          return resolve(value, 1, #value + 1, place - 1, nil, kind)
        end)
        if stop > forbidden then invalid() end
        if emit then emit("doctype", ids) end
        return stop
      end
      local place, token = lexical.stray(s, at)
      if not token then invalid(place, at) end
      raise(place, root and "junk after document element" or "syntax error")
    end
    local i = 1
    while i <= #s do
      local j = s:find("<", i, true) or #s + 1
      mark(i)
      if j > i then text(i, j) end
      if j > #s then break end
      mark(j)
      i = markup(j)
    end
    mark(#s + 1)
    state.root, state.last, state.declared, state.begun = root, last, declared, state.begun or #s > 0
    state.pieces, state.read = pieces, (state.read or 0) + #s
    if final == false then return end
    if not root or stack[1] then fail("no element found") end
    return root
  end
  return parse
end
