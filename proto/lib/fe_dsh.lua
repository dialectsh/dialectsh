-- SPDX-License-Identifier: MIT
-- dsh frontend: Kotlin/Groovy-style script language -> Lua 5.4 text, one output line per source line. MIT
-- Pure compiler (no R, vp, io). Language: spec/10-dsh.md. Commands only inside blocks (run { }, sh { }, sql { } …).
-- Three phases over one parse (spec/10 "Sublanguage blocks"): the text is parsed once into a tree whose
-- nodes keep their source positions (k = kind, at = position, l = line); names are resolved over the tree (scopes,
-- top-level functions known everywhere, what they use for hoisting); then fragments are emitted, lists of {line, text},
-- and the writer puts each piece on its source line.
local parse = require("parse")
local resolve = require("resolve")
local emit = require("emit")

local sub, find, match, rep, concat = string.sub, string.find, string.match, string.rep, table.concat
-- a literal with a point or an exponent as dsh's exact number: an integer, {p, q} for a fraction (reduced; a Rational
-- box of lib/rt/dshcore.lua, made once per chunk: __Q), or nil when it does not fit
local NT = require("numtext")  -- the reader s.toRational() uses too (lib/pure/numtext.lua)
local function exactnum(t)
  -- "-" before the digits: -2^63 written with a point or an exponent (the parser joins the minus to that literal only)
  local neg = t:sub(1, 1) == "-"
  if neg then
    t = t:sub(2)
  end
  local ip, fr, ex = t:match("^(%d*)%.?(%d*)[eE]?([+-]?%d*)$")
  if not ip then
    return nil
  end
  local p, q = NT.decimal(ip, fr, ex, neg)
  if not p then
    return nil
  end
  if neg then
    if p == math.mininteger and q == 1 then
      return p
    end
    return nil
  end
  if p == 0 then
    return 0
  end
  if q == 1 then
    return p
  end
  return {p, q}
end
-- the text of an integer literal in Lua: -2^63 has no magnitude Lua's reader takes (it would read a Double)
local function luaint(v)
  if v == "-9223372036854775808" then
    return "(-9223372036854775807 - 1)"
  end
  return v:find("^%-") and "(" .. v .. ")" or v
end
-- the magnitude of an integer literal, exact (an Int), for folding sums of literals; -2^63 or a Double: math.huge (no folding)
local function litmax(n)
  if math.type(n) ~= "integer" or n == math.mininteger then
    return math.huge
  end
  return n < 0 and -n or n
end
local CHUNK = 50  -- values per literal call (even: maps are key, value)
local function set(s)
  local t = {}
  for w in s:gmatch("%S+") do
    t[w] = true
  end
  return t
end
local ANSWER = set"text lines stream status ok result"  -- the methods of a command block that give its answer
-- a condition that is a command block without a verb (if (run { test … }), also in parentheses, which decide nothing):
-- its output is never a Boolean, so its own answer is named (D29) -> position, message; else nil
local function condcmd(c)
  while c.k == "paren" do
    c = c.e
  end
  if c.k ~= "block" or not c.L.commands then
    return
  end
  for _, x in ipairs(c.chain) do
    if ANSWER[x.n] or x.n == "start" or x.n == "run" then
      return
    end
  end
  return c.b.at, "a condition needs a Boolean, and " .. c.b.name .. " { … } gives the command's output as text: to test whether the command " ..
    "succeeds write " .. c.b.name .. " { … }.ok()"
end
-- what a block's value is, when the block says (b.kind), and the methods of those kinds: a method that cannot exist is an
-- error before the script runs (redesign/sublanguages.md 3). Kept equal to the runtime's tables by t/dsh/blocks.lua.
local ANY = "toString toJson let also"
local KINDM = {
  string = set(ANY .. " prependIndent zstd gzip parseCsv parseCsvRows toEpoch toEpochLocal toRational lastIndexOf bytes \z
    toBytes fromHex reversed contains endsWith format indexOf isBlank isEmpty isNotEmpty lines lowercase padEnd padStart \z
    parseJson repeat replace replaceFirst split startsWith substring substringBefore substringAfter substringBeforeLast \z
    substringAfterLast toRegex compareTo matches toLong toDoubleOrNull isNotBlank isNullOrEmpty isNullOrBlank ifEmpty \z
    ifBlank toList first last trimStart trimEnd removePrefix removeSuffix removeSurrounding take drop takeLast dropLast \z
    toDouble toInt toIntOrNull trim uppercase toAscii toBase64 toBase64Url fromBase64 fromBase64Url toHex crc32 parseJsonLines md5 sha1 sha256 sha512"),
  list = set(ANY .. " toCsv isEmpty isNotEmpty first last firstOrNull lastOrNull get add addAll removeAt removeLast clear contains \z
    indexOf map mapIndexed filter forEach forEachIndexed any all count find sum sumOf max min maxBy minBy joinToString \z
    sortedDescending sortedByDescending groupBy associateBy associateWith fold reduce flatMap flatten zip none partition \z
    chunked mapNotNull filterNotNull filterNot associate remove removeAll removeIf retainAll slice plus minus \z
    toMutableList takeLast dropLast getOrNull subList windowed asSequence distinctBy average maxOrNull minOrNull \z
    maxByOrNull minByOrNull isNullOrEmpty ifEmpty reversed sorted sortedBy take drop withIndex toList distinct random \z
    shuffled shuffle sortedWith sortWith sort sortBy sortDescending toJsonLines"),
  regex = set(ANY .. " find findAll containsMatchIn matches replace replaceFirst split"),
  integer = set(ANY .. " compareTo toInt toDouble toLong roundToInt roundToLong coerceIn coerceAtLeast coerceAtMost \z
    floorDiv mod decimal utcText localText offsetText"), Boolean = set(ANY)}
-- structured documents and sel (spec/16 §7): string and list members, and the query kind's methods
for n in ("parseYaml parseYamlAll parseToml parseIni parseXml yamlSet tomlSet jsonSet toQuery"):gmatch("%S+") do
  KINDM.string[n] = true
end
KINDM.list.toYaml, KINDM.list.toYamlAll = true, true
KINDM.query = set(ANY .. " findAll get getOrNull set update delete")
-- properties, for the hint when one is called
local KINDPROP = {string = set"length byteLength", list = set"size lastIndex indices"}
-- the named options of methods of a known kind (spec/16 L1), as lib/rt/dshcore.lua M.OPTS declares them
local KINDOPTS = {list = {joinToString = {"separator", "prefix", "postfix"}, toJson = {"indent"}},
  string = {toJson = {"indent"}, zstd = {"level", "ultra"}, gzip = {"level"}}, map = {toJson = {"indent"}},
  integer = {toJson = {"indent"}}, Boolean = {toJson = {"indent"}}, regex = {toJson = {"indent"}}}
-- every method name that takes options on some kind (a Sequence's joinToString too): a named argument on another is D8
local OPTNAMES = {joinToString = true, toJson = true}
for n in ("toYaml toYamlAll toToml toXml set yamlSet parseYaml parseYamlAll"):gmatch("%S+") do
  OPTNAMES[n] = true
end
KINDOPTS.list.toYaml, KINDOPTS.list.toYamlAll, KINDOPTS.map.toYaml, KINDOPTS.map.toToml = {"lossy"}, {"lossy"}, {"lossy"}, {"lossy"}
KINDOPTS.string.yamlSet, KINDOPTS.string.parseYaml, KINDOPTS.string.parseYamlAll = {"document"}, {"leadingZero"}, {"leadingZero"}
KINDOPTS.string.parseCsv, KINDOPTS.string.parseCsvRows, KINDOPTS.list.toCsv = {"sep"}, {"sep"}, {"sep"}
OPTNAMES.parseCsv, OPTNAMES.parseCsvRows, OPTNAMES.toCsv = true, true, true
KINDOPTS.string.split, OPTNAMES.split = {"limit"}, true
KINDOPTS.string.prependIndent, OPTNAMES.prependIndent = {"indent"}, true
KINDOPTS.query = {set = {"create"}, toJson = {"indent"}}
-- the options of File (lib/pure/dfile.lua), its class and of Bytes' codecs (lib/pure/dbytes.lua)
for n in ("readText readJson readJsonLines readYaml readYamlAll readToml readIni readXml readBytes readLines lines \z
  lineSequence writeText writeBytes writeLines useWriter stat setLastModified copyTo moveTo copyRecursively walk zstdTo \z
  unzstdTo gzipTo gunzipTo createTemp createTempDir withTempDir zstd gzip unzstd gunzip"):gmatch("%S+") do
  OPTNAMES[n] = true
end
-- the options of http and its clients (lib/pure/dnet.lua)
for n in ("get post put patch delete head options request client"):gmatch("%S+") do
  OPTNAMES[n] = true
end
-- the option names of the prelude's http (as lib/pure/dnet.lua's OPTS and COPTS): checked when the script is compiled
local HTTPOPTS = {}
do
  local req = {"query", "headers", "body", "json", "form", "contentType", "accept", "bearer", "basic", "expectSuccess",
    "followRedirects", "timeout", "connectTimeout", "idleTimeout", "maxSize", "maxRedirects", "retries", "caFile", "insecure", "compressed"}
  for n in ("get post put patch delete head options request"):gmatch("%S+") do
    HTTPOPTS[n] = req
  end
  HTTPOPTS.client = {"baseUrl", "headers", "accept", "bearer", "basic", "expectSuccess", "followRedirects", "timeout",
    "connectTimeout", "idleTimeout", "maxSize", "maxRedirects", "retries", "caFile", "insecure", "compressed"}
end
-- names from Groovy, Python, JavaScript and old Kotlin, with the dialectsh spelling: the hints of "has no method"
-- (lib/pure/othername.lua; the runtime, lib/rt/dshcore.lua, reads the same table)
local OTHERNAME = require("othername")
-- "; did you mean 'x'?" for a name close to one in t (a set or a list), else nil
local SUGGEST = require("suggest")
local function nearhint(t, w)
  local n = SUGGEST.near(w, t)
  return n and "; did you mean '" .. n .. "'?"
end
local function otherhint(kind, m)
  local t = OTHERNAME[kind == "integer" and "number" or kind]
  return t and t[m] and "; dialectsh script says " .. t[m]
end
local ASHINT = "dialectsh script has no 'as': x.toInt(), x.toDouble() or x.toString() convert, and 'is' tests"
local NOSET = "; dialectsh script has no sets: distinct() drops repeats, and a map's keys are a set"
local KINDNAME = setmetatable({string = "a string", list = "a list", regex = "a regex", integer = "an integer", Boolean = "a Boolean", query = "a Query"},
  {__index = function(_, k)
  return "a " .. tostring(k)
end})
-- `is`: the built-in kinds; a data class name is the other kind of right side
local ISKINDS = set"String Int Rational Double Number Boolean List Map Range Function Error CommandFailure ParseFailure \z
  IOFailure HttpFailure Timeout Cancelled Deferred Response Bytes Sequence File Table TableStream Row Any"
ISKINDS.XmlNode, ISKINDS.Query, ISKINDS.DateTime = true, true, true
local ISLIST = "String, Int, Rational, Double, Number, Boolean, List, Map, Range, Function, Error, CommandFailure, \z
  ParseFailure, IOFailure, HttpFailure, Timeout, Cancelled, Deferred, Response, Bytes, Sequence, File, Table, TableStream, Row, Any"
-- declared types: Kotlin's names for dsh's kinds, and hints for the ones dsh has not
local TYALIAS = {Long = "Int", MutableList = "List", ArrayList = "List", MutableMap = "Map", HashMap = "Map", LinkedHashMap = "Map", Unit = "Unit"}
for n in ISLIST:gmatch("[%a]+") do
  TYALIAS[n] = TYALIAS[n] or n
end
TYALIAS.XmlNode, TYALIAS.Query, TYALIAS.DateTime = "XmlNode", "Query", "DateTime"
TYALIAS.Table, TYALIAS.TableStream, TYALIAS.Row = "Table", "TableStream", "Row"
local TYHINT = {Char = "a character is a one-character String", Float = "write Double (one floating type)",
  Short = "write Int", Byte = "write Int (Bytes for binary data)",
  Set = "there are no sets: a List with distinct(), or a map's keys",
    MutableSet = "there are no sets: a List with distinct(), or a map's keys", HashSet = "there are no sets: a List with distinct(), or a map's keys",
  Array = "write List<T>", IntArray = "write List<Int>", Pair = "a pair is a List of two",
    Triple = "a triple is a List of three", Nothing = "a function that never returns needs no type", Object = "write Any"}
local CTXWORD = {tryexpr = "a try used as a value", ifexpr = "an if used as a value", when = "a when used as a value",
  finally = "a finally", try = "a try", lambda = "a lambda"}
local KW = set"val var fun if else while for in return break continue true false null try catch finally throw do when \z
  class object is this super typealias interface"
local LUAKW = set"_ENV and break do else elseif end false for function goto if in local nil not or repeat return then true until while"
-- block languages: name -> {args, methods, parse(C, b), lower(C, b, node, chain)}. Each one's module is loaded the
-- first time its name is looked up (a script without blocks loads none); a walk over the table loads them all
local BLOCKS = {}
do
  local names = {}
  for _, n in ipairs(require("blocks")) do names[n] = true end
  local function block(n) return assert(require(n).block, n .. ": not a block language") end
  setmetatable(BLOCKS, {
    __index = function(t, n)
      if not names[n] then return nil end
      local b = block(n)
      rawset(t, n, b)
      return b
    end,
    __pairs = function(t)
      for n in pairs(names) do
        if rawget(t, n) == nil then rawset(t, n, block(n)) end
      end
      return next, t, nil
    end
  })
end
-- the prelude functions that take options: positional arguments, option names (checked, D8)
local PRELUDEOPTS = {task = {pos = 1, opts = {"deps", "inputs", "outputs", "desc"}, form = 'task("name", deps = ["a"]) { … }'},
  test = {pos = 1, opts = {}, form = 'test("name") { … }'}, watch = {pos = 1, opts = {}, form = 'watch(["*.txt"]) { changed -> … }'}}
-- async tasks (spec/16 §8): scope(limit = n) { }, xs.mapAsync(limit = n) { }, tasks.awaitAll()
PRELUDEOPTS.scope = {pos = 0, opts = {"limit"}, form = 'scope(limit = 4) { … }'}
OPTNAMES.mapAsync = true
KINDOPTS.list.mapAsync = {"limit"}
KINDM.list.mapAsync, KINDM.list.awaitAll = true, true
-- a sql { } result's one row and its one value (spec/16 §6.7)
KINDM.list.one, KINDM.list.scalar = true, true
OPTNAMES.saveTo = true
-- the options of File's methods and of its class (lib/pure/dfile.lua, opts and copts), of Bytes' codecs
-- (lib/pure/dbytes.lua), of a Sequence (lib/pure/dseq.lua) and an XmlNode (lib/pure/ddoc.lua): kept the same by hand
local LIBOPTS = {{readText = {"maxSize"}, readJson = {"maxSize"}, readJsonLines = {"maxSize"}, readYaml = {"maxSize",
  "leadingZero"}, readYamlAll = {"maxSize", "leadingZero"}, readToml = {"maxSize"}, readIni = {"maxSize"}, readXml = {"maxSize"},
  readBytes = {"maxSize"}, readLines = {"maxSize"}, lines = {"maxSize"}, lineSequence = {"codec"}, writeText = {"atomic",
    "durable"}, writeBytes = {"atomic", "durable"}, writeLines = {"atomic", "durable"},
  useWriter = {"atomic", "durable", "level", "codec", "append"}, stat = {"follow"}, setLastModified = {"ns"},
    copyTo = {"overwrite"}, moveTo = {"overwrite"}, copyRecursively = {"overwrite"}, walk = {"maxDepth", "followLinks", "bottomUp", "type"},
  zstdTo = {"level", "ultra", "overwrite"}, unzstdTo = {"maxSize", "maxWindow", "overwrite"}, gzipTo = {"level",
    "overwrite"}, gunzipTo = {"maxSize", "overwrite"},
  saveTo = {"overwrite"}, createTemp = {"prefix", "suffix", "dir"}, createTempDir = {"prefix", "dir"}, withTempDir = {"prefix"}},
  {zstd = {"level", "ultra"}, gzip = {"level"}, unzstd = {"maxSize", "maxWindow"}, gunzip = {"maxSize"}},
    {joinToString = {"separator", "prefix", "postfix"}}, {toXml = {"indent"}}}
-- tables (spec/16 §15, lib/pure/dtable.lua): the options of the Table class, of Table and TableStream, and of the
-- readers on File and Sequence; kept the same by hand
do
  local CSVO, TSVO = {"sep", "header", "columns", "types"}, {"header", "columns", "types"}
  local T = {of = {"types"}, fromCsv = CSVO, fromTsv = TSVO, fromJsonLines = {"columns"}, ls = {"path", "all", "long"},
    walk = {"path", "maxDepth", "type"}, ps = {"long"},
    readCsvTable = CSVO, readTsvTable = TSVO, readJsonLinesTable = {"columns"},
    csvStream = {"codec", "sep", "header", "columns", "types"}, tsvStream = {"codec", "header", "columns", "types"}, jsonLinesStream = {"codec", "columns"},
    toCsv = {"header", "sep"}, toTsv = {"header"}, writeCsv = {"header", "sep"}, writeTsv = {"header"}, csvLines = {"header", "sep"}, tsvLines = {"header"},
    toSqlite = {"ifExists"}, join = {"otherKey"}, leftJoin = {"otherKey"}, rightJoin = {"otherKey"},
      fullJoin = {"otherKey"}, toTable = {"types"}, toStream = {"types"}, map = {"columns"}}
  LIBOPTS[#LIBOPTS + 1] = T
  for n in pairs(T) do
    OPTNAMES[n] = true
  end
end
-- every option name a method takes on some receiver: on a receiver the compiler cannot know, a name outside this
-- union is D8 at compile time (e.g. File("x").copyTo("y", overwrit = true)); the runtime checks the rest
-- (made the first time a name is looked up in it: only a call with named options asks)
local ANYOPTS = {}
local function anyopts()
  local all = {}
  local function add(t)
    for m, l in pairs(t) do
      local u = all[m] or {}
      all[m] = u
      for _, n in ipairs(l) do
        if not u[n] then
          u[n] = true
          u[#u + 1] = n
        end
      end
    end
  end
  local ks = {}
  for k in pairs(KINDOPTS) do
    ks[#ks + 1] = k
  end
  table.sort(ks)
  for _, k in ipairs(ks) do
    add(KINDOPTS[k])
  end
  for _, t in ipairs(LIBOPTS) do
    add(t)
  end
  add(HTTPOPTS)
  -- filled last, and lazy until it is whole: a failure on the way (no memory) leaves the next lookup to try again
  for m, u in pairs(all) do ANYOPTS[m] = u end
  setmetatable(ANYOPTS, nil)
end
setmetatable(ANYOPTS, {
  __index = function(t, m)
    anyopts()
    return t[m]
  end
})
local PRELUDE = set"println print eprintln eprint urlEncode urlDecode isTty readSecret onExit env args exit sqlite glob \z
  sleep task watch test assert abs min max pow ln now repeat waitAny stdin"
-- the prelude objects and functions of spec/16 (L5); most are stubs until their package. A command line at the prompt
-- that starts with one of them directly followed by '.' or '(' is dsh (rule 3), as env and args are
local PRELUDE16 = set"File Bytes http Random SecureRandom math script uuid uuid7 digest hmac async awaitAll scope withTimeout stdout stderr Table"
for n in pairs(PRELUDE16) do
  PRELUDE[n] = true
end
PRELUDE.XmlNode, PRELUDE.DateTime = true, true
-- names a Kotlin user writes that dsh spells otherwise: the hint of their D5
-- the prelude's functions: more arguments are D8 (min/max have their own)
local PREARITY = {uuid = 0, uuid7 = 0, urlEncode = 1, urlDecode = 1, isTty = 1, readSecret = 1, abs = 1, pow = 2, ln = 1,
  now = 0, waitAny = 1, sleep = 1, onExit = 1, glob = 1, exit = 1, assert = 2, ["repeat"] = 2}
-- Kotlin's views write through (xs.subList(0, 2).clear(), m.keys.remove(k)); dsh's subList, keys, values and entries are
-- new lists, so a change made to one at once is lost: D31 names the way to change the list or map itself
local MUTATES = {add = true, addAll = true, remove = true, removeAll = true, removeIf = true, retainAll = true,
  removeAt = true, removeLast = true, removeFirst = true, clear = true, set = true, sort = true, sortBy = true,
  sortByDescending = true, reverse = true, shuffle = true, fill = true}
local VIEWS = {keys = "m.remove(k)", values = "m.remove(k) for its key, or m[k] = …", entries = "m.remove(k), or m[k] = …"}
local function copied(o, m)
  if not MUTATES[m] then
    return
  end
  if o.k == "mcall" and o.m == "subList" then
    return "subList(a, b) gives a new list, so ." .. m .. "() would change only that copy (in Kotlin it is a view of the \z
      list); change the list itself: xs.removeAt(i), xs[i] = …, or make a new one: xs.take(a) + xs.drop(b)"
  end
  if o.k == "get" and VIEWS[o.m] then
    return "." .. o.m .. " gives a new list, so ." .. m
      .. "() would change only that copy, not the map (in Kotlin it is a view of the map); change the map: " .. VIEWS[o.m]
  end
end
-- names from Kotlin, Java and Python that dialectsh script spells another way: the hints of D5 (lib/pure/kotlinname.lua)
local KOTLINNAME = require("kotlinname")
local STMT0 = set"val var fun if else for while do try catch finally return throw when in is as"
-- a line that looks like a shell command, and the hint of an unknown upper-case name (lib/pure/shline.lua)
local SHL = require("shline")
local SHWORDS, SHLINE, ENVLIKE = SHL.words, SHL.line, SHL.envlike
-- Ktor's request builder (spec/16 §5.2): the block of http.get receives the response; request settings are options
-- given only to a name unknown inside the trailing lambda of an http verb: url and headers are common names
local KTORNAME = set"setBody parameter header headers bearerAuth basicAuth contentType url method timeout"
local KTORHINT = "if this is Ktor's request builder: the block of http.get(u) { r -> … } receives the response; request \z
  settings are options: http.post(u, headers = [\"X-A\": \"1\"], body = …, query = [a: 1], bearer = t, basic = [user, password], contentType = …)"
local OPS3 = set"=== !=="
local OPS2 = set"?. ?: !! .. -> == != <= >= && || += -= *= /= %= ++ --"
local OPS1 = set"+ - * / % < > = ! . , ; : ( ) { } [ ] ? @ $"
local ARITH = {["+"] = "add", ["-"] = "sub", ["*"] = "mul", ["/"] = "div", ["%"] = "mod", div = "idiv"}
local function q(s)
  return (string.format("%q", s):gsub("\\\n", "\\n"):gsub("\r", "\\13"))
end
local function luaname(n)
  if LUAKW[n] then
    return "__v_" .. n
  end
  return n
end

-- fragments -------------------------------------------------------------------
-- A piece is {line, text}, or {0, hole}: a hole is a dsh value inside a block, {f = frag} once it is emitted
-- (blocks get their `${ }` values while they parse, before the names are resolved).
local function F(l, s)
  return {{l, s}}
end
local function J(...)
  local o = {}
  for i = 1, select("#", ...) do
    local x = select(i, ...)
    if type(x) == "string" then
      o[#o + 1] = {0, x}
    elseif x then
      for _, p in ipairs(x) do
        o[#o + 1] = p
      end
    end
  end
  return o
end
local function lead(f)
  for _, p in ipairs(f) do
    if p[1] > 0 then
      return p[1]
    end
    local h = p[2]
    if type(h) == "table" and h.f then
      local l = lead(h.f)
      if l > 0 then
        return l
      end
    end
  end
  return 0
end
local function text(f)
  local t = {}
  for _, p in ipairs(f) do
    t[#t + 1] = type(p[2]) == "table" and text(p[2].f) or p[2]
  end
  return concat(t)
end
local function write(f)
  local o, cur = {}, 1
  local function w(f)
    for _, p in ipairs(f) do
      local x = p[2]
      if type(x) == "table" then
        w(x.f)
      else
        local l = p[1]
        if l > cur then
          o[#o + 1] = rep("\n", l - cur)
          cur = l
        end
        o[#o + 1] = x
      end
    end
  end
  w(f)
  return concat(o)
end
-- a writer for the sublanguage modules: sync(line), put(text | frag)
local function fwriter()
  local f, cur = {}, 0
  return {
    sync = function(l)
      if l > cur then
        cur = l
      end
    end,
    put = function(x)
      if type(x) == "string" then
        f[#f + 1] = {cur, x}
      else
        for _, p in ipairs(x) do
          f[#f + 1] = p
          if p[1] > cur then
            cur = p[1]
          end
        end
      end
    end,
    frag = function()
      return f
    end
  }
end
local function rawjoin(l)
  local o = {}
  for i, x in ipairs(l) do
    if i > 1 then
      o[#o + 1] = {0, ", "}
    end
    for _, p in ipairs(x) do
      o[#o + 1] = p
    end
  end
  return o
end
-- a value in an argument list or a literal is exactly one value: `( )` around a call, since a Lua call that returns
-- nothing would vanish in the last place (`[f()]` was `[]`)
local function one(x)
  if x.lit or x.fn or x.var or x.num or x.bool then
    return x
  end
  return J("(", x, ")")
end
local function joinargs(l)
  local w = {}
  for i, x in ipairs(l) do
    w[i] = one(x)
  end
  return rawjoin(w)
end
-- __d.L(…) / __d.M(…); a long literal is cut in calls of CHUNK values joined by __d.Lx / __d.Mx (Lua's register limit),
-- 16 at a time, again until one is left: no call has more arguments, and the text grows once (a 150000-value literal
-- was a register error after 20 s of copying)
local function literal(l0, ismap, items)
  if #items <= CHUNK then
    return J(F(l0, ismap and "__d.M(" or "__d.L("), joinargs(items), ")")
  end
  local calls = {}
  for i = 1, #items, CHUNK do
    local part = table.move(items, i, math.min(i + CHUNK - 1, #items), 1, {})
    calls[#calls + 1] = J(ismap and "__d.M(" or "__d.L(", joinargs(part), ")")
  end
  repeat
    local up = {}
    for i = 1, #calls, 16 do
      local o = {ismap and "__d.Mx(" or "__d.Lx("}
      for j = i, math.min(i + 15, #calls) do
        if j > i then
          o[#o + 1] = ", "
        end
        o[#o + 1] = calls[j]
      end
      o[#o + 1] = ")"
      up[#up + 1] = J(table.unpack(o))
    end
    calls = up
  until #calls == 1
  return J(F(l0, ""), calls[1])
end
local function cb(x)
  if x.bool then
    return x
  end
  return J(F(lead(x), "__d.b("), x, ")")
end  -- condition: Boolean or null

-- a library block (redesign/sublanguages.md 2, 6): its lower returns data, {fn = name, args = {{lit = v} | {value = frag}}},
-- and the host writes the call __d.B.<name>.<fn>(line, …); it never writes Lua itself
local function libblock(name, L)
  if type(L) ~= "table" or not L.library or type(L.parse) ~= "function" or type(L.lower) ~= "function" then
    return nil
  end
  return {args = L.args, parse = L.parse, library = true,
    lower = function(C, b, node)
      local spec = L.lower(b, node)
      if type(spec) ~= "table" or type(spec.fn) ~= "string" or not spec.fn:find("^[%a_][%w_]*$") then
        C.fail(b.at, "B1", name .. ": a library block must return {fn = name, args = {…}}")
      end
      local o = C.F(b.line, "__d.B." .. name .. "[" .. C.q(spec.fn) .. "](" .. b.line)
      for i, a in ipairs(spec.args or {}) do
        local v = type(a) == "table" and a.lit
        if type(a) == "table" and a.value then
          o = C.J(o, ", ", a.value)
        elseif type(v) == "string" then
          o = C.J(o, ", " .. C.q(v))
        elseif math.type(v) == "integer" or type(v) == "boolean" then
          o = C.J(o, ", " .. tostring(v))
        elseif type(a) == "table" and a.null then
          o = C.J(o, ", nil")
        else
          C.fail(b.at, "B1", name .. ": argument " .. i .. " is neither {lit = text, integer or Boolean} nor {value = …}")
        end
      end
      o = C.J(o, ")")
      o.call = true
      return o
    end
  }
end

-- opts: session = {names = {n = kind}} (a prompt line: names of earlier lines are fields of __s), value (the prompt's `= e`),
-- span(kind, a, z, x) (the editor: token and block spans; unknown names are not errors; after a syntax error the parse goes on
-- for the spans of the rest), tree (return the parsed tree instead of Lua)
local SERIAL = 0  -- compiles in this process: a data class's identity is serial:position
local function compile(src, opts)
  SERIAL = SERIAL + 1
  local serial = SERIAL
  local ses, lenient, sink, intry = opts.session, opts.span ~= nil, opts.span, 0
  local BLOCKS = setmetatable({}, {__index = BLOCKS})  -- this compile's blocks: ours, then the imported ones
  local starts = {1}
  for e in src:gmatch("\n()") do
    starts[#starts + 1] = e
  end
  local last, ns = 1, #starts  -- lines are asked for mostly in order: try the last one and the next first
  local function lineof(p)
    local s = starts[last]
    if s <= p then
      local n = starts[last + 1]
      if not n or p < n then
        return last
      end
      local n2 = starts[last + 2]
      if not n2 or p < n2 then
        last = last + 1
        return last
      end
    end
    local lo, hi = 1, ns
    while lo < hi do
      local m = (lo + hi + 1) // 2
      if starts[m] <= p then
        lo = m
      else
        hi = m - 1
      end
    end
    last = lo
    return lo
  end
  -- a fence that may have ended early: a later error on its line, after it, gets the fence's message
  local fencehints = {}
  -- generic: a plain syntax error (no more particular rule found it), which a later check may explain better
  local function fail(p, code, m, eof, generic)
    for _, h in ipairs(fencehints) do
      if p and p >= h.z and lineof(p) == h.line then
        p, code, m, eof, generic = h.z, "D1", h.m, nil, nil
        break
      end
    end
    error({k = "syntax", m = code and m .. " [" .. code .. "]" or m, line = lineof(p), eof = eof, code = code, pos = p, generic = generic}, 0)
  end

  local tree, value, probe, C, prologue, resetprologue = parse({
    ASHINT = ASHINT, BLOCKS = BLOCKS, F = F, ISLIST = ISLIST, J = J, KOTLINNAME = KOTLINNAME, KW = KW, OPS1 = OPS1,
    OPS2 = OPS2, OPS3 = OPS3, SHLINE = SHLINE, SHWORDS = SHWORDS, STMT0 = STMT0, concat = concat, condcmd = condcmd,
    copied = copied, exactnum = exactnum, fail = fail, fencehints = fencehints, find = find, fwriter = fwriter,
    lead = lead, lenient = lenient, libblock = libblock, lineof = lineof, match = match, opts = opts, q = q,
    rawjoin = rawjoin, ses = ses, set = set, sink = sink, src = src, starts = starts, sub = sub
  })
  if opts.tree then
    return tree or {value}
  end

  local CK, TY, STMTWORD, failline, top, tops, spilled, hoist, marks = resolve({
    ANSWER = ANSWER, BLOCKS = BLOCKS, C = C, CTXWORD = CTXWORD, ENVLIKE = ENVLIKE, HTTPOPTS = HTTPOPTS,
    ISKINDS = ISKINDS, ISLIST = ISLIST, KOTLINNAME = KOTLINNAME, KTORHINT = KTORHINT, KTORNAME = KTORNAME,
    PRELUDE = PRELUDE, PRELUDE16 = PRELUDE16, SHLINE = SHLINE, TYALIAS = TYALIAS, TYHINT = TYHINT,
    concat = concat, exactnum = exactnum, fail = fail, lenient = lenient, lineof = lineof, luaname = luaname,
    match = match, nearhint = nearhint, opts = opts, serial = serial, ses = ses, set = set, src = src,
    starts = starts, sub = sub, tree = tree, value = value
  })
  if not CK then
    return nil
  end

  return emit({
    resetprologue = resetprologue,
    ANSWER = ANSWER, ANYOPTS = ANYOPTS, ARITH = ARITH, C = C, CK = CK, F = F, HTTPOPTS = HTTPOPTS, J = J, KINDM = KINDM,
    KINDNAME = KINDNAME, KINDOPTS = KINDOPTS, KINDPROP = KINDPROP, NOSET = NOSET, NT = NT, OPTNAMES = OPTNAMES,
    PREARITY = PREARITY, PRELUDEOPTS = PRELUDEOPTS, STMTWORD = STMTWORD, TY = TY, cb = cb, concat = concat,
    exactnum = exactnum, fail = fail, failline = failline, hoist = hoist, intry = intry, joinargs = joinargs,
    lead = lead, lenient = lenient, lineof = lineof, literal = literal, litmax = litmax, luaint = luaint,
    luaname = luaname, marks = marks, nearhint = nearhint, otherhint = otherhint,
    probe = probe, prologue = prologue, q = q, ses = ses, set = set, spilled = spilled, src = src, sub = sub,
    text = text, top = top, tops = tops, tree = tree, value = value, write = write
  })
end

local function translate(src, opts)
  return compile(src, opts or {})
end
-- where an error is (spec/10 "Error messages"): its line, its column in characters (UTF-8 lead bytes, from 1, as an
-- editor counts them), and the bytes where its line starts and where it points. An error of a whole line points at
-- the line's first character that is not a blank
local function locate(src, starts, e)
  local l = e.line or 1
  local s0 = starts[l] or 1
  local p = e.pos or s0
  if p == s0 then
    p = src:match("^[ \t]*()", s0)
  end
  local col = p > s0 and select(2, src:sub(s0, p - 1):gsub("[^\128-\191]", "")) + 1 or 1
  return l, col, s0, p
end
local function linestarts(src)
  local starts = {1}
  for p in src:gmatch("\n()") do
    starts[#starts + 1] = p
  end
  return starts
end
-- the excerpt under a compile error's first line: the script's line and a caret under the column,
--   12 | val x = foo + 1
--      |         ^
-- nil when the line is not UTF-8 text. A long line is cut to the part around the column
local function excerpt(src, e)
  local l, _, s0, p = locate(src, linestarts(src), e)
  local z = (src:find("\n", s0, true) or #src + 1) - 1
  local text = src:sub(s0, z):gsub("\r$", "")
  if not utf8.len(text) then
    return nil
  end
  local a, cut = 1, p - s0
  if #text > 150 then
    a = math.max(1, cut - 60)
    while a > 1 and text:byte(a) >= 0x80 and text:byte(a) < 0xC0 do
      a = a - 1
    end
    local b = a + 140
    while b < #text and text:byte(b + 1) >= 0x80 and text:byte(b + 1) < 0xC0 do
      b = b + 1
    end
    text = (a > 1 and "…" or "") .. text:sub(a, b) .. (b < #text and "…" or "")
    cut = cut - a + 1 + (a > 1 and 3 or 0)
  end
  local before = text:sub(1, math.min(cut, #text)):gsub("[\0-\8\10-\31\127]", "?")
  local pad = before:gsub("[^\t\128-\191]", " "):gsub("[\128-\191]", "")
  local num = tostring(l)
  return "  " .. num .. " | " .. text:gsub("[\0-\8\10-\31\127]", "?") .. "\n"
    .. "  " .. (" "):rep(#num) .. " | " .. pad .. "^\n"
end
-- dialectsh --check (spec/10 "Checking a script"): every error of the names and kinds in one run, or the first syntax
-- error (the parse does not go on after one); nothing runs. -> list of {line, col (characters, from 1), m}, sorted; the
-- code when clean. opts.verify(item) checks a block's own text (sh, re, make, jq: lib/runtime.lua R.blockcheck) and
-- gives its errors as {pos = byte in src} or {line =}, each with m
local function check(src, opts)
  local o = {}
  for k, v in pairs(opts or {}) do
    o[k] = v
  end
  o.check = {}
  local ok, code = pcall(compile, src, o)
  if not ok then
    if type(code) ~= "table" or code.k ~= "syntax" then
      error(code, 0)
    end
    o.check[#o.check + 1] = code
    code = nil
  end
  local starts = linestarts(src)
  -- the blocks' own text, when the parse got through (a syntax error is the only error told)
  -- (one error a place: the script's own, as Q2's $name in jq { }, before the block's)
  if ok and o.verify and o.check.blocks then
    local taken = {}
    for _, e in ipairs(o.check) do
      if e.pos then
        taken[e.pos] = true
      end
    end
    for _, b in ipairs(o.check.blocks) do
      for _, x in ipairs(o.verify(b)) do
        if x.pos then
          local l = 1
          while starts[l + 1] and starts[l + 1] <= x.pos do
            l = l + 1
          end
          x.line = l
        end
        if not (x.pos and taken[x.pos]) then
          o.check[#o.check + 1] = x
        end
      end
    end
  end
  local out, seen = {}, {}
  -- an error of a whole line points at its first character that is not a blank; the column counts characters (UTF-8
  -- lead bytes), as an editor does
  for i, e in ipairs(o.check) do
    local l, col = locate(src, starts, e)
    local m = tostring(e.m or e.msg)
    local key = l .. ":" .. col .. ":" .. m
    if not seen[key] then
      seen[key] = true
      out[#out + 1] = {line = l, col = col, m = m, i = i}
    end
  end
  table.sort(out, function(a, b)
    if a.line ~= b.line then
      return a.line < b.line
    end
    if a.col ~= b.col then
      return a.col < b.col
    end
    return a.i < b.i
  end)
  return out, #out == 0 and code or nil
end
local function tool(src, opts)
  local t = {}
  local o = {span = function(c, a, z, x)
    t[#t + 1] = {c, a, z, x}
  end}
  for k, v in pairs(opts or {}) do
    o[k] = o[k] or v
  end
  local ok, e = pcall(compile, src, o)
  if not ok and type(e) ~= "table" then
    error(e, 0)
  end
  return t, {}, not ok and e or nil
end

-- the prompt (spec/10-dsh.md "The prompt"): a dsh statement, `= expression`, or else the body of run { }
-- names: {n = kind} of the session's earlier lines. Positions are those of the line
local HEAD = "run {"
local STMT = set"val var fun if for while try throw when"
local function linekind(src, names)
  if find(src, "^%s*=") then
    return "value"
  end
  if find(src, "^%s*:") then
    return "stmt"
  end  -- `: statement`: dsh, whatever follows
  local w, e = match(src, "^%s*([%a_][%w_]*)()")
  if not w then
    return "run"
  end
  if STMT[w] then
    return (find(src, "^=", e) and not find(src, "^==", e)) and "run" or "stmt"
  end  -- `val=1 cmd` is an assignment of run
  if w == "data" and find(src, "^%s+class%s+[%a_][%w_]*%s*%(", e) then
    return "stmt"
  end  -- `data class P(…)`: no command looks like this
  -- `sql { }`: a command word cannot be followed by these
  if BLOCKS[w] and not (BLOCKS[w].soft and names and names[w]) and (find(src, "^%s*{", e) and not find(src, "^%s*{}", e) or find(src, "^%(", e)) then
    return "stmt"
  end
  if (w == "env" or w == "args") and find(src, "^[%.%[]", e) then
    return "stmt"
  end
  -- env.X = v, the prelude's names: no command is named env.X
  -- a member form after NAME. (script.dir, http.get(u)); script.sh arg and http.server 8000 stay commands
  if PRELUDE16[w] and not (names and names[w]) and (find(src, "^%(", e) or find(src, "^%.[%a_][%w_]*%s*[(%[.=]", e) or find(src, "^%.[%a_][%w_]*%s*$", e)) then
    return "stmt"
  end
  if not (names and names[w]) then
    return "run"
  end
  if find(src, "^[%.%[(]", e) or find(src, "^%?%.", e) or (find(src, "^[+-][+-]", e) and sub(src, e, e) == sub(src, e + 1,
    e + 1) and not find(src, "^..[^%s;]", e)) then
    return "stmt"
  end
  local sp, op = match(src, "^(%s*)([-+*/%%]?=)", e)  -- `x = 1` is dsh; `X=1 cmd` stays an assignment of run
  if op and not find(src, "^%s*==", e) and not (op == "=" and sp == "") then
    return "stmt"
  end
  return "run"
end
local function value(src)
  return (src:gsub("^(%s*)=", "%1 "))
end  -- same length, so positions stay
-- the dsh text of a line of kind k: the leading `=` or `:` blanked (same length)
local function dshtext(src, k)
  if k == "value" then
    return value(src)
  end
  if k == "stmt" then
    return (src:gsub("^(%s*):", "%1 "))
  end
  return src
end
local function runline(src, opts)
  return translate(HEAD .. src .. "\n}", opts)
end
local function runtool(src, opts)
  local ev, soft, err = tool(HEAD .. src .. "\n}", opts)
  local o, n = {{"open", 1, 0}}, #HEAD
  for _, x in ipairs(ev) do
    local a, z = x[2] - n, x[3] - n
    if a >= 1 and a <= #src then
      o[#o + 1] = {x[1], a, math.min(z, #src), x[4]}
    end
  end
  if err and err.pos then
    err.pos = err.pos - n
    if err.pos < 1 then
      err.pos = 1
    end
    if err.pos > #src then
      err.eof = err.eof or err.code == "E1"
    end
  end
  return o, soft, err
end
-- a prompt line -> Lua text, its kind, the names it declares ({n = kind}) | raises as translate
-- params: the parameter names of the session's functions (for named arguments on later lines)
local function promptline(src, names, params)
  local k = linekind(src, names)
  local o = {session = {names = names or {}, params = params}}
  if k == "run" then
    return (runline(src, o)), k, {}, {}
  end
  if k == "value" then
    o.value = true
  elseif k == "stmt" and not find(src, "^%s*:") then
    o.probe = true
  end
  src = dshtext(src, k)
  return (translate(src, o)), k, o.declared or {}, o.params or {}
end
-- spans of a prompt line; a statement also gets the error of a strict compile (unknown names)
local function prompttool(src, names, params)
  local k = linekind(src, names)
  local o = {session = {names = names or {}, params = params}}
  if k == "run" then
    return runtool(src, o)
  end
  if k == "value" then
    o.value = true
  end
  src = dshtext(src, k)
  local ev, soft, err = tool(src, o)
  if not err then
    local ok, e = pcall(translate, src, {session = o.session, value = o.value})
    if not ok and type(e) == "table" then
      err = e
    end
  end
  return ev, soft, err, k
end

return {
  program = true, chunk = true, environment = "dsh", translate = translate, check = check, tool = tool, keywords = KW, runline = runline, runtool = runtool,
  kinds = KINDM, kindopts = KINDOPTS, optnames = OPTNAMES, linekind = linekind, dshtext = dshtext, promptline = promptline,
    prompttool = prompttool, prelude = PRELUDE, blocks = BLOCKS, luaname = luaname,
  tree = function(src, opts)
    local o = {tree = true}
    for k, v in pairs(opts or {}) do
      o[k] = v
    end
    return compile(src, o)
  end,
  units = function(src, opts)
    local done
    return function()
      if done then
        return nil
      end
      done = true
      local ok, r = pcall(translate, src, opts)
      if ok then
        return r
      end
      if type(r) == "table" and r.k == "syntax" and r.line and not r.col then
        r.col = select(2, locate(src, linestarts(src), r))
        r.excerpt = excerpt(src, r)
      end
      error(r, 0)
    end
  end,
  -- FILE:LINE:COLUMN: MESSAGE [Dn], as --check says it, then the excerpt
  message = function(e)
    local at = e.line and e.line .. (e.col and ":" .. e.col or "") .. ": " or ""
    return (e.name and e.name .. ":" or "") .. at .. tostring(e.m or e.msg) .. "\n" .. (e.excerpt or "")
  end,
}
