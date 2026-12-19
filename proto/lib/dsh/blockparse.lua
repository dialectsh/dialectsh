-- SPDX-License-Identifier: MIT
-- Block arguments, fences and chain options for lib/fe_dsh.lua. I holds the shared locals.
return function(I)
  local C, concat, fail, fencehints, find, hole = I.C, I.concat, I.fail, I.fencehints, I.find, I.hole
  local lineof, match, opts, span, src, sub = I.lineof, I.match, I.opts, I.span, I.src, I.sub
  local function named(a, L, n)
    -- named values: sh(dir = out) { rm -rf -- "$dir" } gives sh the variable dir;
    -- awk(f, min = 3) { $2 > min } is awk(f, [min: 3]). Other blocks take their arguments in order
    if a and a.named then
      if not L.named then
        fail(a.named[1].at, "D8", "a block takes its arguments in order, not by name" .. (n == "run"
          and "; a value in run { } is written $x or ${e} in the block" or ""))
      end
      if L.named.check then
        for _, x in ipairs(a.named) do
          local why = L.named.check(x.n)
          if why then
            fail(x.at, "D8", why)
          end
        end
      end
      if L.named.map then
        local items = {}
        for _, x in ipairs(a.named) do
          items[#items + 1] = {k = "key", s = x.n, l = lineof(x.at)}
          items[#items + 1] = x.e
        end
        a[#a + 1] = {k = "map", l = lineof(a.named[1].at), items = items, at = a.named[1].at}
        a.named = nil
      end
    end
  end
  local function read(T, a, L, n, b)
    if a then
      b.args = {}
      for i, x in ipairs(a) do
        b.args[i] = hole(x)
      end
    end
    if a and a.named then
      b.named = {}
      for i, x in ipairs(a.named) do
        b.named[i] = {n = x.n, at = x.at, f = hole(x.e)}
      end
    end
    if span then
      span("block", b.open, b.open, n)
    end  -- the editor finds the block around the cursor by these two
    local node, e
    if not L.fence and sub(src, T.a + 1, T.a + 1) == "{" then  -- re {{ \d{2} }} would be the text { \d{2} }
      fail(T.a, "D1", n .. " has no {{ }} fence (sh, awk and make have one), so the inner braces would be part of the \z
        text; for text that starts with '{' put a blank first: " .. n .. " { {…} }")
    end
    if L.fence and sub(src, T.a + 1, T.a + 1) == "{" then  -- name {{ raw text }}: nothing inside is scanned
      -- counted: {{{ … }}} ends at the first run of as many braces, so the text may hold fewer
      local k = #match(src, "^{+", T.a)
      local open, close = string.rep("{", k), string.rep("}", k)
      local z = find(src, close, T.a + k, true)
      if not z then
        fail(T.a, "D1", "unfinished " .. n .. " " .. open .. " … " .. close, true)
      end
      local rest = match(src, "^[^\n]*", z + k)
      if find(rest, close, 1, true) then
        fencehints[#fencehints + 1] = {z = z, line = lineof(z), m = "the " .. n .. " " .. open .. " … " .. close
          .. " ended here, at the first " .. close .. ", and another follows on this line; the text holds " .. close
          .. ": write " .. open .. "{ … " .. close .. "} (one brace more than the text has in a row)"}
      end
      b.fence = {a = T.a + k, z = z - 1, e = z + k}
      node, e = L.parse(C, b)
      e = z + k
    else
      node, e = L.parse(C, b)
    end
    -- --check: the block's own text is checked by the runtime (spec/10 "Checking a script"; L.verify says what to check)
    if opts.check and L.verify then
      local v = L.verify(b, node)
      if v then
        local bl = opts.check.blocks or {}
        opts.check.blocks = bl
        bl[#bl + 1] = v
      end
    end
    return node, e
  end
  local function options(ca, L, m)
    -- a chain method with options (sql { }.toTable(types = …)): L.chainopts[m] lists them
    if ca.named then
      local acc = L.chainopts and L.chainopts[m]
      if not acc then
        fail(ca.named[1].at, "D8", "'." .. m .. "' takes its arguments in order, not by name")
      end
      for _, x in ipairs(ca.named) do
        local ok = false
        for _, k in ipairs(acc) do
          if k == x.n then
            ok = true
          end
        end
        if not ok then
          fail(x.at, "D8", m .. " has no option '" .. x.n .. "'; its options are " .. concat(acc, ", "))
        end
      end
    end
  end
  return named, read, options
end
