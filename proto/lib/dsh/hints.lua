-- SPDX-License-Identifier: MIT
-- Syntax hints for unexpected tokens and other languages in lib/fe_dsh.lua. I holds the shared locals.
return function(I)
  local ASHINT, KOTLINNAME, SHLINE, SHWORDS, fail, is = I.ASHINT, I.KOTLINNAME, I.SHLINE, I.SHWORDS, I.fail, I.is
  local match, peek, set, src, sub = I.match, I.peek, I.set, I.src, I.sub
  -- "expected a name", "expected ')'": a description takes its article
  local function article(want)
    if want and match(want, "^%l") and not match(want, "^an? ") then
      return (match(want, "^[aeiou]") and "an " or "a ") .. want
    end
    return want
  end
  -- Kotlin's infix words (a and b, 1 shl 3): the same hint after a value in any place, a val's initializer too
  local function infixword(T)
    if T.t == "name" and (T.v == "and" or T.v == "or") then
      fail(T.a, "D2", "write && and || (and ! for not) for Booleans; dialectsh script has no bitwise operators")
    end
    if T.t == "name" and (T.v == "shl" or T.v == "shr" or T.v == "ushr" or T.v == "xor") then
      fail(T.a, "D2", "dialectsh script has no bitwise operators (" .. T.v .. "); for powers of two write x * pow(2, n)")
    end
  end
  local function unexpected(T, want)
    if T.t == "eof" then
      local z = #src
      while z > 0 and match(sub(src, z, z), "%s") do
        z = z - 1
      end
      fail(z + 1, "D2", (want and "expected " .. article(want) .. ", found the end of the script" or "unexpected end of the script"), true, true)
    end
    if T.t == "name" and T.v == "to" then
      fail(T.a, "D12", "dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b]")
    end
    if T.t == "name" and T.v == "as" then
      fail(T.a, "D2", ASHINT)
    end
    if is"?" and match(src, "^%s*}", T.z + 1) then
      fail(T.a, "D2", "${x?} (nothing when x is null or empty) works in a command, run { … }; in a string write ${x ?: \"\"}")
    end
    if is"?" then
      fail(T.a, "D2", sub(src, T.a, T.a + 1) == "??" and "dialectsh script writes '??' as '?:': x ?: default"
        or "dialectsh script has no ?: ternary: write if (c) a else b")
    end
    if is"." and sub(src, T.a - 1, T.a - 1) == "*" then
      fail(T.a - 1, "D2", "dialectsh script has no spread '*.': write xs.map { it.name }")
    end
    if is">" and sub(src, T.a - 2, T.a - 1) == "<=" then
      fail(T.a - 2, "D2", "dialectsh script has no '<=>': compare with a < b and a == b, or sort with sortedBy { … } (several keys: sortedBy { [k1, k2] })")
    end
    if is"@" and match(sub(src, 1, T.a - 1), "return$") then
      fail(T.a, "D2", "dialectsh script has no labels (return@name): a lambda's value is its last expression; leave it \z
        early with if/else; return leaves the enclosing fun")
    end
    if is"@" and not match(sub(src, 1, T.a - 1), "[%w_%)]%s*$") then
      fail(T.a, "D2", "dialectsh script has no annotations: write the declaration without it (a data class already has ==, toString and copy)")
    end
    if is":" and want == "')'" and match(sub(src, 1, T.a - 1), "[,(]%s*[%a_][%w_]*%s*$") then
      fail(T.a, "D2", "a named argument is written name = value")
    end
    if is"*" and sub(src, T.a - 1, T.a - 1) == "*" then
      fail(T.a - 1, "D2", "dialectsh script has no '**': write pow(a, b)")
    end
    infixword(T)
    if T.t == "name" and T.v == "by" then
      fail(T.a, "D2", "dialectsh script has no delegated properties (by lazy): a val is computed once where it stands; a \z
        value made on first use is a fun, or a var that starts null")
    end
    if is":" and sub(src, T.a + 1, T.a + 1) == ":" then
      fail(T.a, "D2", "dialectsh script has no function references (::f): pass a lambda, { f(it) }, or a stored one: val g = { x -> … }")
    end
    if match(sub(src, 1, T.a - 1), "[^%w_]not%s+$") then
      fail(T.a, "D2", "write !x for not x")
    end
    if is"if" then
      fail(T.a, "D2", "a value from a condition is if (c) a else b")
    end
    if is"for" then
      fail(T.a, "D2", "a list from a list is xs.map { … } (or filter { … }); for is a statement")
    end
    if T.t == "str" and sub(src, T.a - 1, T.a - 1) == "f" then
      fail(T.a - 1, "D2", "every \"…\" is a template: write \"${x}\" without the f")
    end
    if is":" and want == "']'" then
      fail(T.a, "D2", "a part of a list is xs.subList(a, b) or xs.slice(a until b); of a string, s.substring(a, b)")
    end
    if is"<" and sub(src, T.a - 1, T.a - 1) == "<" then
      fail(T.a - 1, "D2", "dialectsh script has no '<<': l.add(x) appends to a list; there are no bit operators")
    end
    if want == "'('" then
      local pw = match(sub(src, 1, T.a - 1), "([%a_]+)%s*$")  -- sh's for i in …; do, if [ … ]; then
      if pw == "for" then
        fail(T.a, "D2", "dialectsh script's loop is for (x in xs) { … }: for (i in [1, 2, 3]), for (f in glob(\"*.txt\")), for (i in 1..3)")
      end
      if (pw == "if" or pw == "while") and is"[" then
        fail(T.a, "D2", "dialectsh script's " .. pw .. " is " .. pw .. " (condition) { … }; a test of sh is run { test -f x }.ok()")
      end
    end
    if is"/" and want == "expression" then
      fail(T.a, "D2", "a regex is re { … } in dialectsh script (Groovy's /…/ is not a string here)")
    end
    if is"$" and want == "expression" then
      local nx = sub(src, T.a + 1, T.a + 40)  -- sh's habits outside a command
      if match(nx, "^{[%w_]+:[-=]") then
        fail(T.a, "D2", "${x:-default} is x ?: default in dialectsh script (env.NAME ?: default for the environment)")
      end
      if match(nx, "^%?") then
        fail(T.a, "D2", "$? is a command's status: run { … }.status(), or .ok() for a test")
      end
      if match(nx, "^%d") then
        fail(T.a, "D2", "the script's arguments are args[0], args[1] …")
      end
      if match(nx, "^{?[%a_]") then
        fail(T.a, "D2", "outside a command a name needs no $: write x; the environment is env.NAME")
      end
    end
    if want == "']'" and match(sub(src, 1, T.a - 1), "%[%[%s*%-%a%s*$") then
      fail(T.a, "D2", "[[ … ]] is sh's test: run { test -d $x }.ok()")
    end
    if is"<" and sub(src, T.a - 2, T.a - 1) == ".." then
      fail(T.a - 2, "D2", "write a until b for a range without its end")
    end
    local shown = sub(src, T.a, T.z)
    if #shown > 40 or shown:find("\n", 1, true) then
      shown = match(shown, "^[^\n]*"):sub(1, 30):gsub("[\192-\255][\128-\191]*$", "") .. "…"
    end
    fail(T.a, "D2", (want and "expected " .. article(want) .. ", found '" or "unexpected '") .. shown .. "'", nil, true)
  end
  -- Kotlin words dsh does not have, at a statement's start (they would read as a name followed by another statement)
  local KOTLINMOD = set"const private public protected internal lateinit override open abstract final inline suspend \z
    sealed annotation companion tailrec operator infix"
  -- sh statements that are no command and no dialectsh script function (read line, source lib.sh, shift)
  local SHSTMT = {read = "read standard input with stdin.readLine() (null at its end), or for (line in stdin)",
    source = "a script is one file in this version; for sh code write a sh { } block",
    shift = "the arguments are the list args: args.drop(1) is the rest"}
  local function kotlinstart(T, s, stmtat)
    if not T.nl then
      infixword(T)
    end
    local w, after = match(src, "^([%a_][%w_]*)()", stmtat)
    if not w or not (s.k == "expr" and s.e.k == "name" and s.e.n == w) and not KOTLINNAME[w] then
      return
    end
    if is"@" or sub(src, after, after) == "@" then
      fail(stmtat, "D2", "dialectsh script has no labels: break and continue act on the innermost loop; for an outer one \z
        move the loops into a function and return")
    end
    if w == "enum" then
      fail(stmtat, "D2", "dialectsh script has no enum classes: use strings, or a map from names to values")
    end
    if w == "import" or w == "package" then
      fail(stmtat, "D2", "dialectsh script has no '" .. w .. "'; a script is one file (import block.NAME takes a library block)")
    end
    -- (const x = 1, local x = 1: a declaration from another language; export X=1: an environment variable)
    if (w == "const" or w == "local" or w == "declare" or w == "readonly") and T.t == "name" and T.v ~= "val" and T.v ~= "var" and T.v ~= "fun" then
      fail(stmtat, "D2", "dialectsh script has no '" .. w .. "': write val " .. T.v .. " = … (var when it changes)")
    end
    if w == "export" and T.t == "name" then
      fail(stmtat, "D2", "dialectsh script has no 'export': write env." .. T.v .. " = \"…\" (commands run after it see it)")
    end
    local cw = KOTLINMOD[w] and match(src, "^[ \t]+([%a]+)", after)
    if cw == "class" or cw == "interface" or cw == "object" then
      fail(stmtat, "D2", "dialectsh script has no '" .. w .. " " .. cw
        .. "': its only classes are data classes (data class P(val x: Int)); for variants give one a field naming its kind and branch with when")
    end
    if KOTLINMOD[w] then
      fail(stmtat, "D2", "dialectsh script has no '" .. w .. "': write the declaration without it")
    end
    if w == "def" then
      fail(stmtat, "D2", "dialectsh script has no 'def': " .. (match(src, "^def%s+[%a_][%w_]*%s*%(", stmtat)
        and "write fun for a function" or "write val (var when it changes)"))
    end
    if T.t == "name" and match(w, "^[%u]") or w == "int" or w == "long" or w == "double" or w == "boolean" then
      if T.t == "name" and peek().v == "=" then
        fail(stmtat, "D2", "a declaration is val " .. T.v .. ": " .. (w:gsub("^%l", string.upper)) .. " = … (or var)")
      end
    end
    if w == "case" and s.k == "expr" and s.e.k == "name" then
      fail(stmtat, "D2", "dialectsh script has no switch/case: " .. KOTLINNAME.switch:gsub("^dialectsh script's switch is ", "write "))
    end
    if s.k == "expr" and s.e.k == "name" and (SHWORDS[w] or sub(src, T.a, T.a) == "$") then
      fail(stmtat, "D12", SHLINE(src, stmtat) or "a command in dialectsh script is run { " .. w .. " … }")
    end
    if s.k == "expr" and s.e.k == "name" and T.t == "name" and (w == "let" or w == "const" or w == "function") then
      fail(stmtat, "D2", "dialectsh script has no '" .. w .. "': " .. (w == "function" and "write fun " .. T.v
        .. "(…) { … }" or "write val " .. T.v .. " = … (var when it changes)"))
    end
    if s.k == "expr" and s.e.k == "name" and T.t == "name" and T.v == "to" and not T.nl then
      fail(T.a, "D12", "dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b] (associate { [it, f(it)] })")
    end
    if s.k == "expr" and s.e.k == "name" and (T.t == "str" or T.t == "num" or T.t == "name") and SHSTMT[w] then
      fail(stmtat, "D12", "dialectsh script has no '" .. w .. "': " .. SHSTMT[w])
    end
    if s.k == "expr" and s.e.k == "name" and (T.t == "str" or T.t == "num" or T.t == "name") then
      fail(T.a, "D12", "a call needs parentheses: " .. w .. "(…)")
    end
    if KOTLINNAME[w] and match(src, "^%s*<", after) then
      fail(stmtat, "D5", "unknown name '" .. w .. "'; " .. KOTLINNAME[w])
    end
  end
  return unexpected, kotlinstart
end
