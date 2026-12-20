-- SPDX-License-Identifier: MIT
-- XML 1.0 text -> a tree, and a tree -> text, for any value model. Our own code. MIT
-- Non-validating, UTF-8. Character references, the five predefined entities and CDATA are decoded. A DOCTYPE without
-- an internal subset, or whose subset has no <!ENTITY, is accepted, never fetched, and kept verbatim; any other is
-- refused (no entity is ever expanded: XXE and "billion laughs" have nothing to work with). An undefined entity is an
-- error. Namespaces stay as written. Linear in the input; nesting over 512 is an error.
-- X.parse(s, B) -> the document. B: elem(name, attrs, kids, line) -> node (attrs: an array of {name, value}, kids: an
--   array of nodes and strings), comment(text), pi(target, data), doc(kids, decl, doctype) -> the document node,
--   bad(m, line, col).
-- X.write(node, A, indent) -> text. A: kind(x) -> "doc" | "elem" | "comment" | "pi" | "text"; name(x), attrs(x) ->
--   array of {name, value}, kids(x) -> array, data(x) (comment, pi, text), target(x), decl(x), doctype(x), fail(m),
--   max (the longest text, optional).
local sub, find, match, byte, concat, char = string.sub, string.find, string.match, string.byte, table.concat, utf8.char
local X = {}
local MAXDEPTH = 512
local ENT = {lt = "<", gt = ">", amp = "&", quot = '"', apos = "'"}

function X.parse(s, B)
  local p, n = 1, #s
  if sub(s, 1, 3) == "\239\187\191" then p = 4 end
  -- line ends are one LF (XML 1.0 §2.11)
  if find(s, "\r", 1, true) then s = s:gsub("\r\n?", "\n") n = #s end
  local function at(q)
    -- line and column of q (only on an error: counting is linear once)
    local line, last = 1, 0
    local k = 1
    while true do local e = find(s, "\n", k, true) if not e or e >= q then break end line = line + 1 last = e k = e + 1 end
    return line, q - last end
  local function bad(m, q) local l, c = at(q or p) B.bad(m, l, c) end
  if not utf8.len(s) then local _, e = utf8.len(s) bad("the text is not UTF-8", e) end
  local function decode(t, q0)
    -- entity and character references in text or an attribute value
    if not find(t, "&", 1, true) then return t end
    local o, k = {}, 1
    while true do
      local a = find(t, "&", k, true)
      if not a then o[#o + 1] = sub(t, k) break end
      o[#o + 1] = sub(t, k, a - 1)
      local e = find(t, ";", a, true)
      local ref = e and sub(t, a + 1, e - 1)
      if not ref or ref == "" or #ref > 40 then bad("a '&' that starts no reference (write &amp;)", q0 + a - 1) end
      if sub(ref, 1, 1) == "#" then
        -- the digits are checked before they are read, so a long reference cannot wrap around
        local hex, dec = match(ref, "^#x0*(%x+)$"), match(ref, "^#0*(%d+)$")
        local cp = hex and #hex <= 6 and tonumber(hex, 16) or dec and #dec <= 7 and tonumber(dec)
        if not cp or cp == 0 or cp > 0x10FFFF or (cp >= 0xD800 and cp < 0xE000) or (cp < 32 and cp ~= 9 and cp ~= 10 and cp ~= 13) or cp == 0xFFFE
            or cp == 0xFFFF then
          bad("a bad character reference &" .. ref .. ";", q0 + a - 1)
        end
        o[#o + 1] = char(cp)
      elseif ENT[ref] then o[#o + 1] = ENT[ref]
      else bad("the entity &" .. ref .. "; is not defined (only &lt; &gt; &amp; &quot; &apos; and character references are; no DTD is read)", q0 + a - 1) end
      k = e + 1 end
    return concat(o) end
  local NAME = "^[%a_:\128-\255][%w_:%.%-\128-\255]*"
  local function name() local a, z = find(s, NAME, p) if not a then return nil end p = z + 1 return sub(s, a, z) end
  local function ws() p = match(s, "^[ \t\n]*()", p) end
  local function comment()
    -- p at "<!--"
    local e = find(s, "-->", p + 4, true) if not e then bad("an unfinished comment") end
    local t = sub(s, p + 4, e - 1) if find(t, "--", 1, true) then bad("'--' inside a comment") end
    p = e + 3 return B.comment(t) end
  local function pi()
    -- p at "<?"
    local q = p p = p + 2
    local t = name() if not t then bad("a processing instruction needs a target") end
    local e = find(s, "?>", p, true) if not e then bad("an unfinished processing instruction", q) end
    local data = sub(s, p, e - 1) data = sub(data, match(data, "^[ \t\n]*()"))
    p = e + 2 return t, data end
  local function control(t, q0) local a = find(t, "[%z\1-\8\11\12\14-\31]") if a then bad("a control character (not allowed in XML)", q0 + a - 1) end end
  local decl, doctype
  local kids = {}
  -- the prolog: declaration, comments, PIs, the DOCTYPE
  if find(s, "^<%?xml[ \t\n]", p) then
    local e = find(s, "?>", p, true)
    if not e then
      bad("an unfinished XML declaration")
    end decl = sub(s, p, e + 1) p = e + 2
  end
  local root
  local depth = 0
  local element
  function element()
    -- p at "<" + name
    local q0 = p
    p = p + 1
    local nm = name()
    depth = depth + 1 if depth > MAXDEPTH then bad("elements nested deeper than " .. MAXDEPTH) end
    local attrs, seen = {}, {}
    while true do
      local w = p ws()
      local c = sub(s, p, p)
      if c == ">" or c == "/" then break end
      if c == "" then bad("an unfinished start tag", q0) end
      if p == w then bad("a blank expected between attributes") end
      local an = name() if not an then bad("an attribute name expected") end
      if seen[an] then bad("the attribute " .. an .. " is given twice") end seen[an] = true
      ws() if sub(s, p, p) ~= "=" then bad("'=' expected after the attribute " .. an) end p = p + 1 ws()
      local qc = sub(s, p, p) if qc ~= '"' and qc ~= "'" then bad("an attribute value is quoted") end
      local e = find(s, qc, p + 1, true) if not e then bad("an unfinished attribute value") end
      local raw = sub(s, p + 1, e - 1)
      if find(raw, "<", 1, true) then bad("'<' in an attribute value (write &lt;)", p + find(raw, "<", 1, true)) end
      control(raw, p + 1)
      local v = decode(raw:gsub("[\t\n]", " "), p + 1)
      attrs[#attrs + 1] = {an, v} p = e + 1 end
    if sub(s, p, p + 1) == "/>" then p = p + 2 depth = depth - 1 return B.elem(nm, attrs, {}) end
    if sub(s, p, p) ~= ">" then bad("'/' in a start tag that is not '/>'") end
    p = p + 1
    local ks = {}
    while true do
      local a, z = find(s, "^[^<]+", p)
      if a then
        local t = sub(s, a, z)
        if find(t, "]]>", 1, true) then
          bad("']]>' in text", a + find(t, "]]>", 1, true) - 1)
        end control(t, a) ks[#ks + 1] = decode(t, a) p = z + 1
      end
      if p > n then bad("the element <" .. nm .. "> is not closed", q0) end
      if sub(s, p, p + 1) == "</" then p = p + 2
        local en = name()
        if en ~= nm then bad("</" .. tostring(en) .. "> closes <" .. nm .. ">") end
        ws() if sub(s, p, p) ~= ">" then bad("'>' expected") end p = p + 1 break
      elseif sub(s, p, p + 3) == "<!--" then ks[#ks + 1] = comment()
      elseif sub(s, p, p + 8) == "<![CDATA[" then local e = find(s, "]]>", p + 9, true) if not e then bad("an unfinished CDATA section") end
        local t = sub(s, p + 9, e - 1) control(t, p + 9) ks[#ks + 1] = t p = e + 3
    elseif sub(s, p, p + 1) == "<?" then
      local t, d = pi()
      if t:lower() == "xml" then
        bad("an XML declaration is only at the start")
      end ks[#ks + 1] = B.pi(t, d)
      elseif sub(s, p, p + 1) == "<!" then bad("a declaration inside an element")
      elseif find(s, NAME, p + 1) then ks[#ks + 1] = element()
      else bad("'<' that starts no tag (write &lt;)") end end
    -- adjacent text (text, a reference, CDATA) is one string
    -- (each run joined once: appending piece by piece copies the run so far each time)
    local o, run = {}, nil
    local function flush() if run then o[#o + 1] = #run == 1 and run[1] or table.concat(run) run = nil end end
    for _, k in ipairs(ks) do if type(k) == "string" then if k ~= "" then run = run or {} run[#run + 1] = k end else flush() o[#o + 1] = k end end
    flush()
    depth = depth - 1
    return B.elem(nm, attrs, o) end
  while true do
    ws()
    if p > n then break end
    if sub(s, p, p + 3) == "<!--" then kids[#kids + 1] = comment()
  elseif sub(s, p, p + 1) == "<?" then
    local t, d = pi()
    if t:lower() == "xml" then
      bad("an XML declaration is only at the start")
    end kids[#kids + 1] = B.pi(t, d)
    elseif sub(s, p, p + 8) == "<!DOCTYPE" then
      if root or doctype then bad("a DOCTYPE is before the root element, once") end
      local q0 = p p = p + 9
      -- to the '>' that ends it: quoted strings and an internal subset [ … ] skipped
      local sub_ = nil
      while true do
        local a = find(s, "[\"'%[>]", p) if not a then bad("an unfinished DOCTYPE", q0) end
        local c = sub(s, a, a)
        if c == ">" then p = a + 1 break end
        if c == "[" then local e = find(s, "]", a, true) if not e then bad("an unfinished DOCTYPE", q0) end sub_ = sub(s, a + 1, e - 1) p = e + 1
        else local e = find(s, c, a + 1, true) if not e then bad("an unfinished DOCTYPE", q0) end p = e + 1 end end
      if sub_ and find(sub_, "<!ENTITY", 1, true) then
        bad("a DOCTYPE that declares entities is refused (no entity is expanded: XXE and entity bombs); remove the internal subset", q0)
      end
      -- an attribute default (<!ATTLIST e a CDATA "x">) would add attributes the reader does not add: refused, not dropped
      if sub_ then
        for decl in sub_:gmatch("<!ATTLIST[^>]*>") do
          if find(decl, "[\"']") then
            bad("a DOCTYPE that declares attribute defaults (<!ATTLIST … \"default\">) is refused: they are not applied; remove the internal subset or write the attributes", q0)
          end
        end
      end
      doctype = sub(s, q0, p - 1)
    elseif sub(s, p, p) == "<" and find(s, NAME, p + 1) then
      if root then bad("a second root element: an XML document has one") end
      root = element() kids[#kids + 1] = root
    else bad(root and "text after the root element" or "a root element expected") end end
  if not root then bad("no root element") end
  return B.doc(kids, decl, doctype) end

-- writing ----------------------------------------------------------------------------------------
local TESC = {["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;"}
local AESC = {["<"] = "&lt;", ["&"] = "&amp;", ['"'] = "&quot;", ["\n"] = "&#10;", ["\t"] = "&#9;", ["\r"] = "&#13;"}
local function text(t) return (t:gsub("[<>&]", TESC):gsub("\r", "&#13;")) end
local function attr(t) return (t:gsub('[<&"\n\t\r]', AESC)) end
X.esctext, X.escattr = text, attr
function X.write(node, A, indent)
  -- the size is kept as the parts are made, so a text longer than A.max fails before it is built
  local size, max = 0, A.max
  local o = {}
  local function put(s) size = size + #s if max and size > max then A.fail("the result would be longer than " .. max .. " bytes") end o[#o + 1] = s end
  local NAMEOK = "^[%a_:\128-\255][%w_:%.%-\128-\255]*$"
  local function checked(t)
    local _, at = utf8.len(t)
    if at then A.fail("the text is not UTF-8 (byte " .. at .. "), convert it to UTF-8 first") end
    return t end
  local function content(t)
    if find(t, "[%z\1-\8\11\12\14-\31]") then A.fail("text with a control character cannot be XML") end
    return checked(t) end
  local function w(x, pre, depth, preserve)
    if depth > MAXDEPTH then A.fail("the XML is nested deeper than " .. MAXDEPTH) end
    local k = A.kind(x)
    if k == "text" then put(text(content(A.data(x)))) return end
    if k == "comment" then
      local t = checked(A.data(x))
      if find(t, "--", 1, true) or sub(t, -1) == "-" then
        A.fail("a comment cannot hold '--' or end with '-'")
      end put("<!--" .. t .. "-->")
      return
    end
    if k == "pi" then
      local t, d = checked(A.target(x)), checked(A.data(x))
      if find(d, "?>", 1, true) then
        A.fail("a processing instruction cannot hold '?>'")
      end put("<?" .. t .. (d ~= "" and " " .. d or "") .. "?>")
      return
    end
    local nm = checked(A.name(x))
    if not find(nm, NAMEOK) then A.fail("'" .. nm .. "' is not an XML name") end
    put("<" .. nm)
    for _, a in ipairs(A.attrs(x)) do
      if not find(checked(a[1]), NAMEOK) then A.fail("'" .. a[1] .. "' is not an XML attribute name") end
      if a[1] == "xml:space" then
        if a[2] == "preserve" then preserve = true elseif a[2] == "default" then preserve = false end end
      put(" " .. a[1] .. '="' .. attr(content(a[2])) .. '"') end
    local kids = A.kids(x)
    if #kids == 0 then put("/>") return end
    put(">")
    -- Only replace formatting around child elements. A leaf's whitespace is its value.
    local layout = false
    if indent and not preserve then
      for _, c in ipairs(kids) do
        local kind = A.kind(c)
        if kind == "elem" then layout = true
        elseif kind == "text" and find(A.data(c), "[^ \t\r\n]") then layout = false break end end end
    if layout then
      local inner = pre .. string.rep(" ", indent)
      for _, c in ipairs(kids) do if A.kind(c) ~= "text" then put("\n" .. inner) w(c, inner, depth + 1, preserve) end end
      put("\n" .. pre)
    else for _, c in ipairs(kids) do w(c, pre, depth + 1, preserve) end end
    put("</" .. nm .. ">") end
  if A.kind(node) == "doc" then
    local decl, dt = A.decl(node), A.doctype(node)
    if decl then put(decl) put("\n") end
    local first = true
    for _, c in ipairs(A.kids(node)) do
      if A.kind(c) ~= "text" then
        if A.kind(c) == "elem" and dt then put(dt) put("\n") dt = nil end
        w(c, "", 0) put("\n") first = false end end
  else w(node, "", 0) end
  return concat(o) end

return setmetatable(X, {__call = function() return X end})
