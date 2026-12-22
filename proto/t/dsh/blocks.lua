-- SPDX-License-Identifier: MIT
-- end rules of the block languages: a `}` inside any token of a block must not end it (redesign/sublanguages.md 1). MIT
-- For each block and each inner text: `val v = NAME { TEXT }` must compile up to the real closing brace, found by the
-- compiler's blockend span. Run: t/dsh/blocks.sh. Prints BAD lines; the last line counts.
local fe = R.frontend("dsh") local N, BAD = 0, 0
local CASES = {
  run = {"echo '}'", 'echo "}"', "echo '{' '}'", "echo ${ [1].size }", "echo $(echo '}')", "\n  # } in a comment\n  echo b\n"},
  sh = {"echo '}'", 'echo "}"', "echo a}b", 'echo "${x:-}}"', "echo $(echo })", "echo `echo }`", "\n  # }\n  echo x\n", "\n  cat <<E\n}\nE\n",
      "f() { echo x; }; f", "case x in x) echo y;; esac"},
  sql = {"select '}'", 'select "}" from t', "select [}] from t", "select `}` from t", "select 1 -- }\n", "select /* } */ 1", "select ${ [1].size }",
      "select '{'"},
  re = {"[}]", "\\}", "(?#})a", "a{2}", "[^}]+", "\n  a # }\n  b\n", "${ \"}\" }"},
  awk = {'{ print "}" }', "/}/ { print }", "{ x = 1 } # }\n", "{ if (1) { print } }", 'BEGIN { s = "\\"}" }', "{ print 4 / 2 }"},
  json = {'"k": "}"', '[ "}", {"a": "}"} ]', '"k": 1 // }\n', '"k": ${ [1].size }', '{}'},
  make = {"\n  a:\n  \techo '}'\n", "\n  X = ${Y}\n  # }\n", "\n  a: ; @echo $(X)\n"},
  jq = {'"}"', "{a: 1}", ". # }\n", "${ [1] } | length", "[.[] | {b: .}]"},
}
for name, list in pairs(CASES) do
  for _, text in ipairs(list) do
    N = N + 1
    local src = "val v = " .. name .. " { " .. text .. " }\nval after = 1\n"
    local want = src:find("\nval after", 1, true) - 1          -- the real closing brace
    local ev, _, err = fe.tool(src)
    local z
    for _, x in ipairs(ev) do if x[1] == "blockend" and x[4] == name and not z then z = x[2] end end
    if err and err.code ~= "D5" then BAD = BAD + 1 print("BAD", name, ("%q"):format(text), "error: " .. tostring(err.m))
    elseif z ~= want then BAD = BAD + 1 print("BAD", name, ("%q"):format(text), "ends at " .. tostring(z) .. ", want " .. want) end
  end
end
-- the compiler's methods of a kind (fe_dsh KINDM) are exactly the runtime's (lib/rt/dsh.lua LM, SM)
local RT = R.need("dsh")
for kind, tab in pairs{list = RT.LM, string = RT.SM} do
  local K = fe.kinds[kind]
  for m in pairs(tab) do N = N + 1 if not K[m] then BAD = BAD + 1 print("BAD", kind .. " method " .. m .. " is missing in fe_dsh KINDM") end end
  for m in pairs(K) do
    if m ~= "toString" and m ~= "toJson" and m ~= "let" and m ~= "also" then
      N = N + 1
      if not tab[m] then
        BAD = BAD + 1 print("BAD", "fe_dsh KINDM." .. kind .. " has " .. m .. ", the runtime does not")
      end
    end
  end   -- toString, toJson, let, also: D.m answers them for every value
end
-- the options of methods (spec/16 L1): the compiler's (fe_dsh KINDOPTS, OPTNAMES) are the runtime's (dshcore M.OPTS)
do local function same(a, b) if #a ~= #b then return false end for i = 1, #a do if a[i] ~= b[i] then return false end end return true end
  local KO, RO = fe.kindopts, RT.OPTS
  for kind, tab in pairs{list = RO.LM, string = RO.SM, map = RO.MMETH} do local k = KO[kind] or {}
    for m, names in pairs(tab) do
      N = N + 1
      if not (k[m] and same(k[m], names)) then
        BAD = BAD + 1 print("BAD", kind .. "." .. m .. ": options differ between fe_dsh KINDOPTS and dshcore M.OPTS")
      end
      if not fe.optnames[m] then BAD = BAD + 1 print("BAD", m .. " takes options but is not in fe_dsh OPTNAMES") end end
    for m in pairs(k) do
      N = N + 1
      if not tab[m] then
        BAD = BAD + 1 print("BAD", "fe_dsh KINDOPTS." .. kind .. "." .. m .. " is not in dshcore M.OPTS")
      end
    end
  end
end
-- every method of lists, strings and maps has its number of arguments (dshcore ARITY, read from the function)
for t, tab in pairs{LM = RT.LM, SM = RT.SM, MMETH = RT.MMETH} do
  for m in pairs(tab) do
    N = N + 1
    if RT.ARITY[t][m] == nil then
      BAD = BAD + 1 print("BAD", t .. "." .. m .. " has no ARITY entry (define it as function " .. t .. "." .. m .. "(…) or " .. t .. "." .. m
          .. " = " .. t .. ".other)")
    end
  end
end
-- the editor's tree (fe.tool): a block inside a string's ${ } has its spans; after a syntax error the rest still gets spans
for src, want in pairs{["val s = \"${ re { \\d } }\""] = {nil, "block@16:re", "blockend@21:re"},
  ["val x = 1 +* 2; val y = re { a }"] = {12, "name@21:y", "block@28:re", "blockend@32:re"},
  ["val 1\nval z = sql { select 1 }"] = {5, "name@11:z", "blockend@30:sql"},
  ["fun f() {\n  val = 3\n  println(f)\n}\nval q = 1"] = {17, "name@23:println", "op@34:}", "name@40:q"}} do
  N = N + 1
  local ev, _, err = fe.tool(src) local got = {}
  for _, x in ipairs(ev) do got[x[1] .. "@" .. x[2] .. (x[4] and ":" .. tostring(x[4]) or "")] = true end
  if (err and err.pos) ~= want[1] then
    BAD = BAD + 1 print("BAD", ("%q"):format(src), "error at " .. tostring(err and err.pos) .. ", want " .. tostring(want[1]))
  end
  for i = 2, #want do if not got[want[i]] then BAD = BAD + 1 print("BAD", ("%q"):format(src), "no span " .. want[i]) end end
end
-- colours inside blocks: sh by the sh prompt's scanner, awk and sql by their own; command names go out for the prompt to check
for src, want in pairs{["sh { if true; then ls -l /tmp; fi }"] = {"keyword:if", "keyword:then", "option:-l", "cmd:ls", "word:/tmp", "keyword:fi"},
  ["sh {{ X=1 grep -v x }}"] = {"assign:X=", "cmd:grep", "option:-v"},
  ["awk { BEGIN { n = 1 } /a+/ { print \"s\", $1 / 2 } # c\n }"] = {"keyword:BEGIN", "pattern:/a+/", "keyword:print", "string:\"s\"", "number:2",
      "comment:# c"},
  ["sql { select a from t -- c\n}"] = {"keyword:select", "keyword:from", "comment:-- c"}} do
  N = N + 1
  local ev = fe.tool(src) local got = {}
  for _, x in ipairs(ev) do got[x[1] .. ":" .. src:sub(x[2], x[3])] = true end
  for _, w in ipairs(want) do if not got[w] then BAD = BAD + 1 print("BAD", ("%q"):format(src), "no span " .. w) end end
  if got["pattern:/ 2 } # c"] or got["pattern:/ 2"] then BAD = BAD + 1 print("BAD", "awk division taken as a regex") end
end
-- the tree itself: nodes with kinds and positions
do N = N + 1 local t = fe.tree("val a = 1\nfun f(x) = x + a\nprintln(\"${ sql { select 1 } }\")")
  local ok = t[1].k == "decl" and t[1].at == 1 and t[2].k == "fun" and t[2].l == 2 and t[3].k == "expr" and t[3].e.args[1].parts[1].node.k == "block"
  if not ok then BAD = BAD + 1 print("BAD", "tree shape") end end
-- a table map { }'s static shape: __d.tmap with the shape, or
-- plain __d.m for a lambda whose shape the compiler cannot see (a val of the block is followed: val z = it; z)
for src, want in pairs{["t.map { it }"] = '__d.tmap(t, "same"', ["t.map { r -> r }"] = '__d.tmap(t, "same"',
  ["t.map { it.copy(size = 0) }"] = '__d.tmap(t, "same"', ["t.map { it.copy([\"a b\": 0]) }"] = '__d.tmap(t, "same"',
  ["t.map { [n: it.name, \"d d\": 1] }"] = '__d.tmap(t, {"n", "d d"}', ["t.map { if (it.a) [a: 1, b: 2] else [a: 0, b: 0] }"] = '__d.tmap(t, {"a", "b"}',
  ["t.map { when { it.a -> [a: 1]; else -> [a: 2] } }"] = '__d.tmap(t, {"a"}', ["t.map(columns = [\"a\"]) { it }"] = '__d.tmap(t, "same"',
  ["t.map { val z = it; z }"] = '__d.tmap(t, "same"', ["t.map { x -> [1].map { x } }"] = '__d.m[1]?%(t, "map"',
      ["t.map { f(it) }"] = '__d.m[1]?%(t, "map"', ["t.map { it.toMap() + [a: 1] }"] = '__d.m[1]?%(t, "map"',
  ["t.map { if (it.a) [a: 1] else [b: 2] }"] = '__d.m[1]?%(t, "map"', ["t.map { [a: 1, a: 2] }"] = '__d.m[1]?%(t, "map"',
  ["t.map { x }"] = '__d.m[1]?%(t, "map"', ["t?.map { it }"] = '__d.sm', ["t.map { k, v -> v }"] = '__d.m%(t, "map"'} do
  N = N + 1
  local ok, lua = pcall(fe.translate, "val t: Any = 1\nval x = 1\nfun f(a: Any) = a\nval y = " .. src .. "\n")
  if not ok then lua = tostring(type(lua) == "table" and lua.m or lua) end
  if not tostring(lua):find(want, 1, not want:find("%%")) then
    BAD = BAD + 1 print("BAD", ("%q"):format(src), "want " .. want, (tostring(lua):match("val y[^\n]*") or tostring(lua):match("[^\n]*map[^\n]*") or lua))
  end
end
print((BAD == 0 and "ok" or "BAD") .. " block end rules and method kinds " .. N .. " cases, " .. BAD .. " bad")
os.exit(BAD == 0 and 0 or 1)
