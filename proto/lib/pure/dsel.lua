-- SPDX-License-Identifier: MIT
-- the sel query language (spec/16 §7.2, §7.3): query values and their operations findAll, get, getOrNull, set,
-- update, delete, on dsh values (maps, lists, scalars) and XmlNodes. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("dsel")). The text is parsed by lib/pure/selq.lua (the compiler
-- checks sel { } blocks with it too); a query compiles once per text and binds its holes per use.
-- A match is a place: {p = parent, k = key or index (1-based for lists), v = value}, or {x = node, text = true} for
-- .text(), or {v = doc} for the document itself. Steps map places to places in document order, linear in the nodes visited.
local concat, mtype = table.concat, math.type
return function(M)
  local fail, LIST, MAP, D = M.fail, M.LIST, M.MAP, M.D
  local SQ = M.ext("selq")
  local DOC = M.ext("ddoc")
  local isxml, xtext = DOC.isxml, DOC.xtext
  local function newlist() return setmetatable({n = 0}, LIST) end
  local function push(l, v) l.n = l.n + 1 l[l.n] = v end
  local function islist(x) return getmetatable(x) == LIST end
  local function ismap(x) return getmetatable(x) == MAP end
  local function mput(m, k, v) if not m.i[k] then local n = #m.k + 1 m.k[n] = k m.i[k] = n end m.v[k] = v end
  local function iselem(x) return isxml(x) and x.name:sub(1, 1) ~= "#" end
  local function iscontainer(x) return isxml(x) end

  -- query values ----------------------------------------------------------------------------------
  local QV = {__name = "Query"}
  local CACHE = setmetatable({}, {__mode = "v"})
  local function compile(text)
    local q = CACHE[text]
    if q then return q end
    local ok, r = pcall(SQ.parse, text)
    if not ok then
      if type(r) == "table" and r.m then
        M.pfail("sel", "sel: " .. r.m .. " (at offset " .. (r.pos - 1) .. " of " .. text:gsub("%z(%d+)", "%1") .. ")")
      end error(r, 0)
    end
    CACHE[text] = r return r end
  -- (trimmed with two scans: "^%s*(.-)%s*$" retries the end at every space of a long inner run)
  local function shown(q)
    local t = q.text:gsub("%${%z(%d+)}", "${…}")
    local a = t:find("%S")
    if not a then
      return ""
    end
    return t:sub(a, (t:find("%S%s*$")))
  end
  local function new(text, holes) return setmetatable({q = compile(text), h = holes or {}}, QV) end
  -- a query argument: a Query, or a string literal (the compiler checks it); text from elsewhere is s.toQuery()
  local function query(x, what)
    if getmetatable(x) == QV then return x end
    if type(x) == "string" then return new(x) end
    fail((what or "sel") .. ": a query is sel { … } or a string, not " .. M.kind(x)) end

  -- evaluation ------------------------------------------------------------------------------------
  local function holeval(Q, n) return Q.h[n] end
  local function keyof(Q, st)
    if st.hole then
      local k = holeval(Q, st.hole)
      if type(k) ~= "string" then
        fail("sel " .. shown(Q.q) .. ": the hole after '.' is a key, a String, not " .. M.kind(k) .. (M.isint(k) and "; for an index write [${…}]" or ""))
      end
      return k
    end
    return st.key
  end
  local function children(x)
    local o = {} local c = x.children
    for i = 1, c.n do if iselem(c[i]) then o[#o + 1] = {p = c, k = i, v = c[i]} end end return o end
  -- R: the state of one run: seq, the pre-order count of the .. walk; first, the first step that matched nothing
  -- (for get()'s message)
  local function miss(R, si, pl, k) if not R.first or R.first.si > si then R.first = {si = si, pl = pl, k = k} end end
  -- the places a step gives for one place, as groups (an XML name step's group under each parent)
  local function step(Q, st, pl, out, si, R)
    local v = pl.v
    if st.k == "key" then local k = keyof(Q, st)
      if ismap(v) then if v.i[k] ~= nil then out[#out + 1] = {{p = v, k = k, v = v.v[k]}} else miss(R, si, pl, k) end
      elseif isxml(v) then local g = {} local c = v.children
        for i = 1, c.n do local x = c[i] if iselem(x) and x.name == k then g[#g + 1] = {p = c, k = i, v = x} end end
        if #g > 0 then g.xml = true out[#out + 1] = g else miss(R, si, pl, k) end
      else miss(R, si, pl, k) end
    elseif st.k == "all" then
      if ismap(v) then local g = {grp = true} for _, k in ipairs(v.k) do g[#g + 1] = {p = v, k = k, v = v.v[k]} end out[#out + 1] = g
      elseif islist(v) then local g = {grp = true} for i = 1, v.n do g[#g + 1] = {p = v, k = i, v = v[i]} end out[#out + 1] = g
      elseif isxml(v) then local g = children(v) g.xml = true out[#out + 1] = g
      elseif getmetatable(v) == M.RANGE then fail("sel: .* on a range; make it a list first: r.toList()") end
    elseif st.k == "desc" then
      local k = not st.all and keyof(Q, st)
      -- ..*: one group of every node, pre-order, the start node included
      local all = st.all and {grp = true}
      -- each place visited gets its pre-order number (seq), so run() can put the matches in document order
      local function walk(p, depth)
        if depth > 10000 then fail("sel: the value is nested too deep for ..") end
        local x = p.v
        R.seq = R.seq + 1 p.seq = R.seq
        if all then all[#all + 1] = p end
        if ismap(x) then
          local cs = {} for j, kk in ipairs(x.k) do cs[j] = {p = x, k = kk, v = x.v[kk]} end
          if k and x.i[k] ~= nil then out[#out + 1] = {cs[x.i[k]]} end
          for _, c in ipairs(cs) do walk(c, depth + 1) end
        elseif islist(x) then for i = 1, x.n do walk({p = x, k = i, v = x[i]}, depth + 1) end
        elseif isxml(x) then
          local c, cs = x.children, {}
          for i = 1, c.n do if iselem(c[i]) then cs[#cs + 1] = {p = c, k = i, v = c[i]} end end
          if k then local g = {} for _, y in ipairs(cs) do if y.v.name == k then g[#g + 1] = y end end
            if #g > 0 then g.xml = true out[#out + 1] = g end end
          for _, y in ipairs(cs) do walk(y, depth + 1) end end end
      walk(pl, 0)
      if all then out[#out + 1] = all end
    elseif st.k == "attr" then
      if iselem(v) then
        if st.all then local g = {} for _, k in ipairs(v.attrs.k) do g[#g + 1] = {p = v.attrs, k = k, v = v.attrs.v[k], attr = true} end out[#out + 1] = g
      elseif v.attrs.i[st.name] ~= nil then
        out[#out + 1] = {{p = v.attrs, k = st.name, v = v.attrs.v[st.name], attr = true}}
      else
        miss(R, si, pl, "@" .. st.name)
      end
      elseif v ~= nil and not ismap(v) and not islist(v) and not isxml(v) then
    elseif not isxml(v) then
      fail("sel " .. shown(Q.q) .. ": .@" .. (st.name or "*") .. " is an XML attribute, and the value is " .. M.kind(v) .. "; a key is ." .. (st.name or "*"))
    end
    elseif st.k == "text" then
      if not isxml(v) then
        fail("sel " .. shown(Q.q) .. ": .text() is the text of an XML element, and the value is " .. M.kind(v)
            .. "; a value's own path has no .text() (write .name, not .name.text())")
      end
      out[#out + 1] = {{x = v, text = true, v = xtext(v)}}
    end end
  local function cmpval(Q, o, it)
    -- an operand -> found (Boolean), value
    if o.t == "lit" then if o.null then return true, nil end return true, o.v end
    if o.t == "num" then local n, why = M.jnum(o.s) if n == nil then fail("sel " .. shown(Q.q) .. ": " .. why:match("^[^;]*")) end return true, n end
    if o.t == "hole" then return true, holeval(Q, o.n) end
    local x = it
    for _, st in ipairs(o.p) do
      if st.k == "key" then local k = keyof(Q, st)
        if ismap(x) then if x.i[k] == nil then return false end x = x.v[k]
        elseif isxml(x) then local f, nf = nil, 0
          for i = 1, x.children.n do local c = x.children[i] if iselem(c) and c.name == k then nf = nf + 1 if not f then f = c end end end
          if nf == 0 then return false end
          if nf > 1 then
            fail("sel " .. shown(Q.q) .. ": it." .. k .. " matches " .. nf .. " elements, and a filter operand is one value; write it." .. k
                .. "[0] for the first")
          end
          x = f
        else return false end
      elseif st.k == "attr" then if not iselem(x) or x.attrs.i[st.name] == nil then return false end x = x.attrs.v[st.name]
    elseif st.k == "text" then
      if not isxml(x) then
        fail("sel " .. shown(Q.q) .. ": .text() in a filter is the text of an XML element, and the value is " .. M.kind(x))
      end x = xtext(x)
      elseif st.k == "sub" then
        local i = st.i
        if st.t == "hole" then
          i = holeval(Q, st.n)
          if type(i) == "string" then
            if not ismap(x) then
              return false
            end
            if x.i[i] == nil then
              return false
            end x = x.v[i]
            goto next
          end
          if not M.isint(i) then fail("sel: a hole in [ ] is a String (a key) or an Int (an index), not " .. M.kind(i)) end end
        if islist(x) then local j = i < 0 and x.n + i + 1 or i + 1 if j < 1 or j > x.n then return false end x = x[j]
        elseif isxml(x) and x.name ~= "#document" then
          -- it.dep[0]: under the element; the group of the step before (it.x[0] reads x's first)
          return false
        else return false end end
      ::next:: end
    return true, x end
  -- it.x[0] on XML: the first of a group; read operands with groups for the XML case
  local function xmlsingle(Q, o, it)
    local x = it
    local i = 1
    local steps = o.p
    while i <= #steps do local st = steps[i]
      if st.k == "key" and isxml(x) then local k = keyof(Q, st) local nx = steps[i + 1]
        local g = {} for j = 1, x.children.n do local c = x.children[j] if iselem(c) and c.name == k then g[#g + 1] = c end end
        if nx and nx.k == "sub" and (nx.t == "idx" or (nx.t == "hole" and M.isint(holeval(Q, nx.n)))) then
          local n = nx.t == "idx" and nx.i or holeval(Q, nx.n)
          local j = n < 0 and #g + n + 1 or n + 1 if j < 1 or j > #g then return false end x = g[j] i = i + 2
        else
          if #g == 0 then return false end
          if #g > 1 then
            fail("sel " .. shown(Q.q) .. ": it." .. k .. " matches " .. #g .. " elements, and a filter operand is one value; write it." .. k
                .. "[0] for the first")
          end
          x = g[1] i = i + 1 end
      else local rest = {} for j = i, #steps do rest[#rest + 1] = steps[j] end return cmpval(Q, {t = "path", p = rest}, x) end end
    return true, x end
  local function operand(Q, o, it) if o.t == "path" and isxml(it) then return xmlsingle(Q, o, it) end return cmpval(Q, o, it) end
  local function test(Q, c, it)
    if c.t == "or" then return test(Q, c.a, it) or test(Q, c.b, it) end
    if c.t == "and" then return test(Q, c.a, it) and test(Q, c.b, it) end
    if c.t == "not" then return not test(Q, c.x, it) end
    if c.t == "exists" then return (operand(Q, {t = "path", p = c.p}, it)) end
    if c.t == "match" then local ok, v = operand(Q, {t = "path", p = c.p}, it) if not ok then return false end
      local rx = holeval(Q, c.n)
      if type(rx) == "string" then fail("sel: =~ takes a regex, not a string; write ${re { … }} (a string would be read as a pattern quietly)") end
      if type(v) ~= "string" then if v == nil then return false end fail("sel: =~ tests text, and the value is " .. M.kind(v)) end
      return D.m(rx, "containsMatchIn", v) end
    local okl, l = operand(Q, c.l, it)
    local okr, r = operand(Q, c.r, it)
    if not okl or not okr then return false end
    if isxml(l) or isxml(r) then fail("sel " .. shown(Q.q) .. ": a comparison with an XML element; compare its text: it.name.text() == …") end
    local op = c.op
    -- XML text (an attribute or .text()) against a number is read as a number, as XPath does; against a
    -- string literal that looks like a number, an order would compare text ("10.0" < "2"): refused, naming the number form
    local xl, xr = isxml(it) and c.l.t == "path" and type(l) == "string", isxml(it) and c.r.t == "path" and type(r) == "string"
    if xl ~= xr then
      local tx, other = xl and l or r, xl and r or l
      local lit = xl and c.r or c.l
      -- (dialectsh's number grammar, read once: a pattern with three digit runs took cubic time on a long attribute)
      local isn = M.numshape(tx) and tonumber(tx) ~= nil
      if M.isnum(other) then
        if not isn then
          if op == "==" then return false elseif op == "!=" then return true end
          fail("sel " .. shown(Q.q) .. ": '" .. op .. "' with a number, and the XML text is '" .. tx:sub(1, 40)
              .. "', not a number; filter in dialectsh script for other tests: .findAll(doc).filter { … }")
        end
        -- past dsh's integers or a Double's range: refused, not read as null
        local n, why = M.jnum((tx:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^%+", "")))
        if n == nil then
          fail("sel " .. shown(Q.q) .. ": the XML text '" .. tx:sub(1, 40) .. "' is read as a number, and " .. why:match("^[^;]*")
              .. "; filter in dialectsh script for other tests: .findAll(doc).filter { … }")
        end
        if xl then l = n else r = n end
      elseif type(other) == "string" and lit.t == "lit" and op ~= "==" and op ~= "!=" and isn and M.numshape(other) and tonumber(other) ~= nil then
        fail("sel " .. shown(Q.q) .. ": '" .. op .. "' between XML text and the string \"" .. other
            .. "\" compares text (\"10.0\" < \"2\"); compare with a number: write " .. other .. " without quotes")
      end
    end
    if op == "==" then return D.eq(l, r, "'==' in sel") end
    if op == "!=" then return not D.eq(l, r, "'!=' in sel") end
    if l == nil or r == nil then return false end
    return D.cmp(op, l, r) end
  -- [sub] on one group: within an XML group, or on each place's value
  local function select_(Q, st, g, out)
    local function pick(list, n, mk)
      -- list of places or a dsh list; n its size; mk(i) -> place
      if st.t == "idx" or (st.t == "hole" and M.isint(holeval(Q, st.n))) then
        local i = st.t == "idx" and st.i or holeval(Q, st.n)
        local j = i < 0 and n + i + 1 or i + 1
        if j >= 1 and j <= n then out[#out + 1] = {mk(j)} end
      elseif st.t == "every" then local o = {} for j = 1, n do o[#o + 1] = mk(j) end out[#out + 1] = o
      elseif st.t == "slice" then
        -- RFC 9535 §2.3.4: normalized bounds, step may be negative
        local s = st.s local a, b = st.a, st.b
        local function norm(x) return x >= 0 and x or n + x end
        local lo, hi
        if s > 0 then a = a and norm(a) or 0 b = b and norm(b) or n lo = math.min(math.max(a, 0), n) hi = math.min(math.max(b, 0), n)
          local o = {} local j = lo while j < hi do o[#o + 1] = mk(j + 1) j = j + s end out[#out + 1] = o
        else a = a and norm(a) or n - 1 b = b and norm(b) or -n - 1 hi = math.min(math.max(a, -1), n - 1) lo = math.min(math.max(b, -1), n - 1)
          local o = {} local j = hi while lo < j do o[#o + 1] = mk(j + 1) j = j + s end out[#out + 1] = o end
      elseif st.t == "filter" then local o = {} for j = 1, n do local p = mk(j) if test(Q, st.c, p.v) then o[#o + 1] = p end end out[#out + 1] = o
      else return false end
      return true end
    if g.xml then
      if st.t == "str" or (st.t == "hole" and type(holeval(Q, st.n)) == "string") then
        fail("sel " .. shown(Q.q) .. ": [\"key\"] after XML elements; a child is .name, an attribute .@name")
      end
      pick(g, #g, function(j) return g[j] end) return end
    -- the values of .* and ..*: an index, slice, [] or filter selects among them; a key applies to each
    if g.grp and not (st.t == "str" or (st.t == "hole" and type(holeval(Q, st.n)) == "string")) then
      if st.t == "hole" and not M.isint(holeval(Q, st.n)) then
        fail("sel: a hole in [ ] is a String (a key) or an Int (an index), not " .. M.kind(holeval(Q, st.n)))
      end
      pick(g, #g, function(j) return g[j] end) return end
    for _, pl in ipairs(g) do local v = pl.v
      if islist(v) then
        if st.t == "str" or (st.t == "hole" and type(holeval(Q, st.n)) == "string") then
      elseif not pick(v, v.n, function(j)
        return {p = v, k = j, v = v[j]}
      end) then
        fail("sel: a hole in [ ] is a String (a key) or an Int (an index), not " .. M.kind(holeval(Q, st.n)))
      end
      elseif ismap(v) then
        local k = st.t == "str" and st.s or st.t == "hole" and holeval(Q, st.n)
        if type(k) == "string" then if v.i[k] ~= nil then out[#out + 1] = {{p = v, k = k, v = v.v[k]}} end
      else
        fail("sel " .. shown(Q.q) .. ": " .. (st.t == "filter" and "a filter [? ]" or st.t == "every" and "[]" or st.t == "slice" and "a slice"
            or "an index") .. " on a map; its values are .*" .. (st.t == "filter" and ", so .*[? …] filters them" or ""))
      end
      elseif isxml(v) and st.t ~= "str" then
        -- a single element (from .*, ..*, an index): [ ] selects among its child elements
        local c = children(v) pick(c, #c, function(j) return c[j] end)
      end end end
  local function run(Q, doc)
    local groups = {{{v = doc}}}
    local R = {seq = 0}
    local indesc = false
    for si, st in ipairs(Q.q) do
      local out = {}
      if st.k == "sub" then for _, g in ipairs(groups) do select_(Q, st, g, out) end
      else for _, g in ipairs(groups) do for _, pl in ipairs(g) do step(Q, st, pl, out, si, R) end end end
      groups = out
      if #groups == 0 then break end
      -- after .. (and the [ ] that follow it): the matches in document order, as one group
      if st.k == "desc" then indesc = true end
      local nx = Q.q[si + 1]
      if indesc and not (nx and nx.k == "sub") then indesc = false
        local all = {} for _, g in ipairs(groups) do for _, pl in ipairs(g) do all[#all + 1] = pl end end
        local ok = true for _, pl in ipairs(all) do if not pl.seq then ok = false break end end
        if ok then table.sort(all, function(a, b) return a.seq < b.seq end) groups = {all} end end end
    local o = {}
    for _, g in ipairs(groups) do for _, pl in ipairs(g) do o[#o + 1] = pl end end
    return o, R.first end
  -- the text of the path up to step si, for messages
  local function prefix(Q, si)
    local o = {}
    for i = 1, si - 1 do local st = Q.q[i]
      if st.k == "key" then o[#o + 1] = "." .. (st.hole and "${…}" or st.key) elseif st.k == "all" then o[#o + 1] = ".*"
    elseif st.k == "desc" then
      o[#o + 1] = ".." .. (st.all and "*" or st.hole and "${…}" or st.key)
    elseif st.k == "attr" then
      o[#o + 1] = ".@" .. (st.name or "*")
      elseif st.k == "text" then o[#o + 1] = ".text()" else o[#o + 1] = "[…]" end end
    return #o == 0 and "the top" or concat(o) end
  local function nomatch(Q, first)
    local q = shown(Q.q)
    if not first then return q .. ": no match" end
    local v, k = first.pl.v, first.k
    local where = prefix(Q, first.si)
    if ismap(v) then local ks = {} for i, x in ipairs(v.k) do if i > 20 then ks[#ks + 1] = "…" break end ks[i] = M.str(x) end
      return q .. ": no key '" .. k .. "' at " .. where .. "; keys: " .. (#ks == 0 and "(none)" or concat(ks, ", ")) end
    if isxml(v) then
      local seen, ks = {}, {}
      for i = 1, v.children.n do
        local c = v.children[i]
        if iselem(c) and not seen[c.name] then
          seen[c.name] = true ks[#ks + 1] = c.name
        end
      end
      if k:sub(1, 1) == "@" then ks = {} for _, a in ipairs(v.attrs.k) do ks[#ks + 1] = "@" .. a end end
      return q .. ": no " .. (k:sub(1, 1) == "@" and "attribute " or "element ") .. k .. " at " .. where .. "; "
          .. (#ks == 0 and "it has none" or "it has " .. concat(ks, ", "))
    end
    return q .. ": no key '" .. k .. "' at " .. where .. ", which is " .. M.kind(v) end

  local QM = {}
  function QM.findAll(Q, doc) local ps = run(Q, doc) local o = newlist() for _, p in ipairs(ps) do push(o, p.v) end return o end
  function QM.get(Q, doc) local ps, first = run(Q, doc)
    if #ps == 0 then fail(nomatch(Q, first)) end
    if #ps > 1 then fail(shown(Q.q) .. ": " .. #ps .. " matches, and get() takes exactly one; findAll() gives them all") end
    return ps[1].v end
  function QM.getOrNull(Q, doc) local ps = run(Q, doc)
    if #ps > 1 then fail(shown(Q.q) .. ": " .. #ps .. " matches, and getOrNull() takes at most one; findAll() gives them all") end
    return ps[1] and ps[1].v end
  -- Check every parent before changing the first match or calling an update lambda.
  local function writable(parent)
    if parent.ro then fail(M.ROMSG) end
    if parent.cls then fail("sel: a query cannot change a data class field. Use copy()") end end
  local function checkplaces(ps)
    for _, p in ipairs(ps) do if p.p then writable(p.p) end end end
  -- writing a place
  local function setplace(Q, p, v)
    if p.text then
      local c = newlist()
      if v ~= nil then
        if type(v) ~= "string" then
          fail("sel: .text() is set to text, not " .. M.kind(v))
        end push(c, v)
      end p.x.children = c
      return
    end
    if p.p == nil then fail("sel: the query names the document itself; set its parts") end
    if ismap(p.p) then
      mput(p.p, p.k, v)
    else
      local old = p.p[p.k]
      if iselem(old) and not isxml(v) then
        -- an element set to text: its children become that text
        if v ~= nil and type(v) ~= "string" then
          if M.isnum(v) or type(v) == "boolean" then
            v = M.shown(v)
          else
            fail("sel: an XML element is set to text or an XmlNode, not " .. M.kind(v))
          end
        end
        local c = newlist() if v ~= nil then push(c, v) end old.children = c return end
      p.p[p.k] = v end end
  local function attrok(p, v) if p.attr and type(v) ~= "string" then
      if M.isnum(v) or type(v) == "boolean" then return M.shown(v) end fail("sel: an XML attribute is text, not " .. M.kind(v)) end return v end
  -- a plain key path that matched nothing: create the last key (or every key, with create = true)
  local function plain(Q)
    for _, st in ipairs(Q.q) do
      if st.k ~= "key" and not (st.k == "sub" and (st.t == "str" or (st.t == "hole" and type(holeval(Q, st.n)) == "string"))) then
        return false
      end
    end
    return true
  end
  local function create(Q, doc, v, all)
    local cur = doc
    for i, st in ipairs(Q.q) do local k = st.k == "key" and keyof(Q, st) or st.t == "str" and st.s or holeval(Q, st.n)
      if not ismap(cur) then fail(shown(Q.q) .. ": cannot create '" .. k .. "' at " .. prefix(Q, i) .. ", which is " .. M.kind(cur)) end
      if i == #Q.q then writable(cur) mput(cur, k, v) return 1 end
      if cur.i[k] == nil then
        if not all then fail(shown(Q.q) .. ": no key '" .. k .. "' at " .. prefix(Q, i) .. "; set(…, create = true) makes the maps on the way") end
        writable(cur)
        local m = setmetatable({k = {}, v = {}, i = {}}, MAP) m.data = cur.data mput(cur, k, m) end
      cur = cur.v[k] end end
  function QM.set(Q, doc, ...)
    local n, v, o = select("#", ...), ...
    if n == 0 or getmetatable(v) == M.NBOX then fail("set(doc, value) needs a value. For null write set(doc, null)") end
    if n > 2 or (o ~= nil and getmetatable(o) ~= M.NBOX) then fail("set(doc, value, create = …): the options are named") end
    local all = o and o.create
    if all ~= nil and type(all) ~= "boolean" then fail("set: create is true or false") end
    local ps, first = run(Q, doc)
    -- .@name: set on every element the path before it matches, added where it lacks it
    local last = Q.q[#Q.q]
    if last.k == "attr" and last.name and #Q.q > 1 then
      local pre = setmetatable({q = {table.unpack(Q.q, 1, #Q.q - 1)}, h = Q.h}, QV) pre.q.text = Q.q.text
      local attrs, seen = {}, {}
      for _, p in ipairs(run(pre, doc)) do if iselem(p.v) and not seen[p.v] then
        seen[p.v] = true attrs[#attrs + 1] = {p = p.v.attrs, k = last.name, attr = true} end end
      ps = attrs end
    if #ps == 0 then if plain(Q) then return create(Q, doc, v, all) end
      -- create = true makes maps along keys only; a single path that matches nothing is an error, as for get()
      if all then
        fail(shown(Q.q) .. ": set(…, create = true) makes maps along a path of keys (.a.b), and this path has an index, [], .., * or a filter; "
            .. nomatch(Q, first))
      end
      if SQ.singular(Q.q) then fail(nomatch(Q, first) .. "; set() changes what a single path names") end
      return 0 end
    checkplaces(ps)
    for _, p in ipairs(ps) do setplace(Q, p, attrok(p, v)) end
    return #ps end
  function QM.update(Q, doc, f, ...)
    if type(f) ~= "function" or select("#", ...) > 0 then fail("update(doc) { old -> new } takes a lambda") end
    local ps, first = run(Q, doc)
    if #ps == 0 and SQ.singular(Q.q) then fail(nomatch(Q, first) .. "; update() changes what a single path names") end
    checkplaces(ps)
    for _, p in ipairs(ps) do setplace(Q, p, attrok(p, f(p.v))) end
    return #ps end
  function QM.delete(Q, doc)
    local ps = run(Q, doc)
    checkplaces(ps)
    -- lists lose their elements from the back, so the other places keep their indexes
    local bylist, nl = {}, {}
    -- a place matched twice (.a and [0] naming one) is deleted and counted once
    local n, seen = 0, {}
    for _, p in ipairs(ps) do
      local par = p.text and p.x or p.p local s = par ~= nil and seen[par]
      if par ~= nil and not s then s = {} seen[par] = s end
      if s and not s[p.text and true or p.k] then s[p.text and true or p.k] = true n = n + 1 end
      if p.text then p.x.children = newlist()
      elseif p.p == nil then fail("sel: the query names the document itself, which cannot be deleted")
      elseif ismap(p.p) then M.mdel(p.p, p.k)
      else local l = bylist[p.p] if not l then l = {} bylist[p.p] = l nl[#nl + 1] = p.p end l[#l + 1] = p.k end end
    for _, lst in ipairs(nl) do local ks = bylist[lst] table.sort(ks)
      local o, j, w = {}, 1, 0
      for i = 1, lst.n do if ks[j] == i then j = j + 1 while ks[j] == i do j = j + 1 end else w = w + 1 o[w] = lst[i] end end
      for i = 1, lst.n do lst[i] = o[i] end M.removed(lst) lst.n = w end
    return n end
  -- the names a reader tries first (the compiler gives the same hints: lib/fe_dsh.lua OTHERNAME.query)
  local QHINT = {find = "getOrNull(doc) for one match, findAll(doc) for all", first = "findAll(doc).firstOrNull() (or get(doc) for exactly one)",
    firstOrNull = "getOrNull(doc)", findall = "findAll(doc)", exists = "getOrNull(doc) != null", all = "findAll(doc)", select = "findAll(doc)",
        remove = "delete(doc)", put = "set(doc, v)"}
  M.register(QV, {name = "Query", m = QM, arity = {findAll = 1, get = 1, getOrNull = 1, delete = 1},
    opts = {set = {"create"}},
    str = function(Q) return "sel { " .. shown(Q.q) .. " }" end,
    eq = function(a, b) if getmetatable(b) ~= QV or a.q ~= b.q then return false end
      for k, x in pairs(a.h) do if not M.eqv(x, b.h[k]) then return false end end
      for k, x in pairs(b.h) do if a.h[k] == nil and x ~= nil then return false end end return true end,
    hint = function(n)
      local h = QHINT[n]
      if h then
        return "; dialectsh script says " .. h
      end
      return (n == "query") and "; a query's methods are findAll, get, getOrNull, set, update and delete" or ""
    end,
    json = "; a query is not data: q.toString() gives its text"})
  return {new = new, query = query, compile = compile, QV = QV} end
