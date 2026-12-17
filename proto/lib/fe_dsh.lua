-- SPDX-License-Identifier: MIT
-- dsh frontend: Kotlin/Groovy-style script language -> Lua 5.4 text, one output line per source line. MIT
-- Pure compiler (no R, vp, io). Language: spec/10-dsh.md. Commands only inside blocks (run { }, sh { }, sql { } …).
-- Three phases over one parse (spec/10 "Sublanguage blocks"): the text is parsed once into a tree whose
-- nodes keep their source positions (k = kind, at = position, l = line); names are resolved over the tree (scopes,
-- top-level functions known everywhere, what they use for hoisting); then fragments are emitted, lists of {line, text},
-- and the writer puts each piece on its source line.
local sub, find, match, rep, concat = string.sub, string.find, string.match, string.rep, table.concat
-- a literal with a point or an exponent as dsh's exact number: an integer, {p, q} for a fraction (reduced; a Rational
-- box of lib/rt/dshcore.lua, made once per chunk: __Q), or nil when it does not fit
local NT = require("numtext")                  -- the reader s.toRational() uses too (lib/pure/numtext.lua)
local function exactnum(t)
  -- "-" before the digits: -2^63 written with a point or an exponent (the parser joins the minus to that literal only)
  local neg = t:sub(1, 1) == "-" if neg then t = t:sub(2) end
  local ip, fr, ex = t:match("^(%d*)%.?(%d*)[eE]?([+-]?%d*)$") if not ip then return nil end
  local p, q = NT.decimal(ip, fr, ex, neg) if not p then return nil end
  if neg then if p == math.mininteger and q == 1 then return p end return nil end
  if p == 0 then return 0 end
  if q == 1 then return p end
  return {p, q} end
-- the text of an integer literal in Lua: -2^63 has no magnitude Lua's reader takes (it would read a Double)
local function luaint(v) if v == "-9223372036854775808" then return "(-9223372036854775807 - 1)" end return v:find("^%-") and "(" .. v .. ")" or v end
-- the magnitude of an integer literal, exact (an Int), for folding sums of literals; -2^63 or a Double: math.huge (no folding)
local function litmax(n) if math.type(n) ~= "integer" or n == math.mininteger then return math.huge end return n < 0 and -n or n end
local CHUNK = 50                                -- values per literal call (even: maps are key, value)
local function set(s) local t = {} for w in s:gmatch("%S+") do t[w] = true end return t end
local ANSWER = set"text lines stream status ok result"   -- the methods of a command block that give its answer
-- what a block's value is, when the block says (b.kind), and the methods of those kinds: a method that cannot exist is an
-- error before the script runs (redesign/sublanguages.md 3). Kept equal to the runtime's tables by t/dsh/blocks.lua.
local ANY = "toString toJson let also"
local KINDM = {
  string = set(ANY .. " prependIndent zstd gzip parseCsv parseCsvRows toEpoch toEpochLocal toRational lastIndexOf bytes toBytes fromHex reversed contains endsWith format indexOf isBlank isEmpty isNotEmpty lines lowercase padEnd padStart parseJson repeat replace replaceFirst split startsWith substring substringBefore substringAfter substringBeforeLast substringAfterLast toRegex compareTo matches toLong toDoubleOrNull isNotBlank isNullOrEmpty isNullOrBlank ifEmpty ifBlank toList first last trimStart trimEnd removePrefix removeSuffix removeSurrounding take drop takeLast dropLast toDouble toInt toIntOrNull trim uppercase toBase64 toBase64Url fromBase64 fromBase64Url toHex crc32 parseJsonLines md5 sha1 sha256 sha512"),
  list = set(ANY .. " toCsv isEmpty isNotEmpty first last firstOrNull get add addAll removeAt removeLast clear contains indexOf map mapIndexed filter forEach forEachIndexed any all count find sum sumOf max min maxBy minBy joinToString sortedDescending sortedByDescending groupBy associateBy associateWith fold reduce flatMap flatten zip none partition chunked mapNotNull filterNotNull filterNot associate remove removeAll removeIf retainAll slice plus minus toMutableList takeLast dropLast getOrNull subList windowed asSequence distinctBy average maxOrNull minOrNull maxByOrNull minByOrNull isNullOrEmpty ifEmpty reversed sorted sortedBy take drop withIndex toList distinct random shuffled shuffle sortedWith sortWith sort sortBy sortDescending toJsonLines"),
  regex = set(ANY .. " find findAll containsMatchIn matches replace replaceFirst split"),
  integer = set(ANY .. " compareTo toInt toDouble toLong roundToInt roundToLong coerceIn coerceAtLeast coerceAtMost floorDiv mod decimal utcText localText offsetText"), Boolean = set(ANY)}
-- structured documents and sel (spec/16 §7): string and list members, and the query kind's methods
for n in ("parseYaml parseYamlAll parseToml parseIni parseXml yamlSet tomlSet jsonSet toQuery"):gmatch("%S+") do KINDM.string[n] = true end
KINDM.list.toYaml, KINDM.list.toYamlAll = true, true
KINDM.query = set(ANY .. " findAll get getOrNull set update delete")
-- properties, for the hint when one is called
local KINDPROP = {string = set"length byteLength", list = set"size lastIndex indices"}
-- the named options of methods of a known kind (spec/16 L1), as lib/rt/dshcore.lua M.OPTS declares them
local KINDOPTS = {list = {joinToString = {"separator", "prefix", "postfix"}, toJson = {"indent"}}, string = {toJson = {"indent"}, zstd = {"level", "ultra"}, gzip = {"level"}}, map = {toJson = {"indent"}},
  integer = {toJson = {"indent"}}, Boolean = {toJson = {"indent"}}, regex = {toJson = {"indent"}}}
-- every method name that takes options on some kind (a Sequence's joinToString too): a named argument on another is D8
local OPTNAMES = {joinToString = true, toJson = true}
for n in ("toYaml toYamlAll toToml toXml set yamlSet parseYaml parseYamlAll"):gmatch("%S+") do OPTNAMES[n] = true end
KINDOPTS.list.toYaml, KINDOPTS.list.toYamlAll, KINDOPTS.map.toYaml, KINDOPTS.map.toToml = {"lossy"}, {"lossy"}, {"lossy"}, {"lossy"}
KINDOPTS.string.yamlSet, KINDOPTS.string.parseYaml, KINDOPTS.string.parseYamlAll = {"document"}, {"leadingZero"}, {"leadingZero"}
KINDOPTS.string.parseCsv, KINDOPTS.string.parseCsvRows, KINDOPTS.list.toCsv = {"sep"}, {"sep"}, {"sep"}
OPTNAMES.parseCsv, OPTNAMES.parseCsvRows, OPTNAMES.toCsv = true, true, true
KINDOPTS.query = {set = {"create"}, toJson = {"indent"}}
-- the options of File (lib/pure/dfile.lua), its class and of Bytes' codecs (lib/pure/dbytes.lua)
for n in ("readText readJson readJsonLines readYaml readYamlAll readToml readIni readXml readBytes readLines lines lineSequence writeText writeBytes writeLines useWriter stat setLastModified copyTo moveTo copyRecursively walk zstdTo unzstdTo gzipTo gunzipTo createTemp createTempDir withTempDir zstd gzip unzstd gunzip"):gmatch("%S+") do OPTNAMES[n] = true end
-- the options of http and its clients (lib/pure/dnet.lua)
for n in ("get post put patch delete head options request client"):gmatch("%S+") do OPTNAMES[n] = true end
-- the option names of the prelude's http (as lib/pure/dnet.lua's OPTS and COPTS): checked when the script is compiled
local HTTPOPTS = {} do
  local req = {"query", "headers", "body", "json", "form", "contentType", "accept", "bearer", "basic", "expectSuccess", "followRedirects", "timeout", "connectTimeout", "idleTimeout", "maxSize", "maxRedirects", "retries", "caFile", "insecure", "compressed"}
  for n in ("get post put patch delete head options request"):gmatch("%S+") do HTTPOPTS[n] = req end
  HTTPOPTS.client = {"baseUrl", "headers", "accept", "bearer", "basic", "expectSuccess", "followRedirects", "timeout", "connectTimeout", "idleTimeout", "maxSize", "maxRedirects", "retries", "caFile", "insecure", "compressed"} end
local OTHERNAME = {list = {collect = "map { }", getOrElse = "getOrNull(i) ?: default", groupingBy = "groupBy { … } (then .mapValues { k, v -> v.size } for counts)", findAll = "filter { }", inject = "fold(start) { }", each = "forEach { }", eachWithIndex = "forEachIndexed { i, x -> }",
    every = "all { }", append = "add(x)", extend = "addAll(l)", pop = "removeLast() or removeAt(i)", push = "add(x)", includes = "contains(x), or x in xs", some = "any { }", concat = "xs + other", findIndex = "indexOfFirst { }", unshift = "add(0, x)", shift = "removeAt(0)", slice = "subList(a, b), or drop(n) / take(n)", index = "indexOf(x)", thenBy = "sortedBy { [first key, second key] }; a descending text key: sort twice, the other key first (sorts are stable): sortedBy { it.name }.sortedByDescending { it.dept }; a descending number: sortedBy { [it.dept, -it.n] }", thenByDescending = "sortedBy { [first key, second key] }; a descending text key: sort twice, the other key first (sorts are stable): sortedBy { it.name }.sortedByDescending { it.dept }; a descending number: sortedBy { [it.dept, -it.n] }", unique = "distinct()", join = "joinToString(sep)", collectEntries = "associateWith { } or associateBy { }", maxOf = "map { … }.max(), or maxBy { … } for the element", minOf = "map { … }.min(), or minBy { … } for the element"},
  string = {lineSequence = "lines() (a list; a File and stdin have lineSequence())", startswith = "startsWith(s)", endswith = "endsWith(s)", lower = "lowercase()", upper = "uppercase()", strip = "trim(), or removeSurrounding(s)", lstrip = "trimStart(), or removePrefix(s) for a given start", rstrip = "trimEnd(), or removeSuffix(s) for a given ending", replaceAll = "replace(re { … }, to); replace(text, to) takes text, as Java's replace", toInstant = "s.toEpoch() (ISO 8601 with a zone)", strptime = "s.toEpoch(\"%d/%b/%Y:%H:%M:%S %z\") with a zone field, s.toEpochLocal(pattern) for local time", toRationalOrNull = "try { s.toRational() } catch (e) { null }, or s.toDoubleOrNull() for a Double", toEpochSecond = "s.toEpoch()",
    join = "xs.joinToString(sep), on the list", find = "indexOf(s)", tokenize = "split(sep)", padLeft = "padStart(n)", padRight = "padEnd(n)", execute = "run { … }", toUpperCase = "uppercase()", toLowerCase = "lowercase()", includes = "contains(s)", charAt = "s[i]", trimIndent = "a \"\"\"…\"\"\" string already drops the common indentation", localeCompare = "compareTo(s), or a < b (by code point)", slice = "substring(a, b)", toInteger = "toInt()"},
  number = {pow = "pow(x, n)", toEpochSecond = "the number is the seconds already; text to seconds is s.toEpoch()", format = "\"%.2f\".format(x) for a number; for a time t.utcText(\"%Y-%m-%d\")", abs = "abs(x)", toInteger = "toInt()", toFixed = "\"%.2f\".format(x), or x.decimal(2)", toRational = "x.decimal(n): a Double rounded to n places, exact", toBigDecimal = "x.decimal(n): a Double rounded to n places, exact"},
  map = {items = "for ((k, v) in m), or m.entries", toList = "entries (a list of [key: k, value: v])", keySet = "keys (a list)", entrySet = "entries", containsValue = "values.contains(v)", maxByOrNull = "m.entries.maxByOrNull { it.value }", minByOrNull = "m.entries.minByOrNull { it.value }", maxBy = "m.entries.maxBy { it.value }", minBy = "m.entries.minBy { it.value }", each = "forEach { k, v -> }", collect = "map { k, v -> }", findAll = "filter { k, v -> }", sort = "m.keys.sorted() (maps keep their order of insertion)"}}
do -- the same as lib/rt/dshcore.lua: Char methods (dsh has no Char: a character is a one-character string), equals, missing collection names
  local NOCHAR = "dialectsh script has no Char type: a character is a one-character string"
  local S, L, N, Mp = OTHERNAME.string, OTHERNAME.list, OTHERNAME.number, OTHERNAME.map
  S.toBigDecimal = "toRational() (exact), or toDouble()" S.isInteger = "toIntOrNull() != null" S.isNumber = "toDoubleOrNull() != null"
  L.collectEntries = "associate { [key, value] } (a two-element list for each element)"
  S.code = "c.bytes() for the UTF-8 bytes (an ASCII character's code: c.bytes()[0]), and \"%c\".format(n) for the character of a code (" .. NOCHAR .. ")"
  S.isDigit = "c.matches(re { [0-9] })" S.isLetter = "c.matches(re { \\p{L} })" S.isLetterOrDigit = "c.matches(re { [\\p{L}\\p{N}] })"
  S.isUpperCase = "c.matches(re { \\p{Lu} })" S.isLowerCase = "c.matches(re { \\p{Ll} })" S.isWhitespace = "c.isBlank()" S.digitToInt = "c.toInt()"
  S.equals = "a == b (for ignoreCase: a.lowercase() == b.lowercase())" S.map = "toList().map { } (a list of one-character strings)"
  S.filter = "toList().filter { }.joinToString(\"\")" S.count = "toList().count { }" S.all = "toList().all { }" S.any = "toList().any { }"
  S.replaceFirstChar = "s.take(1).uppercase() + s.drop(1)" S.capitalize = S.replaceFirstChar S.toCharArray = "toList() (one-character strings)"
  N.toChar = "\"%c\".format(n) (" .. NOCHAR .. ")" N.equals = "a == b"
  L.equals = "a == b" L.zipWithNext = "windowed(2) (lists of two)" L.foldRight = "reversed().fold(start) { acc, x -> … }"
  L.filterIndexed = "indices.filter { p(it, xs[it]) }.map { xs[it] }" L.single = "first(), after assert(xs.size == 1)"
  L.takeWhile = "a loop that breaks: for (x in xs) { if (!p(x)) break; out.add(x) }" L.dropWhile = "drop(xs.indices.firstOrNull { !p(xs[it]) } ?: xs.size)"
  Mp.equals = "a == b" Mp.any = "entries.any { }" Mp.all = "entries.all { }" Mp.none = "entries.none { }" Mp.filterKeys = "filter { k, v -> p(k) }" Mp.filterValues = "filter { k, v -> p(v) }"
end
OTHERNAME.number.intdiv = "a div b (integer division toward zero, as Groovy's intdiv); a.floorDiv(b) rounds down"
OTHERNAME.number.div = "a div b (an operator, as until is), or a / b for the exact quotient"
-- "; did you mean 'x'?" for a name close to one in t (a set or a list), else nil
local SUGGEST = require("suggest")
local function nearhint(t, w) local n = SUGGEST.near(w, t) return n and "; did you mean '" .. n .. "'?" end
local function otherhint(kind, m) local t = OTHERNAME[kind == "integer" and "number" or kind] return t and t[m] and "; dialectsh script says " .. t[m] end
local ASHINT = "dialectsh script has no 'as': x.toInt(), x.toDouble() or x.toString() convert, and 'is' tests"
local NOSET = "; dialectsh script has no sets: distinct() drops repeats, and a map's keys are a set"
local KINDNAME = setmetatable({string = "a string", list = "a list", regex = "a regex", integer = "an integer", Boolean = "a Boolean", query = "a Query"},
  {__index = function(_, k) return "a " .. tostring(k) end})
OTHERNAME.query = {find = "getOrNull(doc) for one match, findAll(doc) for all", first = "findAll(doc).firstOrNull() (or get(doc) for exactly one)",
  firstOrNull = "getOrNull(doc)", findall = "findAll(doc)", exists = "getOrNull(doc) != null", all = "findAll(doc)", select = "findAll(doc)", remove = "delete(doc)", put = "set(doc, v)"}
-- `is`: the built-in kinds; a data class name is the other kind of right side
local ISKINDS = set"String Int Rational Double Number Boolean List Map Range Function Error CommandFailure ParseFailure IOFailure HttpFailure Timeout Cancelled Deferred Response Bytes Sequence File Table TableStream Row Any"
ISKINDS.XmlNode, ISKINDS.Query, ISKINDS.DateTime = true, true, true
local ISLIST = "String, Int, Rational, Double, Number, Boolean, List, Map, Range, Function, Error, CommandFailure, ParseFailure, IOFailure, HttpFailure, Timeout, Cancelled, Deferred, Response, Bytes, Sequence, File, Table, TableStream, Row, Any"
-- declared types: Kotlin's names for dsh's kinds, and hints for the ones dsh has not
local TYALIAS = {Long = "Int", MutableList = "List", ArrayList = "List", MutableMap = "Map", HashMap = "Map", LinkedHashMap = "Map", Unit = "Unit"}
for n in ISLIST:gmatch("[%a]+") do TYALIAS[n] = TYALIAS[n] or n end
TYALIAS.XmlNode, TYALIAS.Query, TYALIAS.DateTime = "XmlNode", "Query", "DateTime"
TYALIAS.Table, TYALIAS.TableStream, TYALIAS.Row = "Table", "TableStream", "Row"
local TYHINT = {Char = "a character is a one-character String", Float = "write Double (one floating type)", Short = "write Int", Byte = "write Int (Bytes for binary data)",
  Set = "there are no sets: a List with distinct(), or a map's keys", MutableSet = "there are no sets: a List with distinct(), or a map's keys", HashSet = "there are no sets: a List with distinct(), or a map's keys",
  Array = "write List<T>", IntArray = "write List<Int>", Pair = "a pair is a List of two", Triple = "a triple is a List of three", Nothing = "a function that never returns needs no type", Object = "write Any"}
local CTXWORD = {tryexpr = "a try used as a value", ifexpr = "an if used as a value", when = "a when used as a value", finally = "a finally", try = "a try", lambda = "a lambda"}
local KW = set"val var fun if else while for in return break continue true false null try catch finally throw do when class object is this super typealias interface"
local LUAKW = set"_ENV and break do else elseif end false for function goto if in local nil not or repeat return then true until while"
local BLOCKS = {}                                -- block languages: name -> {args, methods, parse(C, b), lower(C, b, node, chain)}
for _, n in ipairs(require("blocks")) do BLOCKS[n] = assert(require(n).block, n .. ": not a block language") end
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
local LIBOPTS = {{readText = {"maxSize"}, readJson = {"maxSize"}, readJsonLines = {"maxSize"}, readYaml = {"maxSize", "leadingZero"}, readYamlAll = {"maxSize", "leadingZero"}, readToml = {"maxSize"}, readIni = {"maxSize"}, readXml = {"maxSize"},
  readBytes = {"maxSize"}, readLines = {"maxSize"}, lines = {"maxSize"}, lineSequence = {"codec"}, writeText = {"atomic", "durable"}, writeBytes = {"atomic", "durable"}, writeLines = {"atomic", "durable"},
  useWriter = {"atomic", "durable", "level", "codec", "append"}, stat = {"follow"}, setLastModified = {"ns"}, copyTo = {"overwrite"}, moveTo = {"overwrite"}, copyRecursively = {"overwrite"}, walk = {"maxDepth", "followLinks", "bottomUp", "type"},
  zstdTo = {"level", "ultra", "overwrite"}, unzstdTo = {"maxSize", "maxWindow", "overwrite"}, gzipTo = {"level", "overwrite"}, gunzipTo = {"maxSize", "overwrite"},
  saveTo = {"overwrite"}, createTemp = {"prefix", "suffix", "dir"}, createTempDir = {"prefix", "dir"}, withTempDir = {"prefix"}},
  {zstd = {"level", "ultra"}, gzip = {"level"}, unzstd = {"maxSize", "maxWindow"}, gunzip = {"maxSize"}}, {joinToString = {"separator", "prefix", "postfix"}}, {toXml = {"indent"}}}
-- tables (spec/16 §15, lib/pure/dtable.lua): the options of the Table class, of Table and TableStream, and of the
-- readers on File and Sequence; kept the same by hand
do local CSVO, TSVO = {"sep", "header", "columns", "types"}, {"header", "columns", "types"}
  local T = {of = {"types"}, fromCsv = CSVO, fromTsv = TSVO, fromJsonLines = {"columns"}, ls = {"path", "all", "long"}, walk = {"path", "maxDepth", "type"}, ps = {"long"},
    readCsvTable = CSVO, readTsvTable = TSVO, readJsonLinesTable = {"columns"},
    csvStream = {"codec", "sep", "header", "columns", "types"}, tsvStream = {"codec", "header", "columns", "types"}, jsonLinesStream = {"codec", "columns"},
    toCsv = {"header", "sep"}, toTsv = {"header"}, writeCsv = {"header", "sep"}, writeTsv = {"header"}, csvLines = {"header", "sep"}, tsvLines = {"header"},
    toSqlite = {"ifExists"}, join = {"otherKey"}, leftJoin = {"otherKey"}, rightJoin = {"otherKey"}, fullJoin = {"otherKey"}, toTable = {"types"}, toStream = {"types"}, map = {"columns"}}
  LIBOPTS[#LIBOPTS + 1] = T
  for n in pairs(T) do OPTNAMES[n] = true end end
-- every option name a method takes on some receiver: on a receiver the compiler cannot know, a name outside this
-- union is D8 at compile time (e.g. File("x").copyTo("y", overwrit = true)); the runtime checks the rest
local ANYOPTS = {}
do local function add(t) for m, l in pairs(t) do local u = ANYOPTS[m] or {} ANYOPTS[m] = u for _, n in ipairs(l) do if not u[n] then u[n] = true u[#u + 1] = n end end end end
  local ks = {} for k in pairs(KINDOPTS) do ks[#ks + 1] = k end table.sort(ks)
  for _, k in ipairs(ks) do add(KINDOPTS[k]) end
  for _, t in ipairs(LIBOPTS) do add(t) end
  add(HTTPOPTS) end
local PRELUDE = set"println print eprintln eprint urlEncode urlDecode isTty readSecret onExit env args exit sqlite glob sleep task watch test assert abs min max pow ln now repeat waitAny stdin"
-- the prelude objects and functions of spec/16 (L5); most are stubs until their package. A command line at the prompt
-- that starts with one of them directly followed by '.' or '(' is dsh (rule 3), as env and args are
local PRELUDE16 = set"File Bytes http Random SecureRandom math script uuid uuid7 digest hmac async awaitAll scope withTimeout stdout stderr Table"
for n in pairs(PRELUDE16) do PRELUDE[n] = true end
PRELUDE.XmlNode, PRELUDE.DateTime = true, true
-- names a Kotlin user writes that dsh spells otherwise: the hint of their D5
-- the prelude's functions: more arguments are D8 (min/max have their own)
local PREARITY = {uuid = 0, uuid7 = 0, urlEncode = 1, urlDecode = 1, isTty = 1, readSecret = 1, abs = 1, pow = 2, ln = 1, now = 0, waitAny = 1, sleep = 1, onExit = 1, glob = 1, exit = 1, assert = 2, ["repeat"] = 2}
-- Kotlin's views write through (xs.subList(0, 2).clear(), m.keys.remove(k)); dsh's subList, keys, values and entries are
-- new lists, so a change made to one at once is lost: D31 names the way to change the list or map itself
local MUTATES = {add = true, addAll = true, remove = true, removeAll = true, removeIf = true, retainAll = true, removeAt = true, removeLast = true, removeFirst = true, clear = true, set = true, sort = true, sortBy = true, sortByDescending = true, reverse = true, shuffle = true, fill = true}
local VIEWS = {keys = "m.remove(k)", values = "m.remove(k) for its key, or m[k] = …", entries = "m.remove(k), or m[k] = …"}
local function copied(o, m)
  if not MUTATES[m] then return end
  if o.k == "mcall" and o.m == "subList" then
    return "subList(a, b) gives a new list, so ." .. m .. "() would change only that copy (in Kotlin it is a view of the list); change the list itself: xs.removeAt(i), xs[i] = …, or make a new one: xs.take(a) + xs.drop(b)" end
  if o.k == "get" and VIEWS[o.m] then
    return "." .. o.m .. " gives a new list, so ." .. m .. "() would change only that copy, not the map (in Kotlin it is a view of the map); change the map: " .. VIEWS[o.m] end end
local KOTLINNAME = {}
-- Java's names
for n in ("LocalDate LocalDateTime LocalTime Instant Duration ZonedDateTime DateTimeFormatter"):gmatch("%S+") do KOTLINNAME[n] = "a time in dialectsh script is a number of seconds since 1970 UTC: now(), \"2026-11-29T10:15:00Z\".toEpoch(), t.utcText(\"%Y-%m-%d\"), t.localText(); a duration is a difference of seconds" end
KOTLINNAME.Optional = "a value that may be missing is null in dialectsh script: x ?: default, x?.let { … }"
KOTLINNAME.Files = "files are Files: File(p).readText(), File(p).lineSequence(), File(p).writeText(s), File(p).copyTo(q)"
KOTLINNAME.Path, KOTLINNAME.Paths = "dialectsh script has no Path: File(p) is the path and its IO, File(\"a\") / \"b\" joins", "dialectsh script has no Path: File(p) is the path and its IO, File(\"a\") / \"b\" joins"
KOTLINNAME.Integer = "s.toInt() reads an integer (toIntOrNull() gives null for bad text); the largest integer is 9223372036854775807"
KOTLINNAME.switch = "dialectsh script's switch is when (x) { 1 -> … ; in 2..3 -> … ; else -> … }"
-- $HOME, $PATH: an upper-case name that is not declared is most likely the environment
local STMT0 = set"val var fun if else for while do try catch finally return throw when in is as"
local SHWORDS = set"ls echo cat grep cd rm mkdir cp mv find git make curl wc head tail sort touch chmod tar sed awk printf test"   -- commands written as code
-- more commands a line of shell starts with: with SHWORDS, a line "head -n 5 app.log" is told as a command (blind test 171)
local SHMORE = set"uniq cut tr du df jq xargs diff cmp tee nl paste comm basename dirname realpath readlink ln stat gzip gunzip zcat xz unzip zip sha256sum md5sum seq pwd rmdir rsync ssh scp wget python3 python node npm cargo docker kubectl tac rev fold column split csplit od xxd hexdump strings ps pgrep pkill du sqlite3 ip ping"
-- a line that looks like a shell command (a command's name, then a word, an option or a path): the run { } it wants, else nil
local function SHLINE(src, at)
  local w, rest = match(src, "^([%a_][%w_]*)[ \t]+([^\n]*)", at)
  if not w then w, rest = match(src, "^([%a_][%w_]*)[ \t]*\n", at) or match(src, "^([%a_][%w_]*)[ \t]*$", at), "" end
  if not w or not (SHWORDS[w] or SHMORE[w]) then return end
  if rest ~= "" and not match(rest, "^[%-+%w_%./~\"'$*]") then return end
  if match(rest, "^[%w_]+%s*[=(]") or match(rest, "^in%s") then return end
  for _, d in ipairs{"val%s+" .. w .. "[^%w_]", "var%s+" .. w .. "[^%w_]", "fun%s+" .. w .. "[^%w_]", "for%s*%(%s*" .. w .. "[^%w_]", "{%s*" .. w .. "%s*%->"} do if find(src, d) then return end end
  local line = (w .. (rest ~= "" and " " .. rest or "")):gsub("%s+$", "")
  if #line > 60 then line = (match(sub(line, 1, 58), "^(.*%S)%s") or sub(line, 1, 57)) .. " …" end
  return "this looks like a shell command; write run { " .. line .. " }" end
local function ENVLIKE(n) return match(n, "^%u[%u%d_]+$") and "; the environment is env." .. n .. " (in a command ${env." .. n .. "})"
  or SHWORDS[n] and "; a command in dialectsh script is run { " .. n .. " … }" or "" end
for n in ("listOf mutableListOf arrayListOf emptyList arrayOf"):gmatch("%S+") do KOTLINNAME[n] = "a list is written [1, 2] (or [] when empty), and can always be changed" end
for n in ("mapOf mutableMapOf hashMapOf linkedMapOf emptyMap"):gmatch("%S+") do KOTLINNAME[n] = "a map is written [a: 1, \"b c\": 2] (or [:] when empty), and can always be changed" end
for n in ("setOf mutableSetOf hashSetOf emptySet"):gmatch("%S+") do KOTLINNAME[n] = "dialectsh script has no sets: a list with .distinct(), or the keys of a map" end
KOTLINNAME.maxOf, KOTLINNAME.minOf = "write max(a, b), or xs.max() for a list", "write min(a, b), or xs.min() for a list"
KOTLINNAME.Pair, KOTLINNAME.Triple = "dialectsh script has no pairs: a list [a, b] destructures as val (x, y) = …", "a list [a, b, c] destructures as val (x, y, z) = …"
KOTLINNAME.error = "write throw \"message\""
KOTLINNAME.fail, KOTLINNAME.die = KOTLINNAME.error, KOTLINNAME.error
KOTLINNAME.require, KOTLINNAME.check = "write assert(condition, \"message\")", "write assert(condition, \"message\")"
KOTLINNAME.readLine = "the script's own input is stdin: for (line in stdin) { … } as it comes, stdin.text() all of it; a command's lines: run { … }.lines()"
KOTLINNAME.File = "a file is File(path): readText(), lineSequence(), writeText(s), listFiles(), walk()"
KOTLINNAME.parseInt, KOTLINNAME.parseFloat, KOTLINNAME.Number = "write s.toInt() (digits and a sign only)", "write s.toDouble(), or s.toRational() for an exact number", "write s.toRational() (exact), s.toInt() or s.toDouble()"
KOTLINNAME.sprintf, KOTLINNAME.printf = "write \"%-20s %5d\".format(a, b)", "write print(\"%-20s %5d\\n\".format(a, b)); a command is run { printf … }"
KOTLINNAME.console, KOTLINNAME.JSON = "write println(…), or eprintln(…) for standard error", "text to a value is s.parseJson(), a value to text x.toJson()"
KOTLINNAME.Object, KOTLINNAME.Promise = "a map has m.keys, m.values and m.entries", "jobs run side by side: val j = run { … }.start(), then j.wait() or waitAny(jobs)"
KOTLINNAME.Math = "abs, min, max, pow and ln are in the prelude: max(a, b); the rest is in math: math.sqrt(x), math.PI"
KOTLINNAME.log = "write ln(x), math.log10(x) or math.log2(x); ln(x) / ln(b) for base b"
KOTLINNAME.Thread = "sleep(seconds) pauses the script: sleep(0.25) for 250 ms"
for n in ("launch runBlocking coroutineScope supervisorScope GlobalScope Dispatchers delay withTimeoutOrNull awaitAny Channel Flow flow actor produce"):gmatch("%S+") do KOTLINNAME[n] = "async tasks in dsh are async { }, t.await(), awaitAll(…), scope(limit = n) { }, withTimeout(s) { } and sleep(s); no threads, channels or flows" end
KOTLINNAME.with = "dialectsh script has no receiver scopes: with(x) { … } is x.let { … } with the value named it (it.size, not size)"
KOTLINNAME.withTimeoutOrNull = "write try { withTimeout(s) { … } } catch (e: Timeout) { null }"
-- Ktor's request builder (spec/16 §5.2): the block of http.get receives the response; request settings are options
-- given only to a name unknown inside the trailing lambda of an http verb: url and headers are common names
local KTORNAME = set"setBody parameter header headers bearerAuth basicAuth contentType url method timeout"
local KTORHINT = "if this is Ktor's request builder: the block of http.get(u) { r -> … } receives the response; request settings are options: http.post(u, headers = [\"X-A\": \"1\"], body = …, query = [a: 1], bearer = t, basic = [user, password], contentType = …)"
KOTLINNAME.System = "System.out.println(x) is println(x); env[\"NAME\"] reads the environment, exit(n) ends the script, now() gives the time (seconds since 1970, exact)"
KOTLINNAME.String = "for String.format write \"%d\".format(x); for String.valueOf, x.toString()"
KOTLINNAME.StringBuilder = "build a list and joinToString(\"\"), or add to a var string with +="
KOTLINNAME.Int = "a type name stands only after ':' and 'is'; integers are 64-bit (the largest is 9223372036854775807), and numbers are exact (1 / 3 is a fraction)"
KOTLINNAME.Long = KOTLINNAME.Int
for n in ("Exception RuntimeException IllegalStateException IllegalArgumentException Error Throwable"):gmatch("%S+") do KOTLINNAME[n] = "write throw \"message\" (any value can be thrown; catch (e) gets it as e.message)" end
for n in ("readText readLines writeText appendText readBytes"):gmatch("%S+") do KOTLINNAME[n] = "a file's methods are on a File: File(path)." .. n .. "(…)" end
for n in ("useLines forEachLine bufferedReader"):gmatch("%S+") do KOTLINNAME[n] = "a file's lines are File(path).lineSequence(), a lazy Sequence (filter, map, count…) that closes itself" end
KOTLINNAME.trap = "onExit { } runs at the end of the script, also after a signal" KOTLINNAME.set = "a failing command already stops the script (sh's set -e); .ok() or .allow() for one that may fail"
KOTLINNAME.compareBy = "sortedBy { [first key, second key] } sorts by several keys"
KOTLINNAME.compareByDescending = "sortedBy { [first key, second key] }; a descending text key: sort twice, the other key first (sorts are stable): sortedBy { it.name }.sortedByDescending { it.dept }; a descending number: sortedBy { [it.dept, -it.n] }"
-- Python's names
for n, h in pairs{len = "write xs.size for a list or map, s.length for a string", range = "write 0 until n (or a..b)", str = "write x.toString() or \"$x\"",
  int = "write s.toInt()", float = "write s.toDouble()", None = "write null", True = "write true", False = "write false", sorted = "write xs.sorted()", enumerate = "write for ((i, x) in xs.withIndex())",
  open = KOTLINNAME.File, input = KOTLINNAME.readLine, isinstance = "write x is Int (or String, List, Map …)", dict = "a map is written [a: 1] (or [:])", list = "a list is written [1, 2] (or [])",
  time = "now() is the time in seconds since 1970 (exact, with milliseconds); t.utcText(), t.localText(fmt); sleep(s) pauses", datetime = "a time is seconds since 1970: now(), s.toEpoch() for ISO 8601 text, t.utcText(\"%Y-%m-%d\")",
  os = "env[\"NAME\"] reads the environment, glob(\"**/*.txt\") or File(d).walk() lists files, File(p) reads and writes one, run { … } runs commands", subprocess = "run { cmd args }: .text(), .ok(), .status(), .result() (stdout, stderr, status)",
  shutil = "files are copied and moved by File: File(a).copyTo(b), copyRecursively(b), moveTo(b), deleteRecursively()"} do KOTLINNAME[n] = KOTLINNAME[n] or h end
KOTLINNAME.ceil, KOTLINNAME.floor = "write math.ceil(x) (exact for an exact number); x.roundToInt(\"ceiling\") gives an Int", "write math.floor(x) (exact for an exact number); a.floorDiv(b) divides rounding down"
KOTLINNAME.round, KOTLINNAME.sum = "write x.roundToInt(), x.roundToInt(\"half-even\"), or x.decimal(2) for decimals", "write xs.sum()"
-- kotlin.math and Python's math: in dsh's math object (spec/16 §6.2)
for n in ("sqrt exp log10 log2 sin cos tan asin acos atan atan2 hypot cbrt sign"):gmatch("%S+") do KOTLINNAME[n] = "write math." .. n .. "(x)" end
KOTLINNAME.PI, KOTLINNAME.E = "write math.PI", "write math.E"
KOTLINNAME.gcd, KOTLINNAME.lcm = "write math.gcd(a, b)", "write math.lcm(a, b)"
KOTLINNAME.UUID = "uuid() gives a random UUID (version 4), uuid7() a time-ordered one (version 7)"
KOTLINNAME.Base64 = "s.toBase64(), s.toBase64Url(), b.toBase64() for Bytes; s.fromBase64() and s.fromBase64Url() give Bytes"
KOTLINNAME.random = "Random.nextInt(a, b) (b excluded), Random.nextDouble(), xs.random(), xs.shuffled(); Random(seed) repeats its numbers"
KOTLINNAME.secrets = "SecureRandom.token(n), SecureRandom.bytes(n), SecureRandom.nextInt(a, b)"
KOTLINNAME.base64, KOTLINNAME.uuid4 = KOTLINNAME.Base64, KOTLINNAME.UUID
KOTLINNAME.argparse, KOTLINNAME.ArgParser, KOTLINNAME.getopts = "options are declared in a block: val o = cli(args) { -v, --verbose: count \"help\" }", "options are declared in a block: val o = cli(args) { -v, --verbose: count \"help\" }", "options are declared in a block: val o = cli(args) { -v, --verbose: count \"help\" }"
KOTLINNAME.__file__ = "script.file is the script's path (script.dir its directory)"
KOTLINNAME.TODO = "write throw \"not done yet\""
for n in ("URLEncoder encodeURIComponent URLDecoder decodeURIComponent"):gmatch("%S+") do KOTLINNAME[n] = "urlEncode(s) encodes one URL component (as encodeURIComponent), urlDecode(s) decodes it" end
KOTLINNAME.getpass = "readSecret(\"Password: \") reads a line from the terminal without echo"
local OPS3 = set"=== !=="
local OPS2 = set"?. ?: !! .. -> == != <= >= && || += -= *= /= %= ++ --"
local OPS1 = set"+ - * / % < > = ! . , ; : ( ) { } [ ] ? @ $"
local ARITH = {["+"] = "add", ["-"] = "sub", ["*"] = "mul", ["/"] = "div", ["%"] = "mod", div = "idiv"}
local function q(s) return (string.format("%q", s):gsub("\\\n", "\\n"):gsub("\r", "\\13")) end
local function luaname(n) if LUAKW[n] then return "__v_" .. n end return n end

-- fragments -------------------------------------------------------------------
-- A piece is {line, text}, or {0, hole}: a hole is a dsh value inside a block, {f = frag} once it is emitted
-- (blocks get their `${ }` values while they parse, before the names are resolved).
local function F(l, s) return {{l, s}} end
local function J(...) local o = {} for i = 1, select("#", ...) do local x = select(i, ...)
    if type(x) == "string" then o[#o + 1] = {0, x} elseif x then for _, p in ipairs(x) do o[#o + 1] = p end end end return o end
local function lead(f) for _, p in ipairs(f) do if p[1] > 0 then return p[1] end local h = p[2]
    if type(h) == "table" and h.f then local l = lead(h.f) if l > 0 then return l end end end return 0 end
local function text(f) local t = {} for _, p in ipairs(f) do t[#t + 1] = type(p[2]) == "table" and text(p[2].f) or p[2] end return concat(t) end
local function write(f) local o, cur = {}, 1
  local function w(f) for _, p in ipairs(f) do local x = p[2]
      if type(x) == "table" then w(x.f) else local l = p[1] if l > cur then o[#o + 1] = rep("\n", l - cur) cur = l end o[#o + 1] = x end end end
  w(f) return concat(o) end
-- a writer for the sublanguage modules: sync(line), put(text | frag)
local function fwriter() local f, cur = {}, 0
  return {sync = function(l) if l > cur then cur = l end end,
    put = function(x) if type(x) == "string" then f[#f + 1] = {cur, x} else for _, p in ipairs(x) do f[#f + 1] = p if p[1] > cur then cur = p[1] end end end end,
    frag = function() return f end} end
local function rawjoin(l) local o = {} for i, x in ipairs(l) do if i > 1 then o[#o + 1] = {0, ", "} end for _, p in ipairs(x) do o[#o + 1] = p end end return o end
-- a value in an argument list or a literal is exactly one value: `( )` around a call, since a Lua call that returns
-- nothing would vanish in the last place (`[f()]` was `[]`)
local function one(x) if x.lit or x.fn or x.var or x.num or x.bool then return x end return J("(", x, ")") end
local function joinargs(l) local w = {} for i, x in ipairs(l) do w[i] = one(x) end return rawjoin(w) end
-- __d.L(…) / __d.M(…); a long literal is cut in calls of CHUNK values joined by __d.Lx / __d.Mx (Lua's register limit),
-- 16 at a time, again until one is left: no call has more arguments, and the text grows once (a 150000-value literal
-- was a register error after 20 s of copying)
local function literal(l0, ismap, items)
  if #items <= CHUNK then return J(F(l0, ismap and "__d.M(" or "__d.L("), joinargs(items), ")") end
  local calls = {}
  for i = 1, #items, CHUNK do
    local part = table.move(items, i, math.min(i + CHUNK - 1, #items), 1, {})
    calls[#calls + 1] = J(ismap and "__d.M(" or "__d.L(", joinargs(part), ")") end
  repeat local up = {}
    for i = 1, #calls, 16 do local o = {ismap and "__d.Mx(" or "__d.Lx("}
      for j = i, math.min(i + 15, #calls) do if j > i then o[#o + 1] = ", " end o[#o + 1] = calls[j] end
      o[#o + 1] = ")" up[#up + 1] = J(table.unpack(o)) end
    calls = up until #calls == 1
  return J(F(l0, ""), calls[1]) end
local function cb(x) if x.bool then return x end return J(F(lead(x), "__d.b("), x, ")") end   -- condition: Boolean or null

-- a library block (redesign/sublanguages.md 2, 6): its lower returns data, {fn = name, args = {{lit = v} | {value = frag}}},
-- and the host writes the call __d.B.<name>.<fn>(line, …); it never writes Lua itself
local function libblock(name, L)
  if type(L) ~= "table" or not L.library or type(L.parse) ~= "function" or type(L.lower) ~= "function" then return nil end
  return {args = L.args, parse = L.parse, library = true,
    lower = function(C, b, node)
      local spec = L.lower(b, node)
      if type(spec) ~= "table" or type(spec.fn) ~= "string" or not spec.fn:find("^[%a_][%w_]*$") then C.fail(b.at, "B1", name .. ": a library block must return {fn = name, args = {…}}") end
      local o = C.F(b.line, "__d.B." .. name .. "[" .. C.q(spec.fn) .. "](" .. b.line)
      for i, a in ipairs(spec.args or {}) do
        local v = type(a) == "table" and a.lit
        if type(a) == "table" and a.value then o = C.J(o, ", ", a.value)
        elseif type(v) == "string" then o = C.J(o, ", " .. C.q(v))
        elseif math.type(v) == "integer" or type(v) == "boolean" then o = C.J(o, ", " .. tostring(v))
        elseif type(a) == "table" and a.null then o = C.J(o, ", nil")
        else C.fail(b.at, "B1", name .. ": argument " .. i .. " is neither {lit = text, integer or Boolean} nor {value = …}") end end
      o = C.J(o, ")") o.call = true return o end} end

-- opts: session = {names = {n = kind}} (a prompt line: names of earlier lines are fields of __s), value (the prompt's `= e`),
-- span(kind, a, z, x) (the editor: token and block spans; unknown names are not errors; after a syntax error the parse goes on
-- for the spans of the rest), tree (return the parsed tree instead of Lua)
local SERIAL = 0                                 -- compiles in this process: a data class's identity is serial:position
local function compile(src, opts)
  SERIAL = SERIAL + 1 local serial = SERIAL
  local ses, lenient, sink, intry = opts.session, opts.span ~= nil, opts.span, 0
  local span = sink and function(c, a, z, x) sink(c, a, z, x) end   -- strings swap the sink while their ${ } is read
  local BLOCKS = setmetatable({}, {__index = BLOCKS})   -- this compile's blocks: ours, then the imported ones
  local starts = {1} for e in src:gmatch("\n()") do starts[#starts + 1] = e end
  local last, ns = 1, #starts                     -- lines are asked for mostly in order: try the last one and the next first
  local function lineof(p)
    local s = starts[last] if s <= p then local n = starts[last + 1] if not n or p < n then return last end
      local n2 = starts[last + 2] if not n2 or p < n2 then last = last + 1 return last end end
    local lo, hi = 1, ns while lo < hi do local m = (lo + hi + 1) // 2 if starts[m] <= p then lo = m else hi = m - 1 end end last = lo return lo end
  -- a fence that may have ended early: a later error on its line, after it, gets the fence's message
  local fencehints = {}
  -- generic: a plain syntax error (no more particular rule found it), which a later check may explain better
  local function fail(p, code, m, eof, generic)
    for _, h in ipairs(fencehints) do if p and p >= h.z and lineof(p) == h.line then p, code, m, eof, generic = h.z, "D1", h.m, nil, nil break end end
    error({k = "syntax", m = code and m .. " [" .. code .. "]" or m, line = lineof(p), eof = eof, code = code, pos = p, generic = generic}, 0) end

  -- lexer -------------------------------------------------------------------
  local lex, subexpr
  local icache = {}                               -- ${ } of strings: position of '{' -> {node, after, spans}
  local function interp(p)                        -- read with the whole grammar (blocks too), once; returns the position after '}'
    local c = icache[p] if c then return c.after end
    local saved, buf = sink, nil
    if sink then buf = {} sink = function(...) buf[#buf + 1] = table.pack(...) end end
    local ok, node, after = pcall(subexpr, p)
    sink = saved
    if not ok then if type(node) == "table" and node.eof then fail(p, "D1", "unfinished ${", true) end error(node, 0) end
    icache[p] = {node = node, after = after, spans = buf} return after end
  function lex(p)
    local nl = false
    if p == 1 and sub(src, 1, 3) == "\239\187\191" then p = 4 end   -- a UTF-8 BOM before line 1 (an editor's), as Kotlin's compiler takes it
    while true do
      p = match(src, "^[ \t\r\f\v]*()", p)
      local c, d = sub(src, p, p), sub(src, p + 1, p + 1)
      if c == "\n" then nl = true p = p + 1
      elseif c == "/" and d == "/" then
        -- Python's a // 2 (and x //= 2) would be a comment that quietly leaves a: after an operand, a comment
        -- that starts like a divisor (a number, a '(', a name before ')' ']' ',' or an operator) is refused
        -- (a result comment, println(x)    // 3 4 5, has more blanks before it and no open bracket: it stays a comment)
        local ln = match(sub(src, 1, p - 1), "[^\n]*$")
        local gap, after = match(ln, "[%w_%)%]]([ \t]*)$"), sub(src, p + 2, p + 40)
        local open = 0 for ch in ln:gsub('"[^"]*"', ""):gmatch("[%(%)%[%]]") do open = open + ((ch == "(" or ch == "[") and 1 or -1) end
        local divisor = match(after, "^[ \t]*%-?[%d(]") or match(after, "^[ \t]*[%a_][%w_%.]*[ \t]*[%)%],%+%-%*/%%]")
        if gap and (match(after, "^=") or (divisor and (open > 0 or #gap <= 1))) then
          -- what makes a real comment pass: two blanks before it, or outside brackets /* … */
          local keep = match(after, "^=") and "" or open > 0 and "; a comment here goes in /* … */ or on a line of its own"
            or "; for a comment here put two blanks before '//'"
          fail(p, "D2", "'//' starts a comment in dialectsh script, so this line would end before it; for integer division write a div b (x = x div 2 for //=; a.floorDiv(b) rounds down)" .. keep) end
        p = find(src, "\n", p, true) or #src + 1
      elseif c == "/" and d == "*" then local depth, x = 1, p + 2
        while depth > 0 do local a, _, w = find(src, "([/*])", x)
          if not a then fail(p, "D1", "unfinished comment", true) end
          if w == "/" and sub(src, a + 1, a + 1) == "*" then depth = depth + 1 x = a + 2
          elseif w == "*" and sub(src, a + 1, a + 1) == "/" then depth = depth - 1 x = a + 2 else x = a + 1 end end
        if find(sub(src, p, x - 1), "\n", 1, true) then nl = true end p = x
      else break end
    end
    if p > #src then return {t = "eof", v = "<eof>", a = p, z = p - 1, nl = true} end
    local c = sub(src, p, p)
    local n = match(src, "^[%a_][%w_]*", p)
    if n then return {t = KW[n] and "kw" or "name", v = n, a = p, z = p + #n - 1, nl = nl} end
    if find(c, "%d") then
      local h = match(src, "^0[xX][%x_]+", p)
      local s = h or match(src, "^%d[%d_]*", p)
      local e = p + #s
      local float = false
      if not h then
        local fr = match(src, "^%.%d[%d_]*", e) if fr then s = s .. fr e = e + #fr float = true end
        local ex = match(src, "^[eE][+-]?%d+", e) if ex then s = s .. ex e = e + #ex float = true end
      end
      if find(src, "^[%a_]", e) then local w = match(src, "^(%a+)", e)
        local hint = (w == "ms" or w == "s" or w == "m" or w == "h" or w == "us" or w == "ns" or w == "min") and "; durations are numbers of seconds: 1.5, not 1500ms"
          or (w and find(w, "^[bBoO]") and sub(src, e - 1, e - 1) == "0") and "; dialectsh script has no binary or octal literals (hex is 0x1F)" or ""
        fail(e, "D2", "a number cannot be followed by a letter" .. hint) end
      local clean = s:gsub("_", "")
      -- 2^63 itself is the magnitude of the least integer: the parser takes it after a unary minus only (edge)
      local edge = false
      if float and not exactnum(clean) and exactnum("-" .. clean) then edge = true end
      if not float then local v = tonumber(clean)       -- Lua would make a big one a float (decimal) or wrap it (hex): a quiet guess
        if not h and clean:gsub("^0+(%d)", "%1") == "9223372036854775808" then edge = true clean = "9223372036854775808"
        elseif math.type(v) ~= "integer" or v < 0 or (h and #clean:gsub("^0[xX]0*", "") > 16) then fail(p, "D2", "the integer " .. s .. " does not fit in dialectsh's integers (64 bits, the largest is 9223372036854775807); for an approximate value write a Double: " .. (h and "1.0e19" or clean .. ".0") .. ".toDouble()") end end
      return {t = "num", v = clean, float = float, a = p, z = e - 1, nl = nl, edge = edge}
    end
    local ips                                     -- positions of the ${ } of a string
    if c == '"' and sub(src, p, p + 2) == '"""' then
      local x = p + 3
      while true do local a = find(src, '["$]', x)
        if not a then fail(p, "D1", "unfinished \"\"\" string", true) end
        if sub(src, a, a + 2) == '"""' then while sub(src, a + 3, a + 3) == '"' do a = a + 1 end return {t = "str", kind = "raw", a = p, z = a + 2, nl = nl, ips = ips}
        elseif sub(src, a, a + 1) == "${" then x = interp(a + 1) ips = ips or {} ips[#ips + 1] = a + 1 else x = a + 1 end end
    elseif c == '"' then
      local x = p + 1
      while true do local a = find(src, '["$\\\n]', x)
        if not a or sub(src, a, a) == "\n" then fail(p, "D1", "unfinished string; a \"…\" string ends on its line, \"\"\"…\"\"\" may span lines", not a) end
        local w = sub(src, a, a)
        if w == '"' then return {t = "str", kind = "dq", a = p, z = a, nl = nl, ips = ips}
        elseif w == "\\" then x = a + 2
        elseif sub(src, a + 1, a + 1) == "{" then x = interp(a + 1) ips = ips or {} ips[#ips + 1] = a + 1 else x = a + 1 end end
    elseif c == "'" then
      local x = p + 1
      while true do local a = find(src, "['\\\n]", x)
        if not a or sub(src, a, a) == "\n" then fail(p, "D1", "unfinished string", not a) end
        if sub(src, a, a) == "'" then return {t = "str", kind = "sq", a = p, z = a, nl = nl} end x = a + 2 end
    end
    local o3, o2 = sub(src, p, p + 2), sub(src, p, p + 1)
    -- dsh has no '~' operator
    if o3 == "==~" then fail(p, "D2", "dialectsh script has no '==~' (Groovy's whole match): write re { … }.matches(s)") end
    if o2 == "~/" then fail(p, "D2", "dialectsh script has no '~/' (Dart's): integer division is a div b (toward zero, as Kotlin's Int / Int and Groovy's intdiv); a.floorDiv(b) rounds down") end
    if o2 == "=>" then fail(p, "D2", "dialectsh script has no '=>': a lambda is { x -> x * 2 }, a function fun f(x) = x * 2") end
    if o2 == "=~" then fail(p, "D2", "dialectsh script has no '=~' (Groovy's find): write re { … }.find(s), or re { … }.containsMatchIn(s) for a Boolean") end
    if OPS3[o3] then return {t = "op", v = o3, a = p, z = p + 2, nl = nl} end
    if OPS2[o2] then return {t = "op", v = o2, a = p, z = p + 1, nl = nl} end
    if OPS1[c] then return {t = "op", v = c, a = p, z = p, nl = nl} end
    if c:byte() >= 0x80 then                      -- a whole UTF-8 character, not its first byte
      local ch = src:match("^[\192-\247][\128-\191]*", p)
      if not ch or utf8.len(ch) ~= 1 then fail(p, "D2", ("unexpected byte \\x%02X (not UTF-8 text)"):format(c:byte())) end
      fail(p, "D2", "unexpected character '" .. ch .. "': names are ASCII letters, digits and _; write text in quotes (a map key as [\"" .. ch .. "\": …])")
    end
    fail(p, "D2", "unexpected character '" .. c .. "'")
  end
  local LP, LT                                    -- the last token lexed (a peek is usually advanced next)
  local function lexat(p) if p ~= LP then LT = lex(p) LP = p end return LT end

  -- tokens ------------------------------------------------------------------
  local T, pos, nest, hi = nil, 1, 0, 0           -- nest: inside ( ) or [ ], line ends do not end anything; hi: spans given up to here
  local function advance() T = lexat(pos) pos = T.z + 1
    if span and T.t ~= "eof" then span(T.t, T.a, T.z, T.v) if T.z > hi then hi = T.z end
      if T.ips then for _, p in ipairs(T.ips) do local c = icache[p] if c and c.spans then for _, s in ipairs(c.spans) do span(s[1], s[2], s[3], s[4]) end end end end end end
  local function seek(p) pos = p advance() end
  local function peek() return lexat(pos) end
  local function is(v) return T.v == v and (T.t == "op" or T.t == "kw") end
  local function line() return lineof(T.a) end
  local function unexpected(want)
    if T.t == "eof" then fail(T.a, "D2", (want and want .. " expected" or "unexpected end"), true, true) end
    if T.t == "name" and T.v == "to" then fail(T.a, "D12", "dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b]") end
    if T.t == "name" and T.v == "as" then fail(T.a, "D2", ASHINT) end
    if is"?" and match(src, "^%s*}", T.z + 1) then fail(T.a, "D2", "${x?} (nothing when x is null or empty) works in a command, run { … }; in a string write ${x ?: \"\"}") end
    if is"?" then fail(T.a, "D2", sub(src, T.a, T.a + 1) == "??" and "dialectsh script writes '??' as '?:': x ?: default" or "dialectsh script has no ?: ternary: write if (c) a else b") end
    if is"." and sub(src, T.a - 1, T.a - 1) == "*" then fail(T.a - 1, "D2", "dialectsh script has no spread '*.': write xs.map { it.name }") end
    if is">" and sub(src, T.a - 2, T.a - 1) == "<=" then fail(T.a - 2, "D2", "dialectsh script has no '<=>': compare with a < b and a == b, or sort with sortedBy { … } (several keys: sortedBy { [k1, k2] })") end
    if is"@" and match(sub(src, 1, T.a - 1), "return$") then fail(T.a, "D2", "dialectsh script has no labels (return@name): a lambda's value is its last expression; leave it early with if/else; return leaves the enclosing fun") end
    if is"@" and not match(sub(src, 1, T.a - 1), "[%w_%)]%s*$") then fail(T.a, "D2", "dialectsh script has no annotations: write the declaration without it (a data class already has ==, toString and copy)") end
    if is":" and want == "')'" and match(sub(src, 1, T.a - 1), "[,(]%s*[%a_][%w_]*%s*$") then fail(T.a, "D2", "a named argument is written name = value") end
    if is"*" and sub(src, T.a - 1, T.a - 1) == "*" then fail(T.a - 1, "D2", "dialectsh script has no '**': write pow(a, b)") end
    if T.t == "name" and (T.v == "and" or T.v == "or") then fail(T.a, "D2", "write && and || (and ! for not) for Booleans; dialectsh script has no bitwise operators") end
    if T.t == "name" and (T.v == "shl" or T.v == "shr" or T.v == "ushr" or T.v == "xor") then fail(T.a, "D2", "dialectsh script has no bitwise operators (" .. T.v .. "); for powers of two write x * pow(2, n)") end
    if T.t == "name" and T.v == "by" then fail(T.a, "D2", "dialectsh script has no delegated properties (by lazy): a val is computed once where it stands; a value made on first use is a fun, or a var that starts null") end
    if is":" and sub(src, T.a + 1, T.a + 1) == ":" then fail(T.a, "D2", "dialectsh script has no function references (::f): pass a lambda, { f(it) }, or a stored one: val g = { x -> … }") end
    if match(sub(src, 1, T.a - 1), "[^%w_]not%s+$") then fail(T.a, "D2", "write !x for not x") end
    if is"if" then fail(T.a, "D2", "a value from a condition is if (c) a else b") end
    if is"for" then fail(T.a, "D2", "a list from a list is xs.map { … } (or filter { … }); for is a statement") end
    if T.t == "str" and sub(src, T.a - 1, T.a - 1) == "f" then fail(T.a - 1, "D2", "every \"…\" is a template: write \"${x}\" without the f") end
    if is":" and want == "']'" then fail(T.a, "D2", "a part of a list is xs.subList(a, b) or xs.slice(a until b); of a string, s.substring(a, b)") end
    if is"<" and sub(src, T.a - 1, T.a - 1) == "<" then fail(T.a - 1, "D2", "dialectsh script has no '<<': l.add(x) appends to a list; there are no bit operators") end
    if want == "'('" then local pw = match(sub(src, 1, T.a - 1), "([%a_]+)%s*$")   -- sh's for i in …; do, if [ … ]; then
      if pw == "for" then fail(T.a, "D2", "dialectsh script's loop is for (x in xs) { … }: for (i in [1, 2, 3]), for (f in glob(\"*.txt\")), for (i in 1..3)") end
      if (pw == "if" or pw == "while") and is"[" then fail(T.a, "D2", "dialectsh script's " .. pw .. " is " .. pw .. " (condition) { … }; a test of sh is run { test -f x }.ok()") end end
    if is"/" and want == "expression" then fail(T.a, "D2", "a regex is re { … } in dialectsh script (Groovy's /…/ is not a string here)") end
    if is"$" and want == "expression" then local nx = sub(src, T.a + 1, T.a + 40)   -- sh's habits outside a command
      if match(nx, "^{[%w_]+:[-=]") then fail(T.a, "D2", "${x:-default} is x ?: default in dialectsh script (env.NAME ?: default for the environment)") end
      if match(nx, "^%?") then fail(T.a, "D2", "$? is a command's status: run { … }.status(), or .ok() for a test") end
      if match(nx, "^%d") then fail(T.a, "D2", "the script's arguments are args[0], args[1] …") end
      if match(nx, "^{?[%a_]") then fail(T.a, "D2", "outside a command a name needs no $: write x; the environment is env.NAME") end end
    if want == "']'" and match(sub(src, 1, T.a - 1), "%[%[%s*%-%a%s*$") then fail(T.a, "D2", "[[ … ]] is sh's test: run { test -d $x }.ok()") end
    if is"<" and sub(src, T.a - 2, T.a - 1) == ".." then fail(T.a - 2, "D2", "write a until b for a range without its end") end
    fail(T.a, "D2", (want and want .. " expected near '" or "unexpected '") .. (T.v or sub(src, T.a, T.z)) .. "'", nil, true) end
  local function accept(v) if is(v) then advance() return true end end
  local function expect(v) if not is(v) then unexpected("'" .. v .. "'") end local l = line() advance() return l end
  local function ended() return T.nl and nest == 0 end

  -- parse: text -> tree ---------------------------------------------------------
  local expr, stmts, statement, lambda, ifexpr, blockexpr, whenexpr, trystmt
  local stmtat, iterat = nil, nil                 -- where the current statement starts; what a for loop goes over
  local subs                                      -- the dsh values of the block being read: {node, hole, frag, paren}
  local topnames = {}                             -- names declared at the top so far (import checks them)
  local bad, stopped                              -- the editor: the first syntax error; an error the parse cannot go on after
  -- soft block names (spec/16 L7): softoff[n] is the line of a declaration of n in scope, so n is a plain name there;
  -- softused[n] the line of its first use as a block in this scope (and the ones closed inside it). Lexical: each scope
  -- construct enters with softused empty and leaves with softoff as it was, its uses merged into the outer softused
  local softoff, softused = {}, {}
  if ses then for n in pairs(ses.names) do local L = BLOCKS[n] if L and L.soft then softoff[n] = 0 end end end
  local function isblock(n) local L = BLOCKS[n] return L and not softoff[n] and L end
  local function bind(n, at, hoisted)
    local L = BLOCKS[n] if not (L and L.soft) then return end
    if hoisted and softused[n] then fail(at, "D3", "'" .. n .. "' is used as the " .. (L.what or n) .. " block on line " .. softused[n] .. "; a function of this name stands above its first use (functions are known in the whole file), or give it another name") end
    -- a new table: the ones saved by enclosing scopes stay as they were
    local o = {} for k, v in pairs(softoff) do o[k] = v end o[n] = lineof(at) softoff = o end
  local function enter() local so, su = softoff, softused softused = {} return so, su end
  local function leave(so, su) for k, v in pairs(softused) do if not su[k] or v < su[k] then su[k] = v end end softoff, softused = so, su end

  -- ${ … } inside a string or a block: p at '{'; returns the node and the position after '}'
  -- maybe: ${e?} is allowed (run { }: "maybe nothing", spec/10-dsh.md); the third result tells
  function subexpr(p, maybe)
    local sT, spos, snest = T, pos, nest
    seek(p + 1) nest = 1
    if is"}" then fail(p, "D6", "empty ${ }") end
    local e = expr()
    local q = maybe and is"?" if q then advance() end
    local bang = maybe and not q and is"!" and match(src, "^%s*}", T.z + 1) if bang then advance() end
    if not is"}" then unexpected("'}' (${ } holds one expression" .. (maybe and not q and "; ${x?} for 'maybe nothing'" or "") .. ")") end
    local after = T.z + 1
    T, pos, nest = sT, spos, snest
    return e, after, q, bang
  end
  local function strparts(tok)                    -- list of {lit = text, line} | {node, paren}
    local kind, parts = tok.kind, {}
    local a, z = tok.a + (kind == "raw" and 3 or 1), tok.z - (kind == "raw" and 3 or 1)
    if kind == "raw" then while sub(src, z + 1, z + 1) == '"' and z + 3 < tok.z do z = z + 1 end end
    local buf, bl = {}, lineof(a)
    local function flush() if #buf > 0 then parts[#parts + 1] = {lit = concat(buf), line = bl} buf = {} end end
    local p = a
    while p <= z do
      local c = sub(src, p, p)
      if c == "\n" then buf[#buf + 1] = "\n" flush() p = p + 1 bl = lineof(p)
      elseif c == "\\" and kind ~= "raw" then
        local x = sub(src, p + 1, p + 1)
        local E = {n = "\n", t = "\t", r = "\r", ["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["$"] = "$", ["0"] = "\0", b = "\b"}
        if E[x] then buf[#buf + 1] = E[x] p = p + 2
        elseif x == "u" then local h = match(src, "^%x%x%x%x", p + 2) if not h then fail(p, "D7", "\\u needs four hex digits") end
          -- a UTF-16 surrogate pair (Kotlin's "\uD83D\uDE00") is one character; half of one is no character
          local cp, lo = tonumber(h, 16), match(src, "^\\u([dD][c-fC-F]%x%x)", p + 6)
          if cp >= 0xD800 and cp < 0xDC00 and lo then cp = 0x10000 + (cp - 0xD800) * 0x400 + (tonumber(lo, 16) - 0xDC00) p = p + 6
          elseif cp >= 0xD800 and cp < 0xE000 then fail(p, "D7", "\\u" .. h .. " is half of a UTF-16 surrogate pair, not a character; write the pair (\\uD83D\\uDE00) or the character itself") end
          buf[#buf + 1] = utf8.char(cp) p = p + 6
        else fail(p, "D7", "unknown escape '\\" .. x .. "'") end
      elseif c == "$" and kind ~= "sq" and sub(src, p + 1, p + 1) == "{" then
        flush() interp(p + 1) local ic = icache[p + 1] parts[#parts + 1] = {node = ic.node, paren = true, src = match(sub(src, p + 2, ic.after - 2), "^%s*(.-)%s*$")} p = ic.after bl = lineof(p)
      elseif c == "$" and kind ~= "sq" and find(src, "^[%a_]", p + 1) then
        local n = match(src, "^[%a_][%w_]*", p + 1) flush() parts[#parts + 1] = {node = {k = "name", n = n, at = p + 1}, src = n} p = p + 1 + #n bl = lineof(p)
        -- "$m.key": the value is checked when the template runs (__d.tdot): a map, a list or a value with that member
        -- is an error naming ${m.key}; text and numbers keep Kotlin's meaning ("$name.txt")
        local dw = match(src, "^%.([%a_][%w_]*)", p) if dw and p + #dw <= z then parts[#parts].dot = dw end
      else local s = match(src, kind == "sq" and "^[^\\\n]+" or kind == "raw" and "^[^$\n]+" or "^[^\\$\n]+", p) or c
        if p + #s - 1 > z then s = sub(src, p, z) end buf[#buf + 1] = s p = p + #s end
    end
    flush()
    if kind == "raw" then                         -- trimIndent: drop a blank first and last line, remove the common indentation
      local lines, cur = {}, {}
      for _, x in ipairs(parts) do cur[#cur + 1] = x if x.lit and sub(x.lit, -1) == "\n" then lines[#lines + 1] = cur cur = {} end end
      lines[#lines + 1] = cur
      local function blank(l) for _, x in ipairs(l) do if x.node or find(x.lit, "%S") then return false end end return true end
      if #lines > 1 and blank(lines[1]) then table.remove(lines, 1) end
      if #lines > 1 and blank(lines[#lines]) then table.remove(lines) local l = lines[#lines] if l and #l > 0 then local x = l[#l] if x.lit then x.lit = x.lit:gsub("\n$", "") end end end
      local ind
      for _, l in ipairs(lines) do if not blank(l) then local w = l[1] and l[1].lit and #match(l[1].lit, "^[ \t]*") or 0 if not ind or w < ind then ind = w end end end
      ind = ind or 0
      parts = {}
      for _, l in ipairs(lines) do for i, x in ipairs(l) do if i == 1 and x.lit then x.lit = sub(x.lit, math.min(ind, #match(x.lit, "^[ \t]*")) + 1) end if not x.lit or x.lit ~= "" then parts[#parts + 1] = x end end end
    end
    return parts
  end

  -- a type after ':': read into {n, at, args, nullable} or {fn = true}; the names are
  -- checked when names are resolved, the value when it is bound (D33 for a literal, an error at run time otherwise)
  local function skiptype()
    local at = T.a
    -- (A, B) -> R (a parameter may be named: (x: Int) -> R), checked when it is called; (T)? is T, nullable
    if accept"(" then local ps = {}
      if not is")" then repeat
          if T.t == "name" and peek().t == "op" and peek().v == ":" then advance() advance() end
          ps[#ps + 1] = skiptype() until not accept"," end
      expect")"
      if accept"->" then local r = skiptype() return {fn = true, at = at, ps = ps, r = r, nullable = accept"?" or nil} end
      if #ps == 1 then local t = ps[1] if accept"?" then t.nullable = true end return t end
      unexpected("'->' (a function type is (A, B) -> R)") end
    if T.t ~= "name" then unexpected("type") end local t = {n = T.v, at = at} advance()
    while is"." do advance()
      if is"(" then fail(at, "D5", "a function type with a receiver (" .. t.n .. ".() -> R) is not in dialectsh script: take the receiver as the first parameter, (" .. t.n .. ") -> R, and call it as f(x)") end
      if T.t ~= "name" then unexpected("type") end t.n = t.n .. "." .. T.v advance() end
    if is"<" then advance() t.args = {}
      repeat if is"*" then advance() t.args[#t.args + 1] = {n = "Any", at = T.a, nullable = true} else t.args[#t.args + 1] = skiptype() end until not accept","
      -- List<Int>= and List<List<Int>>: the > that ends the arguments is the first character of the token
      if T.t == "op" and #T.v > 1 and sub(T.v, 1, 1) == ">" then seek(T.a + 1) else expect">" end end
    -- a function type is written (A) -> B, so a lambda's `{ s: Int -> … }` ends its type at ->
    if is"?" then advance() t.nullable = true end
    return t
  end

  local function args()                         -- at '('; returns a list of nodes; l.named = {{n, at, e}} for `name = value`
    local l = {} nest = nest + 1 advance()
    if not is")" then repeat
        if T.t == "name" and peek().v == "=" and peek().t == "op" then
          local n, at = T.v, T.a advance() advance() l.named = l.named or {}
          for _, x in ipairs(l.named) do if x.n == n then fail(at, "D8", "'" .. n .. "' is given twice") end end
          l.named[#l.named + 1] = {n = n, at = at, e = expr()}
        else if l.named then fail(T.a, "D8", "a positional argument after a named one") end l[#l + 1] = expr() end
      until not accept"," or is")" end   -- a trailing comma is allowed (Kotlin)
    nest = nest - 1 expect")"
    return l end
  local function trailing(l) if is"{" and not T.nl then local s = nest nest = 0 l[#l + 1] = lambda() l.trail = true nest = s end return l end

  local function listormap()
    local l0 = line() nest = nest + 1 advance()
    if is":" then advance() nest = nest - 1 expect"]" return {k = "emptymap", l = l0} end
    if is"]" then nest = nest - 1 advance() return {k = "list", l = l0, items = {}} end
    local items, ismap = {}, nil
    repeat
      if is"]" then break end                      -- trailing comma
      local key
      local nx = peek()
      if (T.t == "name" or T.t == "kw") and nx.t == "op" and nx.v == ":" then key = {k = "key", s = T.v, l = line()} advance()
      else key = expr() end
      if is":" then
        if ismap == false then fail(T.a, "D9", "a list cannot hold 'key: value'") end ismap = true advance()
        items[#items + 1] = key items[#items + 1] = expr()
      else if ismap then unexpected("':'") end ismap = false items[#items + 1] = key end
    until not accept","
    nest = nest - 1 expect"]"
    return {k = ismap and "map" or "list", l = l0, items = items}
  end

  local function primary()
    local t, l = T, line()
    -- (a decimal one, 9223372036854775808.0: EX.num refuses it as any other with no exact value, and .toDouble() takes it)
    if t.t == "num" then if t.edge and not t.float then fail(t.a, "D2", "the integer " .. t.v .. " does not fit in dialectsh's integers (64 bits, the largest is 9223372036854775807); for an approximate value write a Double: " .. t.v .. ".0.toDouble()") end
      advance() return {k = "num", v = t.v, l = l, at = t.a} end
    if t.t == "str" then advance() return {k = "str", parts = strparts(t), l = l, char1 = t.kind == "sq" and utf8.len(sub(src, t.a + 1, t.z - 1)) == 1 and sub(src, t.a + 1, t.a + 1) ~= "\\" and sub(src, t.a + 1, t.z - 1) or nil, at = t.a} end
    if is"true" or is"false" then advance() return {k = "bool", v = t.v, l = l} end
    if is"null" then advance() return {k = "null", l = l} end
    if is"(" then nest = nest + 1 advance() local e = expr() nest = nest - 1 expect")" return {k = "paren", e = e, l = l} end
    if is"[" then return listormap() end
    if is"{" then local s = nest nest = 0 local f = lambda() nest = s return f end
    if is"if" then return ifexpr() end
    if is"when" then return whenexpr(true) end
    if is"try" then local s = trystmt() return {k = "tryx", s = s, l = s.l} end   -- try as a value (Kotlin): the last expression of try or catch
    if is"throw" then advance() return {k = "throwx", e = expr(), l = l} end      -- a ?: throw "…" (Kotlin): never gives a value
    if is"return" or is"break" or is"continue" then local w, at = T.v, T.a advance()   -- a ?: return …: only as a val's or a name's value (RS.decl)
      local st if w ~= "return" then st = {k = "jump", w = w, at = at, l = l}
      elseif T.nl or is"}" or is";" or is")" or T.t == "eof" then st = {k = "ret", at = at, l = l} else st = {k = "ret", at = at, l = l, e = expr()} end
      return {k = "jumpx", s = st, l = l, at = at, w = w} end
    if t.t == "name" and isblock(t.v) then local nx = peek() if (nx.v == "{" or nx.v == "(") and nx.t == "op" and not nx.nl then
        local L = BLOCKS[t.v]
        -- a soft name: sel( is never the block; cli(…) is the block only when '{' follows its ')' on the line. Its
        -- arguments are read once (spec/16 L7): then the next token says which it is
        if not L.soft or nx.v == "{" then return blockexpr() end
        if L.args then local pre = {n = t.v, p0 = t.a, l0 = l} advance() local at = T.a pre.a = args()
          if is"{" and not T.nl then return blockexpr(pre) end
          return {k = "call", f = {k = "name", n = pre.n, at = pre.p0}, args = pre.a, at = at} end end end
    if t.t == "name" then
      if KOTLINNAME[t.v] and find(src, "^<%s*%u[%w_%.%s,?<>]*>%s*%(", t.z + 1) then fail(t.a, "D5", "unknown name '" .. t.v .. "'; " .. KOTLINNAME[t.v]) end   -- mutableMapOf<K, V>()
      advance() return {k = "name", n = t.v, at = t.a} end
    if t.t == "kw" then fail(t.a, "D2", "'" .. t.v .. "' " .. ((t.v == "class" or t.v == "object" or t.v == "this" or t.v == "do") and "is not in this version" or "cannot stand here")) end
    unexpected("expression")
  end

  local function postfix(e)
    while true do
      if (is"." or is"?.") then
        local safe = T.v == "?." advance()
        if T.t ~= "name" and T.t ~= "kw" then unexpected("name") end
        local m, mat = T.v, T.a advance()
        -- Kotlin's receiver scopes: the block's names would be looked up as plain names (add(1) as a function)
        if (m == "apply" or m == "run") and is"{" and not T.nl then
          fail(mat, "D5", "dialectsh script has no receiver scopes (." .. m .. " { … } with this as the value): write ." .. (m == "apply" and "also { it.add(1) }" or "let { it.uppercase() }") .. ", naming the value it") end
        if is"(" and not T.nl then
          local a = trailing(args())
          if a.named and m == "copy" and #a == 0 then a.copy = true end
          if m == "split" and a[2] and a[2].k == "num" and a[2].v == "1" then
            fail(mat, "D30", "split(sep, 1) is the whole string (a limit counts pieces, as in Kotlin); to split once write split(sep, 2)") end
          do local w = copied(e, m) if w then fail(mat, "D31", w) end end
          e = {k = "mcall", o = e, m = m, safe = safe, args = a, at = mat}
        elseif is"{" and not T.nl then do local w = copied(e, m) if w then fail(mat, "D31", w) end end e = {k = "mcall", o = e, m = m, safe = safe, args = trailing({}), at = mat, trailonly = true}
        else e = {k = "get", o = e, m = m, safe = safe, at = mat} end
      elseif is"(" and not T.nl then local at = T.a local a0 = args()
        -- sel(doc) { .a } (jq's form): the query block takes no argument (spec/16 L7), so it is named
        if e.k == "name" and e.n == "sel" and BLOCKS.sel and not softoff.sel and is"{" and not T.nl and (peek().v == "." or peek().v == "..") then
          fail(at, "D3", "sel(x) { … } is written sel { … }.findAll(x) (or .get(x)): a query block takes no argument") end
        e = {k = "call", f = e, args = trailing(a0), at = at}
      elseif is"{" and not T.nl and e.k == "name" then
        local at, n = T.a, e.n
        -- a declared soft name: { } is a lambda for it, not the block (spec/16 L7)
        if BLOCKS[n] and softoff[n] then
          local fa = peek().a
          local ok, a = pcall(trailing, {})
          if not ok then if type(a) == "table" and a.k == "syntax" and softoff[n] > 0 and a.pos == fa then local tag = a.code and " [" .. a.code .. "]" or "" local m0 = tag ~= "" and a.m:sub(-#tag) == tag and a.m:sub(1, -#tag - 1) or a.m
            a.m = m0 .. "; '" .. n .. "' is declared on line " .. softoff[n] .. ", so " .. n .. " { } is not the " .. (BLOCKS[n].what or n) .. " block there" .. tag end error(a, 0) end
          e = {k = "call", f = e, args = a, at = at}
        else e = {k = "call", f = e, args = trailing({}), at = at} end
      elseif is"[" and not T.nl then
        nest = nest + 1 advance() local i = expr() nest = nest - 1 expect"]" e = {k = "idx", o = e, i = i}
      elseif is"!!" then advance() e = {k = "nn", e = e}
      else return e end
    end
  end

  local function unary()
    local l = line()
    if is"-" then advance()
      -- -9223372036854775808, the least integer: its magnitude alone does not fit, so the minus and the digits are one literal
      if T.t == "num" and T.edge then local t = T advance() return postfix({k = "num", v = "-" .. t.v, l = l, at = t.a}) end
      return {k = "neg", x = unary(), l = l} end
    if is"+" then advance() return unary() end
    if is"!" then advance() return {k = "not", x = unary(), l = l} end
    if is"++" or is"--" then fail(T.a, "D11", "'" .. T.v .. "' only as a statement after a name: x" .. T.v) end
    return postfix(primary())
  end
  local function contline(v) return v == "?:" or v == "&&" or v == "||" end
  local function binlevel(sub_, opsset, k)
    return function()
      local a = sub_()
      while true do
        local v = (T.t == "op" or T.t == "kw" or T.t == "name") and T.v
        if T.t == "name" and not (v == "until" or v == "downTo" or v == "step" or v == "div" or v == "matches") then break end
        local bang = false
        if not (v and opsset[v]) then
          if opsset["!in"] and is"!" and peek().v == "in" and peek().a == T.z + 1 then v = "!in" bang = true else break end end
        if ended() and not contline(v) then break end
        local opat = T.a advance() if bang then advance() end
        -- s matches re { … }: Kotlin's infix CharSequence.matches(Regex), the call s.matches(r)
        if v == "matches" then a = {k = "mcall", o = a, m = "matches", args = {sub_()}, at = opat} goto next end
        a = {k = k, op = v, a = a, b = sub_(), at = opat}
        -- "a" / "b": two strings never divide; the run time says the same for values that are strings
        if k == "arith" and v == "/" and a.a.k == "str" and a.b.k == "str" then
          local function lit(x) return #x.parts == 1 and x.parts[1].lit or "…" end
          fail(opat, "D2", "'/' on two strings; paths join as File(\"" .. lit(a.a) .. "\") / \"" .. lit(a.b) .. "\"") end
        if k == "arith" and (v == "+" or v == "-") then local c, o = a.a.char1 and a.a or a.b.char1 and a.b, a.a.char1 and a.b or a.a   -- 'a' + 1: Kotlin's Char arithmetic
          if c and (o.k == "num" or (o.k == "neg" and o.x.k == "num")) then fail(c.at, "D2", "'" .. c.char1 .. "' is a one-character string, not a Char: dialectsh script has no Char type, so '" .. c.char1 .. "' " .. v .. " n would " .. (v == "+" and "join the text" or "fail") .. "; for a shifted letter look it up: val abc = \"abcdefghijklmnopqrstuvwxyz\"; abc[(abc.indexOf(c) + n) % 26]") end end
        ::next::
      end
      return a
    end
  end
  local mult = binlevel(unary, set"* / % div", "arith")
  local addi = binlevel(mult, set"+ -", "arith")
  local range = binlevel(addi, set"..", "range")
  local infix = binlevel(range, set"until downTo step matches", "range")   -- Kotlin: one level, left to right: 10 downTo 0 step 2
  local function elvis()
    local a = infix()
    if is"?:" then advance() return {k = "elvis", a = a, b = elvis()} end
    return a end
  local function istype()                        -- the right side of is: a kind name or a data class, maybe with ?
    if T.t ~= "name" then unexpected("a kind (" .. ISLIST .. ") or a data class") end
    local t = {tn = T.v, at = T.a} advance()
    if is"<" or is"." then fail(T.a, "D2", "is checks the kind only: write is " .. t.tn) end
    if T.t == "op" and T.v == "?" and T.a == t.at + #t.tn then advance() t.nullable = true end
    return t end
  local inlevel = binlevel(elvis, set"in !in", "in")
  local function member()
    local a = inlevel()
    while true do
      local neg = is"!" and peek().v == "is" and peek().a == T.z + 1
      if not (is"is" or neg) or ended() then break end
      local at = T.a advance() if neg then advance() end
      local t = istype() a = {k = "is", a = a, neg = neg, t = t, at = at}
    end
    return a end
  local compare = binlevel(member, set"< > <= >=", "cmp")
  local equality = binlevel(compare, set"== != === !==", "eq")
  local conj = binlevel(equality, set"&&", "and")
  expr = binlevel(conj, set"||", "or")

  -- statements until '}' (not consumed) or eof. The editor's parse goes on after a syntax error: the rest of the statement
  -- is only lexed (for its spans), and the next statement starts at the next line, ';' or the '}' of the block
  local function resync(p)
    local depth, first = 0, true
    while true do
      local ok, t = pcall(lex, p)
      if not ok then p = p + 1
      else
        if t.t == "eof" or (not first and t.nl and depth <= 0) then seek(t.a) return end
        if t.t == "op" then
          if t.v == "{" or t.v == "(" or t.v == "[" then depth = depth + 1
          elseif t.v == "}" or t.v == ")" or t.v == "]" then if depth <= 0 and t.v == "}" then seek(t.a) return end depth = depth - 1
          elseif t.v == ";" and depth <= 0 then seek(t.z + 1) return end end
        if t.a > hi then span(t.t, t.a, t.z, t.v) hi = t.z end
        p = t.z + 1 first = false end
    end
  end
  -- Kotlin words dsh does not have, at a statement's start (they would read as a name followed by another statement)
  local KOTLINMOD = set"const private public protected internal lateinit override open abstract final inline suspend sealed annotation companion tailrec operator infix"
  local function kotlinstart(s, stmtat)
    local w, after = match(src, "^([%a_][%w_]*)()", stmtat)
    if not w or not (s.k == "expr" and s.e.k == "name" and s.e.n == w) and not KOTLINNAME[w] then return end
    if is"@" or sub(src, after, after) == "@" then fail(stmtat, "D2", "dialectsh script has no labels: break and continue act on the innermost loop; for an outer one move the loops into a function and return") end
    if w == "enum" then fail(stmtat, "D2", "dialectsh script has no enum classes: use strings, or a map from names to values") end
    if w == "import" or w == "package" then fail(stmtat, "D2", "dialectsh script has no '" .. w .. "'; a script is one file (import block.NAME takes a library block)") end
    -- (const x = 1, local x = 1: a declaration from another language; export X=1: an environment variable)
    if (w == "const" or w == "local" or w == "declare" or w == "readonly") and T.t == "name" and T.v ~= "val" and T.v ~= "var" and T.v ~= "fun" then
      fail(stmtat, "D2", "dialectsh script has no '" .. w .. "': write val " .. T.v .. " = … (var when it changes)") end
    if w == "export" and T.t == "name" then fail(stmtat, "D2", "dialectsh script has no 'export': write env." .. T.v .. " = \"…\" (commands run after it see it)") end
    local cw = KOTLINMOD[w] and match(src, "^[ \t]+([%a]+)", after)
    if cw == "class" or cw == "interface" or cw == "object" then
      fail(stmtat, "D2", "dialectsh script has no '" .. w .. " " .. cw .. "': its only classes are data classes (data class P(val x: Int)); for variants give one a field naming its kind and branch with when") end
    if KOTLINMOD[w] then fail(stmtat, "D2", "dialectsh script has no '" .. w .. "': write the declaration without it") end
    if w == "def" then fail(stmtat, "D2", "dialectsh script has no 'def': " .. (match(src, "^def%s+[%a_][%w_]*%s*%(", stmtat) and "write fun for a function" or "write val (var when it changes)")) end
    if T.t == "name" and match(w, "^[%u]") or w == "int" or w == "long" or w == "double" or w == "boolean" then
      if T.t == "name" and peek().v == "=" then fail(stmtat, "D2", "a declaration is val " .. T.v .. ": " .. (w:gsub("^%l", string.upper)) .. " = … (or var)") end end
    if w == "case" and s.k == "expr" and s.e.k == "name" then fail(stmtat, "D2", "dialectsh script has no switch/case: " .. KOTLINNAME.switch:gsub("^dialectsh script's switch is ", "write ")) end
    if s.k == "expr" and s.e.k == "name" and (SHWORDS[w] or sub(src, T.a, T.a) == "$") then fail(stmtat, "D12", SHLINE(src, stmtat) or "a command in dialectsh script is run { " .. w .. " … }") end
    if s.k == "expr" and s.e.k == "name" and T.t == "name" and (w == "let" or w == "const" or w == "function") then
      fail(stmtat, "D2", "dialectsh script has no '" .. w .. "': " .. (w == "function" and "write fun " .. T.v .. "(…) { … }" or "write val " .. T.v .. " = … (var when it changes)")) end
    if s.k == "expr" and s.e.k == "name" and T.t == "name" and T.v == "to" and not T.nl then fail(T.a, "D12", "dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b] (associate { [it, f(it)] })") end
    if s.k == "expr" and s.e.k == "name" and (T.t == "str" or T.t == "num" or T.t == "name") then fail(T.a, "D12", "a call needs parentheses: " .. w .. "(…)") end
    if KOTLINNAME[w] and match(src, "^%s*<", after) then fail(stmtat, "D5", "unknown name '" .. w .. "'; " .. KOTLINNAME[w]) end end
  local function onestmt(top)
    local at0 = T.a
    local ok, s = pcall(statement, top)
    -- a plain syntax error on a line that reads as a command (du -sh .): the run { } it wants is told instead
    if not ok then
      if type(s) == "table" and s.k == "syntax" and (not s.code or s.generic) and s.line and s.line <= lineof(at0) + 1 then local m = SHLINE(src, at0) if m then fail(at0, "D12", m) end end
      error(s, 0) end
    if not (is";" or is"}" or T.t == "eof" or T.nl) then
      kotlinstart(s, at0)
      if T.t == "name" and T.v == "to" then fail(T.a, "D12", "dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b]") end
      if T.t == "name" and T.v == "as" then fail(T.a, "D2", ASHINT) end
      if is"?" then fail(T.a, "D2", sub(src, T.a, T.a + 1) == "??" and "dialectsh script writes '??' as '?:': x ?: default" or "dialectsh script has no ?: ternary: write if (c) a else b") end
      if match(sub(src, 1, T.a - 1), "[^%w_]new%s*$") or match(sub(src, 1, T.a - 1), "^new%s*$") then fail(T.a, "D2", "dialectsh script has no 'new': a data class is called as P(…); a file is read with run { cat f }, JSON with s.parseJson()") end
      local pw, ws = match(sub(src, 1, T.a - 1), "([%a_][%w_]*)([ \t]+)$")   -- if (c) echo yes: the body is a command
      if pw and (SHWORDS[pw] or sub(src, T.a, T.a) == "$") and not STMT0[pw] then fail(T.a - #ws - #pw, "D12", "a command in dialectsh script is run { " .. pw .. " … }") end
      do local m = SHLINE(src, at0) if m then fail(at0, "D12", m) end end
      fail(T.a, "D12", "one statement per line; put ';' between statements") end
    return s end
  -- a line that starts with + or - after a statement (val msg = "a"⏎  + "b" would quietly leave out "b", as Kotlin does)
  local function contop(l) if #l > 0 and T.nl and (is"+" or is"-") then
    fail(T.a, "D2", "a line that starts with '" .. T.v .. "' is a new statement (as in Kotlin), so the line above ends before it: put the '" .. T.v .. "' at the end of the line above; a value on its own line is (" .. T.v .. "x)") end end
  function stmts(top)
    local l, n0 = {}, nest
    while true do
      while accept";" do end
      if T.t == "eof" then return l end
      if is"}" then
        if not (top and lenient) then return l end
        bad = bad or {k = "syntax", m = "unexpected '}'", line = line(), pos = T.a} advance()
      elseif lenient then
        local s0 = T.a
        local ok, s = pcall(function(t) contop(l) return onestmt(t) end, top)
        if ok then l[#l + 1] = s
        elseif type(s) ~= "table" then error(s, 0)
        elseif stopped or s.k ~= "syntax" or s.eof then stopped = true error(bad or s, 0)
        else bad = bad or s nest = n0 resync(math.max(s.pos or T.a, s0)) end
      else contop(l) l[#l + 1] = onestmt(top) end
    end
  end
  local function block()                          -- '{' statements '}': {stmts, cl = line of '}'}
    expect"{" local snest = nest local so, su = enter() nest = 0
    local l = stmts() nest = snest leave(so, su)
    local cl = line() expect"}"
    return {stmts = l, cl = cl}
  end
  function trystmt()                              -- at 'try': try { } catch (e[: Kind]) { } … finally { }
    local t, l0 = T, line() advance()
    local s = {k = "try", l = l0, body = block()}
    while is"catch" do local cl0, ca = line(), T.a advance() expect"(" if T.t ~= "name" then unexpected("name") end local n, na = T.v, T.a advance()
      if T.t == "name" then fail(na, "D2", "a catch is written catch (" .. T.v .. ": " .. n .. "), or catch (" .. T.v .. ") for any") end
      local ty if accept":" then ty = istype() end expect")"
      s.catches = s.catches or {}
      if s.catch and not s.catch.t then fail(ca, "D27", "this catch is never reached: the catch above it has no kind and takes every error") end
      local so, su = enter() bind(n, na)
      s.catch = {n = n, na = na, l = cl0, b = block(), t = ty} s.catches[#s.catches + 1] = s.catch leave(so, su) end
    if is"finally" then local fl = line() advance() s.fin = {l = fl, b = block()} end
    if not s.catch and not s.fin then fail(t.a, "D18", "try needs catch or finally") end
    return s end
  local function body()                           -- of if/while/for/when: a block or one statement
    if is"{" then return block() end
    local so, su = enter() local st = statement() leave(so, su)
    return {stmts = {st}, cl = 0}
  end

  function lambda()
    local l0 = line() advance()                    -- '{'
    if (T.t == "str" or T.t == "name") and peek().v == ":" and not (T.t == "name" and (match(sub(src, T.z + 1, T.z + 2), "^::") or match(sub(src, T.z + 1, T.z + 300), "^[^}\n]-%->"))) then   -- Python's {"a": 1}; not { s: Int -> … }
      fail(T.a, "D2", "a map is written [a: 1] or [\"a b\": 1] in dialectsh script; { … } is a lambda") end
    local params, so, su
    -- Kotlin's destructured parameter { (k, v) -> }: a map's lambdas already get the key and the value
    if is"(" and match(sub(src, T.a, T.a + 200), "^%(%s*[%a_][%w_]*%s*,[%w_%s,]*%)%s*%->") then
      local ns = match(sub(src, T.a, T.a + 200), "^%(%s*([%w_%s,]-)%s*%)"):gsub("%s*,%s*", ", ")
      fail(T.a, "D2", "a lambda's parameters have no parentheses (no destructuring): a map's forEach, map, filter … give the key and the value, { " .. ns .. " -> … }; for a list of pairs write { p -> val (" .. ns .. ") = p … }") end
    do -- names followed by '->'
      local sT, spos = T, pos
      local ok, list = pcall(function()
        local ps = {}
        if is"->" then return ps end
        while true do if T.t ~= "name" then error("no") end ps[#ps + 1] = {T.v, T.a} advance()
          if is":" then advance() ps[#ps].ty = skiptype() end
          if is"," then advance() elseif is"->" then return ps else error("no") end end end)
      if not ok and type(list) == "table" then error(list, 0) end
      -- the parameters are bound before the token after '->' is read: a string's ${ } is read with the token
      so, su = enter()
      if ok then params = list for _, p in ipairs(params) do bind(p[1], p[2]) end advance() else T, pos = sT, spos end
    end
    local snest = nest nest = 0
    local l = stmts() nest = snest leave(so, su)
    local cl = line() expect"}"
    return {k = "lambda", params = params, body = l, l = l0, cl = cl}
  end

  -- when (x) { 1, 2 -> a; in r -> b; else -> c } and when { cond -> a; else -> b }: an if chain
  function whenexpr(valued)
    local l0, a0 = line(), T.a advance()
    local w = {k = "when", valued = valued, l = l0, arms = {}}
    if accept"(" then nest = nest + 1 w.subj = expr() nest = nest - 1 expect")" end
    if not is"{" then unexpected("'{'") end
    local s0 = nest nest = 0 advance()
    while true do
      while accept";" do end
      if is"}" then break end
      if w.haselse then fail(T.a, "D21", "else is the last branch of a when") end
      local arm = {l = line(), conds = {}}
      if accept"else" then w.haselse = true arm.els = true
      else repeat
          local neg = false
          if is"!" and peek().v == "in" then advance() neg = true end
          local negis = not neg and is"!" and peek().v == "is"
          if w.subj and (is"is" or negis) then advance() if negis then advance() end arm.conds[#arm.conds + 1] = {istype = istype(), neg = negis}
          elseif w.subj and (is"in" or neg) then advance() arm.conds[#arm.conds + 1] = {isin = true, neg = neg, e = expr()}
          else arm.conds[#arm.conds + 1] = {e = expr()} end
        until not accept"," end
      if not is"->" then unexpected("'->'") end advance()
      arm.b = body()
      w.arms[#w.arms + 1] = arm
      if not (T.nl or is";" or is"}") then fail(T.a, "D12", "one branch per line; put ';' between branches") end
    end
    w.close = line()
    if valued and not w.haselse then fail(T.a, "D13", "a when used as a value needs an else") end
    advance() nest = s0
    return w end
  function ifexpr()
    local l0 = line() advance() expect"(" nest = nest + 1 local c = expr() nest = nest - 1 expect")"
    local a = body()
    if not accept"else" then fail(T.a, "D13", "an if used as a value needs an else") end
    return {k = "ifx", c = c, a = a, b = is"if" and ifexpr() or body(), l = l0}
  end

  -- a block language: `name { … }` or `name(args) { … }`; the module reads its text (lib/dsh/blocks.lua lists them). Its `${ }`
  -- values (C.expr, C.name) are holes in its fragments, filled when the tree is emitted, before the module's lower runs.
  local C = {src = src, starts = starts, lineof = lineof, fail = fail, span = span, F = F, J = J, q = q, lead = lead, writer = fwriter, joinargs = rawjoin}
  local function hole(node, paren) local h = {} local f = {{0, h}} subs[#subs + 1] = {node = node, hole = h, frag = f, paren = paren} return f end
  C.expr = function(p, maybe) local e, after, q, bang = subexpr(p, maybe) return hole(e, true), after, q, bang end
  C.name = function(n, p) return hole({k = "name", n = n, at = p}) end
  local prologue = {}
  C.prologue = function(s) prologue[#prologue + 1] = s end
  -- fraction literals: made once when the chunk loads (__Q[i]), not at each evaluation; one per value
  -- (fields of C, their state in a block: this function is at Lua's limit of 200 locals)
  do local l, at = {}, {}
    function C.ratref(p, q, neg) local k = (neg and "-" or "") .. p .. "/" .. q local i = at[k]
      if not i then i = #l + 1 l[i] = "__d.Q(" .. p .. ", " .. q .. (neg and ", true)" or ")") at[k] = i end return "__Q[" .. i .. "]" end
    function C.ratflush() if #l > 0 then table.insert(prologue, 1, "local __Q = {" .. concat(l, ", ") .. "}") l, at = {}, {} end end end
  -- pre: the name and arguments a soft block's call form read already (cli(…) {)
  function blockexpr(pre)
    local n, p0, l0 = T.v, T.a, line() if pre then n, p0, l0 = pre.n, pre.p0, pre.l0 end
    local L = BLOCKS[n]
    if L.soft and not softused[n] then softused[n] = l0 end
    local cand = p0 == stmtat                       -- the block starts a statement
    local iter = p0 == iterat                       -- the block is what a for loop goes over
    local a = pre and pre.a
    if not pre then advance()
      if is"(" then if not L.args then fail(T.a, "D14", "'" .. n .. "' takes no arguments; write " .. n .. " { … }") end a = args() end end
    -- named values: sh(dir = out) { rm -rf -- "$dir" } gives sh the variable dir;
    -- awk(f, min = 3) { $2 > min } is awk(f, [min: 3]). Other blocks take their arguments in order
    if a and a.named then
      if not L.named then fail(a.named[1].at, "D8", "a block takes its arguments in order, not by name" .. (n == "run" and "; a value in run { } is written $x or ${e} in the block" or "")) end
      if L.named.check then for _, x in ipairs(a.named) do local why = L.named.check(x.n) if why then fail(x.at, "D8", why) end end end
      if L.named.map then local items = {} for _, x in ipairs(a.named) do items[#items + 1] = {k = "key", s = x.n, l = lineof(x.at)} items[#items + 1] = x.e end
        a[#a + 1] = {k = "map", l = lineof(a.named[1].at), items = items, at = a.named[1].at} a.named = nil end end
    if not is"{" then unexpected("'{'") end
    if T.nl then fail(T.a, "D14", "the '{' of a block stands on the line of its name") end
    local b = {name = n, at = p0, line = l0, open = T.a, stmt = cand}
    local ssubs = subs subs = {}
    if a then b.args = {} for i, x in ipairs(a) do b.args[i] = hole(x) end end
    if a and a.named then b.named = {} for i, x in ipairs(a.named) do b.named[i] = {n = x.n, at = x.at, f = hole(x.e)} end end
    if span then span("block", b.open, b.open, n) end          -- the editor finds the block around the cursor by these two
    local node, e
    if not L.fence and sub(src, T.a + 1, T.a + 1) == "{" then   -- re {{ \d{2} }} would be the text { \d{2} }
      fail(T.a, "D1", n .. " has no {{ }} fence (sh, awk and make have one), so the inner braces would be part of the text; for text that starts with '{' put a blank first: " .. n .. " { {…} }") end
    if L.fence and sub(src, T.a + 1, T.a + 1) == "{" then      -- name {{ raw text }}: nothing inside is scanned
      -- counted: {{{ … }}} ends at the first run of as many braces, so the text may hold fewer
      local k = #match(src, "^{+", T.a) local open, close = string.rep("{", k), string.rep("}", k)
      local z = find(src, close, T.a + k, true) if not z then fail(T.a, "D1", "unfinished " .. n .. " " .. open .. " … " .. close, true) end
      local rest = match(src, "^[^\n]*", z + k)
      if find(rest, close, 1, true) then fencehints[#fencehints + 1] = {z = z, line = lineof(z), m = "the " .. n .. " " .. open .. " … " .. close .. " ended here, at the first " .. close .. ", and another follows on this line; the text holds " .. close .. ": write " .. open .. "{ … " .. close .. "} (one brace more than the text has in a row)"} end
      b.fence = {a = T.a + k, z = z - 1, e = z + k} node, e = L.parse(C, b) e = z + k
    else node, e = L.parse(C, b) end
    -- --check: the block's own text is checked by the runtime (spec/10 "Checking a script"; L.verify says what to check)
    if opts.check and L.verify then local v = L.verify(b, node) if v then local bl = opts.check.blocks or {} opts.check.blocks = bl bl[#bl + 1] = v end end
    local inner = subs subs = ssubs
    if span then span("blockend", e - 1, e - 1, n) end
    seek(e)
    local chain = {}
    while L.methods and is"." and peek().t == "name" and L.methods[peek().v] do
      local at = T.a advance() local m = T.v advance()
      if not is"(" and #chain > 0 then seek(at) break end   -- run { … }.result().status: a property of the answer
      if not is"(" then unexpected("'('") end
      local ca = trailing(args())
      -- a chain method with options (sql { }.toTable(types = …)): L.chainopts[m] lists them
      if ca.named then local acc = L.chainopts and L.chainopts[m]
        if not acc then fail(ca.named[1].at, "D8", "'." .. m .. "' takes its arguments in order, not by name") end
        for _, x in ipairs(ca.named) do local ok = false for _, k in ipairs(acc) do if k == x.n then ok = true end end
          if not ok then fail(x.at, "D8", m .. " has no option '" .. x.n .. "'; its options are " .. concat(acc, ", ")) end end end
      chain[#chain + 1] = {n = m, at = at, args = ca}
    end
    b.stmt = cand and (T.t == "eof" or T.nl or is";" or is"}" or is"else")   -- nothing follows: the block is the statement
    b.ctx = b.stmt and "statement" or (iter and is")") and "iterate" or "value"   -- lowering context (statement, iteration or value)
    return {k = "block", L = L, b = b, node = node, chain = chain, subs = inner, l = l0}
  end

  -- fun f(a, b = 1) { … } / = e, and data class P(val x, val y = 0)
  local function fundecl(top)
    local l0, at = line(), T.a advance()
    if is"<" then fail(T.a, "D2", "dialectsh script has no generic functions: write fun name(x) without <T>: a parameter without a type takes any value, and one with a type (x: Number) is checked") end
    if T.t ~= "name" then unexpected("function name") end
    local n, na = T.v, T.a advance()
    if is"." then fail(na, "D2", "dialectsh script has no extension functions: write fun name(s: " .. n .. ", …) and call name(x, …)") end
    if top then topnames[n] = true end
    bind(n, na, true) local so, su = enter()
    expect"(" nest = nest + 1
    local ps = {}
    if not is")" then repeat
        if T.t ~= "name" then unexpected("parameter name") end bind(T.v, T.a)
        if T.v == "vararg" and peek().t == "name" then fail(T.a, "D2", "dialectsh script has no vararg: take a list, and call f([a, b])") end
        local p = {n = T.v, at = T.a} advance()
        if accept":" then p.ty = skiptype() end
        if accept"=" then p.default = expr() end
        ps[#ps + 1] = p until not accept"," or is")" end
    nest = nest - 1 expect")"
    local rty if accept":" then rty = skiptype() end
    local f = {k = "fun", n = n, na = na, params = ps, l = l0, at = at, top = top, rty = rty}
    if accept"=" then f.e = expr() f.cl = 0
    else
      if not is"{" then unexpected("'{' or '='") end
      local snest = nest nest = 0 advance()
      f.body = stmts() nest = snest
      f.cl = line() expect"}"
    end
    leave(so, su)
    return f
  end
  local function dataclass(top)
    local l0, at = line(), T.a advance() advance()    -- 'data' 'class'
    if T.t ~= "name" then unexpected("class name") end
    local n, na = T.v, T.a advance()
    if top then topnames[n] = true end
    bind(n, na, true)
    expect"(" nest = nest + 1
    local ps = {}
    if not is")" then repeat
        local var = is"var" if is"val" or is"var" then advance() end
        if T.t ~= "name" then unexpected("property name") end
        local p = {n = T.v, at = T.a, var = var} advance()
        for _, o in ipairs(ps) do if o.n == p.n then fail(p.at, "D3", "'" .. p.n .. "' is already a property") end end
        if accept":" then p.ty = skiptype() end
        if accept"=" then p.default = expr() end
        ps[#ps + 1] = p until not accept"," or is")" end
    nest = nest - 1 expect")"
    if is"{" then fail(T.a, "D2", "a data class has no body in dialectsh script: write its functions outside, taking it: fun total(m) = m.a + m.b") end
    if is":" then fail(T.a, "D2", "a data class has no supertypes in dialectsh script (an error class is data class E(val message), thrown as it is)") end
    return {k = "data", n = n, na = na, params = ps, l = l0, at = at, top = top}
  end
  -- if (run { test … }): a command block's output is never a Boolean, so its own
  -- answer is named, as D29 does in filter { }
  local function cond() expect"(" nest = nest + 1 local c = expr() nest = nest - 1 expect")"
    if c.k == "block" and c.L.commands then local verb = false
      for _, x in ipairs(c.chain) do if ANSWER[x.n] or x.n == "start" or x.n == "run" then verb = true end end
      if not verb then fail(c.b.at, "D29", "a condition needs a Boolean, and " .. c.b.name .. " { … } gives the command's output as text: to test whether the command succeeds write " .. c.b.name .. " { … }.ok()") end end
    return c end

  function statement(top)
    local t, l0 = T, line()
    if is"val" or is"var" then
      local kind = T.v advance()
      if is"(" then -- destructuring
        advance() local names = {}
        repeat if T.t ~= "name" then unexpected("name") end names[#names + 1] = {n = T.v, at = T.a} if top then topnames[T.v] = true end advance() if accept":" then names[#names].ty = skiptype() end until not accept","
        expect")" expect"="
        -- the names are in scope after their value (spec/16 L7)
        local e = expr() for _, x in ipairs(names) do bind(x.n, x.at) end
        return {k = "destr", kind = kind, names = names, e = e, l = l0, at = t.a, top = top}
      end
      if T.t ~= "name" then unexpected("name") end
      local n, na = T.v, T.a advance()
      if top then topnames[n] = true end
      local ty if accept":" then ty = skiptype() end
      if not accept"=" then
        if T.t == "name" and T.v == "by" then unexpected() end if kind == "val" then fail(na, "D15", "a val needs a value") end
        bind(n, na) return {k = "decl", kind = kind, n = n, na = na, l = l0, at = t.a, top = top, ty = ty} end
      local e = expr() bind(n, na)
      return {k = "decl", kind = kind, n = n, na = na, e = e, l = l0, at = t.a, top = top, ty = ty}
    end
    if is"fun" then return fundecl(top) end
    if t.t == "name" and t.v == "import" and peek().t == "name" and peek().v == "block" then   -- import block.NAME: a library block
      if not top then fail(t.a, "B2", "import stands at the top of the script") end
      advance() advance() expect"." if T.t ~= "name" then unexpected("block name") end
      local n, at = T.v, T.a advance()
      if rawget(BLOCKS, n) or getmetatable(BLOCKS).__index[n] then return {k = "nop", l = lineof(at)} end
      local ok, m = pcall(require, "block_" .. n)
      if not ok then fail(at, "B2", type(m) == "string" and m:find("^DSH_BLOCK_PATH: ") and m or "no library block '" .. n .. "' (block_" .. n .. ".lua on DSH_BLOCK_PATH)") end
      local L = libblock(n, m and m.block) if not L then fail(at, "B2", "block_" .. n .. ".lua is not a library block (block = {library = true, parse, lower})") end
      if topnames[n] then fail(at, "D3", "'" .. n .. "' is already a name") end
      BLOCKS[n] = L return {k = "nop", l = lineof(at)} end
    if t.t == "name" and t.v == "data" and peek().t == "kw" and peek().v == "class" then return dataclass(top) end
    if is"when" then return whenexpr(false) end
    if is"if" then
      advance() local s = {k = "if", l = l0, arms = {}}
      s.arms[1] = {c = cond(), b = body()}
      while is"else" do
        local el = line() advance()
        if is"if" then advance() s.arms[#s.arms + 1] = {c = cond(), b = body(), el = el}
        else s.els = {b = body(), el = el} break end
      end
      return s
    end
    if is"while" then advance() local c = cond() return {k = "while", c = c, body = body(), l = l0} end
    if is"for" then
      advance() expect"(" nest = nest + 1
      local names = {}
      if accept"(" then repeat if T.t ~= "name" then unexpected("name") end names[#names + 1] = {n = T.v, at = T.a} advance() until not accept"," expect")"
      else if T.t ~= "name" then unexpected("loop variable") end names[1] = {n = T.v, at = T.a} advance() end
      -- Java's for (String l : xs)
      if T.t == "name" and (peek().v == ":" or peek().v == "in") then fail(names[1].at, "D2", "dialectsh script's loop is for (" .. T.v .. " in xs): no type before the name") end
      local fty if accept":" then fty = skiptype() end
      expect"in" iterat = T.a local e = expr() nest = nest - 1 expect")"
      local so, su = enter() for _, x in ipairs(names) do bind(x.n, x.at) end
      local b = body() leave(so, su)
      return {k = "for", names = names, e = e, body = b, l = l0, ty = fty}
    end
    if is"break" or is"continue" then local w = T.v advance() return {k = "jump", w = w, at = t.a, l = l0} end
    if is"return" then
      advance()
      if T.nl or is"}" or is";" or T.t == "eof" then return {k = "ret", at = t.a, l = l0} end
      return {k = "ret", at = t.a, l = l0, e = expr()}
    end
    if is"throw" then advance() return {k = "throw", e = expr(), l = l0} end
    if is"try" then return trystmt() end
    -- expression or assignment
    stmtat = t.a
    local e = expr()
    local lv = e.k == "name" or e.k == "idx" or (e.k == "get" and not e.safe)
    if is"=" or is"+=" or is"-=" or is"*=" or is"/=" or is"%=" then
      if not lv then fail(T.a, "D19", "only a name, x[i] or x.name can be assigned") end
      local opv = T.v ~= "=" and sub(T.v, 1, 1) or nil advance()
      return {k = "assign", lv = e, op = opv, rhs = expr(), l = l0}
    end
    if (is"++" or is"--") and not T.nl then
      if not lv then fail(T.a, "D19", "only a name, x[i] or x.name can be counted") end
      local opv = sub(T.v, 1, 1) advance()
      return {k = "assign", lv = e, op = opv, l = l0}
    end
    return {k = "expr", e = e, l = l0}
  end

  -- the file ------------------------------------------------------------------
  do local cr = find(src, "\r[^\n]") or find(src, "\r$") if cr then fail(cr, "D2", "a carriage return without a line feed") end end
  do local b = sub(src, 1, 3) == "\239\187\191" and 3 or 0
    if sub(src, b + 1, b + 2) == "#!" then pos = match(src, "^[^\n]*()") end end
  advance()
  local tree, value
  if opts.value then                               -- the prompt's `= e`: one expression, shown
    if T.t == "eof" then fail(T.a, "D20", "'=' needs an expression") end
    value = expr() if T.t ~= "eof" then fail(T.a, "D20", "'=' shows one expression") end
  else tree = stmts(true) if T.t ~= "eof" then fail(T.a, "D2", "unexpected '" .. tostring(T.v) .. "'", nil, true) end end
  if bad then error(bad, 0) end
  -- the prompt: a line that is only xs.size, xs[0] or xs.sum() has no effect but its value; the runtime says once how to see it
  local probe
  if opts.probe and not opts.tree and tree and #tree == 1 and tree[1].k == "expr" and (tree[1].e.k == "get" or tree[1].e.k == "idx" or tree[1].e.k == "mcall") then
    value, tree, probe = tree[1].e, nil, tree[1].e.k == "mcall" and "" or (src:gsub("^%s+", ""):gsub("%s+$", "")) end   -- a call may have changed something: not offered again
  if opts.tree then return tree or {value} end

  -- resolve: scopes and names --------------------------------------------------
  local scope
  local ctx = {kind = "top", loops = {}}          -- function, lambda, try, when or if-expression: the boundary for return/break/continue
  local labels = 0
  local curfun                                    -- the top-level function (or data class) being resolved: what it uses
  local curbody                                   -- the fun whose body is being resolved (nil: plain code of the script or line)
  local discards = 0
  -- the fun whose body is being resolved: a `return value` marks it
  local curret
  -- --check (opts.check, a list): an error of the names (D3, D5 …) is kept and the next statement is resolved, so one run
  -- finds them all; the state a statement may leave half done is put back. recover[k](s): what a failed statement still
  -- declares, so its names do not fail again further on. One table, as the compiler's locals are near Lua's limit
  local CK = {on = opts.check, recover = {}}
  function CK.keep(e) if type(e) ~= "table" or e.k ~= "syntax" then error(e, 0) end CK.on[#CK.on + 1] = e end
  local function open() scope = {vars = {}, up = scope} end
  local function shut() scope = scope.up end
  local function declare(n, kind, p)
    if sub(n, 1, 2) == "__" then fail(p, "D3", "names starting with '__' are reserved") end
    if BLOCKS[n] and not BLOCKS[n].soft then fail(p, "D3", "'" .. n .. "' is a block language and cannot be a name") end
    if n == "_" then discards = discards + 1        -- '_' (Kotlin, Go): declared any number of times, never read
      local v = {n = n, kind = kind, lua = (ses and scope.top and "__s." or "") .. "__discard" .. discards, top = scope.top}
      if scope.top then scope.order[#scope.order + 1] = v end return v end
    local o = scope.vars[n]                       -- a hoisted function is declared first; the error goes to the later of the two
    if o then fail(o.node and o.node.na and o.node.na > p and o.node.na or p, "D3", "'" .. n .. "' is already declared in this block") end
    local v = {n = n, kind = kind, lua = (ses and scope.top and "__s." or "") .. luaname(n), top = scope.top}
    scope.vars[n] = v if scope.top then scope.order[#scope.order + 1] = v end return v end
  local function lookup(n) local s = scope while s do local v = s.vars[n] if v then return v end s = s.up end end
  local named = {}                                -- how often each name was used: `val x = if (…) x …` names itself
  local onexitat                                 -- the first line that names onExit: level 3 refuses the script before it starts
  local laterp                                    -- while a default is resolved: the names of the parameters after it
  -- inside the trailing lambda of an http verb: Ktor's names get their hint
  local inhttp = 0
  local function hintof(n, p)
    -- the name starts its line, and the line reads as a command (ls -la): the whole run { } is shown
    if p and match(sub(src, starts[lineof(p)], p - 1), "^%s*$") then local m = SHLINE(src, p) if m then return "; " .. m end end
    local h = KOTLINNAME[n] and "; " .. KOTLINNAME[n] or inhttp > 0 and KTORNAME[n] and "; " .. KTORHINT or ENVLIKE(n)
    if h ~= "" then return h end
    -- a misspelt name: the closest one in scope or in the prelude
    local c = {}
    for k in pairs(PRELUDE) do c[#c + 1] = k end
    for k in pairs(PRELUDE16) do c[#c + 1] = k end
    local sc = scope
    while sc do for k in pairs(sc.vars) do c[#c + 1] = k end sc = sc.up end
    return nearhint(c, n) or ""
  end
  local function use(e, write)                    -- a name node: e.v (a declared name), e.pre (the prelude) or e.free (the editor)
    local n, p = e.n, e.at
    if laterp and laterp[n] then fail(p, "D5", "'" .. n .. "' is a later parameter; a default sees only the parameters before it (as in Kotlin): put " .. n .. " first") end
    named[n] = (named[n] or 0) + 1
    local v = lookup(n)
    if v then
      if write and v.kind ~= "var" then fail(p, "D4", "'" .. n .. "' is a " .. (v.kind == "fun" and "function" or v.kind == "param" and "parameter" or "val") .. "; only a var can be assigned") end
      -- a script's top-level val or var is known before its line in function bodies (spec/10 "Hoisting"), not in plain code
      if v.pending then
        if not curbody then if PRELUDE[n] and not write then e.pre = true if n == "onExit" and not onexitat then onexitat = lineof(p) if CK.on then CK.on.onexit = onexitat end end if n == "task" then C.tasks = true end return end fail(p, "D5", "unknown name '" .. n .. "'" .. hintof(n, p)) end
        -- the names of spec/16 (L5) are newer than many scripts: there the later top-level declaration wins, as before them
        if PRELUDE[n] and not PRELUDE16[n] then fail(v.at, "D3", "'" .. n .. "' is used as the prelude's " .. n .. " in a function above (line " .. lineof(p) .. "); a top-level " .. v.kind .. " of that name would take its place there: choose another name") end end
      e.v = v v.ref = true
      -- a function of a block (or of a prompt line) exists from its definition on: named in the plain code before it, D26;
      -- named in the body of another function there, a stub until then (v.fwd) gives a runtime error if called too early
      if v.node and v.node.blockfun and not v.node.defined then
        if v.owner == curbody then fail(p, "D26", "'" .. n .. "' is used before its definition" .. (ses and v.top and " later on this line; at the prompt a line runs in order: define it first"
          or " on line " .. v.node.l .. "; a function in a block exists from its definition on (the functions of a block may call each other)")) end
        v.fwd = true end
      if curfun and v.top and not ses then if v.kind == "fun" then curfun.fdeps[#curfun.fdeps + 1] = v.node else curfun.deps[#curfun.deps + 1] = v end end
      return end
    if PRELUDE[n] then if write then fail(p, "D4", "'" .. n .. "' cannot be assigned") end e.pre = true if n == "onExit" and not onexitat then onexitat = lineof(p) if CK.on then CK.on.onexit = onexitat end end
      -- a task script: its top-level cli(args) leaves the task names to the task runner (lib/dsh/cli.lua)
      if n == "task" then C.tasks = true end return end
    if lenient then e.free = true return end
    if n == "it" then fail(p, "D5", "'it' exists only in a lambda without named parameters") end
    if n == "_" then fail(p, "D5", "'_' discards a value and cannot be read; give it a name") end
    fail(p, "D5", "unknown name '" .. n .. "'" .. hintof(n, p))
  end
  -- a '/' in the arithmetic of a count (take, drop, repeat …) or a range end: '/' is
  -- exact, so the place takes it only when it divides; an error that would wait for odd data is one here, naming the
  -- spellings. An index may be a map key, and text takes any number with a decimal form: those are checked at run time
  local function quot(e) while e and e.k == "paren" do e = e.e end
    if not e then return end
    if e.k == "arith" then if e.op == "/" then return e end return quot(e.a) or quot(e.b) end
    if e.k == "neg" then return quot(e.x) end end
  local function noquot(e, where)
    local qn = quot(e) if not qn then return end
    fail(qn.at, "D34", "a quotient " .. where .. ": '/' is exact, so this works only when the division comes out whole (xs.size / 2 fails for an odd size); write a div b (toward zero), a.floorDiv(b), or (a / b).roundToInt()") end
  local INTM = set"take drop takeLast dropLast chunked windowed subList getOrNull removeAt elementAt repeat padStart padEnd substring"
  local function boundary(kind, fn, node) local saved = ctx ctx = {kind = kind, loops = {}, up = saved, node = node} fn() ctx = saved end
  -- return/break/continue inside try { } or catch { }: those bodies are closures, so the statement
  -- returns a tag; each try crossed on the way out passes it on ("prop"), the outermost one carries it out ("local")
  local function crosstries(tag)
    local c, crossed = ctx, {}
    while c.kind == "try" and (tag == "r" or #c.loops == 0) do crossed[#crossed + 1] = c.node c = c.up end
    for i, t in ipairs(crossed) do t.disp = t.disp or {} t.disp[tag] = i == #crossed and "local" or "prop" end
    return c, #crossed > 0, crossed[#crossed] end

  local RX, RS, TY = {}, {}, {}
  local rxtype
  local function rx(e) local f = RX[e.k] if f then f(e) end end
  local function rxs(l)
    -- the functions of a block know each other
    if not scope.top then for _, s in ipairs(l) do if s.k == "fun" or s.k == "data" then
      local ok, v = pcall(declare, s.n, "fun", s.na) if not ok then if not CK.on then error(v, 0) end CK.keep(v) v = scope.vars[s.n] end
      if v then v.node, v.owner = s, curbody end s.blockfun = true end end end
    if not CK.on then for _, s in ipairs(l) do RS[s.k](s) end return end
    for _, s in ipairs(l) do
      local sc, cx, nl, cf, cb, cr, lp, ih = scope, ctx, #ctx.loops, curfun, curbody, curret, laterp, inhttp
      local ok, e = pcall(RS[s.k], s)
      if not ok then CK.keep(e)
        scope, ctx, curfun, curbody, curret, laterp, inhttp = sc, cx, cf, cb, cr, lp, ih
        for i = #ctx.loops, nl + 1, -1 do ctx.loops[i] = nil end
        if CK.recover[s.k] then pcall(CK.recover[s.k], s) end end end end
  local function rxbody(b) open() rxs(b.stmts) shut() end
  local function rxargs(a)
    local n = #a - (a.trail and 1 or 0)
    for i = 1, n do rx(a[i]) end
    for _, x in ipairs(a.named or {}) do rx(x.e) end
    if a.trail then rx(a[#a]) end end
  local function two(e) rx(e.a) rx(e.b) end
  RX.name = use
  RX.str = function(e) for _, x in ipairs(e.parts) do if x.node then rx(x.node) end end end
  RX.paren = function(e) rx(e.e) end
  RX.list = function(e) for _, x in ipairs(e.items) do rx(x) end end
  RX.map = RX.list
  RX.neg = function(e) rx(e.x) end
  RX["not"] = RX.neg
  RX.arith, RX.elvis, RX["in"], RX.cmp, RX.eq, RX["and"], RX["or"] = two, two, two, two, two, two, two
  RX.range = function(e) two(e) noquot(e.a, "as a range end") noquot(e.b, e.op == "step" and "as a step" or "as a range end") end
  RX.nn = function(e) rx(e.e) end
  RX.get = function(e) rx(e.o) end
  RX.idx = function(e) rx(e.o) rx(e.i) end
  RX.mcall = function(e) if HTTPOPTS[e.m] and e.args.trail and e.args[#e.args] and e.args[#e.args].k == "lambda" then e.args[#e.args].httplam = true end
    rx(e.o) rxargs(e.args) if INTM[e.m] then for _, x in ipairs(e.args) do noquot(x, "as the count or index of " .. e.m) end end end
  -- the query of a span edit (spec/16 §7.3): a literal is checked here; a template would paste text into a query
  do local mcall = RX.mcall
    RX.mcall = function(e) mcall(e)
      local q = (e.m == "yamlSet" or e.m == "tomlSet" or e.m == "jsonSet") and e.args[1]
      if not (q and q.k == "str") then return end
      for _, x in ipairs(q.parts) do if x.node then fail(q.at or e.at, "D1", e.m .. ": a string template as the query would paste text into it; write sel { … ${x} … }, where a hole is bound as a value") end end
      local text = q.parts[1] and q.parts[1].lit or ""
      local ok, r = pcall(require("selq").parse, text)
      if not ok then fail(q.at or e.at, "D1", "sel: " .. (type(r) == "table" and r.m or tostring(r)) .. " (in the query " .. text .. ")") end end end
  RX.call = function(e) rx(e.f) rxargs(e.args)
    if e.f.k == "name" and e.f.pre then local n = e.f.n
      if (n == "repeat" or n == "exit") and e.args[1] then noquot(e.args[1], "as the count of " .. n) end end end
  local tailtry
  RX.lambda = function(e) if e.httplam then inhttp = inhttp + 1 local ok, r = pcall(RX.lambda0, e) inhttp = inhttp - 1 if not ok then error(r, 0) end return end RX.lambda0(e) end
  RX.lambda0 = function(e) boundary("lambda", function() open()
      local itv if e.params then for _, p in ipairs(e.params) do p.v = declare(p[1], "param", p[2]) if p.ty then p.tyspec = TY.spec(p.ty) end end else itv = declare("it", "param", e.l) end
      rxs(e.body) shut()
      e.pv = itv or (e.params and #e.params == 1 and e.params[1].v) or nil
      e.one = e.params and #e.params == 1 or (itv and itv.ref)
      e.useit = itv and itv.ref and true end) end   -- one parameter: Kotlin's map lambdas would get an entry
  -- a branch of an if or when used as a value must end in a value: a declaration, an assignment,
  -- a loop or an if without else there would give null quietly
  local function failline(l, code, m) error({k = "syntax", m = m .. " [" .. code .. "]", line = l, code = code, pos = starts[l] or 1}, 0) end
  local STMTWORD = {decl = "a declaration", destr = "a declaration", assign = "an assignment", ["while"] = "a loop", ["for"] = "a loop",
    fun = "a function declaration", data = "a class declaration", try = "a try", nop = "an import"}
  local function valuebranch(b, l0, what)
    local s = b.stmts[#b.stmts]
    if not s then failline(l0, "D25", "an empty branch of " .. what .. " used as a value; its value would be null") end
    if s.k == "if" then
      if not s.els then failline(s.l, "D25", "an if without else ends a branch of " .. what .. " used as a value; when no branch runs its value would be null") end
      for _, arm in ipairs(s.arms) do valuebranch(arm.b, s.l, what) end valuebranch(s.els.b, s.l, what) return end
    if s.k == "when" then
      if not s.haselse then failline(s.l, "D25", "a when without else ends a branch of " .. what .. " used as a value; when no branch runs its value would be null") end
      for _, arm in ipairs(s.arms) do valuebranch(arm.b, arm.l, what) end return end
    if STMTWORD[s.k] then failline(s.l, "D25", "a branch of " .. what .. " used as a value ends in " .. STMTWORD[s.k] .. "; its value would be null") end end
  -- try as a value: its body and catches end in a value; return/break/continue cannot leave it (it is a closure)
  -- a try that ends a branch of a value if/when/try is that value too; one that ends a lambda only when every body of it
  -- ends in a value (a lambda may end in a statement: task("b") { try { … } finally { … } })
  function tailtry(stmts) local s = stmts[#stmts]
    if not s then return end
    if s.k == "if" then for _, arm in ipairs(s.arms) do tailtry(arm.b.stmts) end if s.els then tailtry(s.els.b.stmts) end return end
    if s.k == "when" then for _, arm in ipairs(s.arms) do tailtry(arm.b.stmts) end return end
    if s.k == "try" then stmts[#stmts] = {k = "expr", e = {k = "tryx", s = s, l = s.l}, l = s.l} end end
  RX.tryx = function(e) tailtry(e.s.body.stmts) for _, c in ipairs(e.s.catches or {}) do tailtry(c.b.stmts) end
    boundary("tryexpr", function() RS.try(e.s) end)
    valuebranch(e.s.body, e.l, "a try") for _, c in ipairs(e.s.catches or {}) do valuebranch(c.b, c.l, "a try") end end
  RX.ifx = function(e) rx(e.c) tailtry(e.a.stmts) if e.b.k ~= "ifx" then tailtry(e.b.stmts) end boundary("ifexpr", function() rxbody(e.a) if e.b.k == "ifx" then rx(e.b) else rxbody(e.b) end end)
    valuebranch(e.a, e.l, "an if") if e.b.k ~= "ifx" then valuebranch(e.b, e.l, "an if") end end
  local function rxwhen(e)
    if e.subj then rx(e.subj) end
    local function arms() for _, arm in ipairs(e.arms) do for _, c in ipairs(arm.conds) do if c.istype then rxtype(c.istype) else rx(c.e) end end rxbody(arm.b) end end
    if e.valued then for _, arm in ipairs(e.arms) do tailtry(arm.b.stmts) end boundary("when", arms) for _, arm in ipairs(e.arms) do valuebranch(arm.b, arm.l, "a when") end else arms() end end
  RX.when = rxwhen
  RX.is = function(e) rx(e.a) rxtype(e.t) end
  RX.block = function(e)
    if e.L.shvars and e.node and e.node.text and e.node.at then   -- sh { … $dir … }: sh's unset variable, not the val dir
      local own = e.L.shvars.own(e.node.text)
      for _, x in ipairs(e.b.named or {}) do own[x.n] = true end
      for _, u in ipairs(e.L.shvars.uses(e.node.text)) do local v = not own[u.n] and lookup(u.n)
        if v and (v.kind == "val" or v.kind == "var" or v.kind == "param") then
          fail(e.node.at + u.at, "E25", "$" .. u.n .. " in sh { } is sh's variable (unset unless the environment has it), not the script's " .. u.n .. ", which goes in by name: sh(" .. u.n .. " = " .. u.n .. ") { … \"$" .. u.n .. "\" … }") end end end
    -- sql quotes, jq, awk: a $name or name the block's language reads as its own
    if e.node and e.node.strays and #e.node.strays > 0 then
      -- awk(…, map literal, …) { }: the names its map literals give, in any place; a literal string or
      -- list is files; any other argument may be a map, so the names are not known here
      local given = {}
      if e.node.strays[1].awk and e.b.args then for i = 1, #e.b.args do local a = e.subs[i].node
        if a and a.k == "map" then for i = 1, #a.items, 2 do local k = a.items[i] if k.k == "key" then given[k.s] = true elseif k.k == "str" and k.parts[1] and k.parts[1].lit and #k.parts == 1 then given[k.parts[1].lit] = true end end
        elseif not (a and (a.k == "str" or a.k == "list")) then given = nil break end end end
      if given then for _, u in ipairs(e.node.strays) do local v = not given[u.n] and lookup(u.n)
        if v and (v.kind == "val" or v.kind == "var" or v.kind == "param") then fail(u.at, u.code, u.hint) end end end end
    for _, x in ipairs(e.subs) do rx(x.node) end
    for _, c in ipairs(e.chain) do rxargs(c.args) end end

  function rxtype(t)                              -- is T: a built-in kind, or a data class (by its declaration)
    local v = lookup(t.tn)
    if v and v.pending then                       -- a script's top-level val below: plain code does not see it yet
      if not curbody and ISKINDS[t.tn] then t.kind = t.tn return end
      fail(v.at, "D3", "'" .. t.tn .. "' is used as a kind above (line " .. lineof(t.at) .. "); a top-level " .. v.kind .. " of that name would take its place there: choose another name") end
    if v and v.node and v.node.k == "data" then
      if v.node.blockfun and not v.node.defined and v.owner == curbody then
        fail(t.at, "D26", "'" .. t.tn .. "' is used before its definition" .. (ses and v.top and " later on this line; at the prompt a line runs in order: define it first" or " on line " .. v.node.l .. "; a class in a block exists from its definition on")) end
      t.cid = serial .. ":" .. v.node.at return end   -- also above a hoisted one
    if v and v.params and v.params.what == "data class" then t.sv = v return end   -- an earlier prompt line's: the class P is now
    if ISKINDS[t.tn] and not v then t.kind = t.tn return end
    if ISKINDS[t.tn] then fail(t.at, "D5", "'" .. t.tn .. "' is a " .. (v.kind == "fun" and "function" or v.kind) .. " here, not the kind " .. t.tn .. "; choose another name for it") end
    fail(t.at, "D5", "'" .. t.tn .. "' is not a kind; is takes " .. ISLIST .. " or a data class") end
  -- declared types: TY.spec(t) is the runtime's text of a type (an unknown name is D5),
  -- TY.check a literal against it at compile time (D33), TY.wrap a value checked when it runs

  function TY.spec(t)
    if t.fn then
      local a = {} for i, x in ipairs(t.ps or {}) do a[i] = TY.spec(x) end a[#a + 1] = t.r and TY.spec(t.r) or "Any?"
      return "Function<" .. concat(a, ",") .. ">" .. (t.nullable and "?" or "") end
    local n, k = t.n, nil
    local v = lookup(n)
    if v and v.node and v.node.k == "data" then k = "=" .. serial .. ":" .. v.node.at .. "|" .. n
    elseif v and v.params and v.params.what == "data class" then k = "=" .. v.params.cid .. "|" .. n
    elseif v and not v.pending and TYALIAS[n] then fail(t.at, "D5", "'" .. n .. "' is a " .. (v.kind == "fun" and "function" or v.kind) .. " here, not the type " .. n .. "; choose another name for it")
    elseif TYALIAS[n] then k = TYALIAS[n]
    else fail(t.at, "D5", "unknown type '" .. n .. "'" .. (TYHINT[n] and "; " .. TYHINT[n] or "") .. "; a type is one of " .. ISLIST .. ", Unit, a data class, or (A) -> B") end
    local o = k
    if t.args then
      local want = (k == "List" or k == "Sequence") and 1 or k == "Map" and 2 or 0
      if want == 0 then fail(t.at, "D33", n .. " takes no type arguments") end
      if #t.args ~= want then fail(t.at, "D33", n .. (want == 2 and " takes two type arguments: Map<K, V>" or " takes one type argument: " .. n .. "<T>")) end
      local a = {} for i, x in ipairs(t.args) do a[i] = TY.spec(x) end
      if k ~= "Sequence" then o = o .. "<" .. concat(a, ",") .. ">" end end
    return o .. (t.nullable and "?" or "") end
  function TY.lit(e) while e.k == "paren" do e = e.e end
    if e.k == "neg" then return TY.lit(e.x) end
    if e.k == "num" then if e.v:find("^%-?0[xX]") or not e.v:find("[.eE]") then return "Int" end
      local v = exactnum(e.v) or exactnum((e.v:gsub("^%-", ""))) return math.type(v) == "integer" and "Int" or "Rational" end
    if e.k == "str" then return "String" elseif e.k == "bool" then return "Boolean" elseif e.k == "null" then return "null"
    elseif e.k == "list" then return "List" elseif e.k == "map" or e.k == "emptymap" then return "Map" elseif e.k == "lambda" then return "Function" end end
  local LITOK = {Rational = {Int = true}, Number = {Int = true, Rational = true}}
  function TY.check(e, t, spec, what)
    if not e then return end
    local lk = TY.lit(e) if not lk then return end
    local k = spec:match("^[^<?]*")
    if k == "Unit" then if lk == "null" then return end
      fail(e.at or t.at, "D33", what .. " is declared Unit, which is no value, but it gives " .. (lk == "Int" and "an integer" or "a " .. lk) .. "; drop ': Unit' to give a value") end
    if lk == "null" then if t.nullable then return end
    elseif k == "Any" or k == lk or (LITOK[k] and LITOK[k][lk]) then return end
    local shown = spec:gsub("=[^|]*|", "")
    fail(e.at or t.at, "D33", what .. " is declared " .. shown .. ", but its value is " .. (lk == "Int" and "an integer" or lk == "null" and "null" or "a " .. lk) ..
      (lk == "null" and "; declare it " .. shown .. "? if null is meant" or k == "Double" and (lk == "Int" or lk == "Rational") and "; a decimal is exact in dialectsh script (a Rational): declare it Number or Rational, or write x.toDouble()" or
       k == "Int" and lk == "Rational" and "; it is not an integer" or k == "String" and (lk == "Int" or lk == "Rational" or lk == "Boolean") and "; for text write it in quotes, or x.toString()" or "")) end
  function TY.wrap(e, spec, what) return {k = "tyck", e = e, spec = spec, what = what, l = e.l, at = e.at} end
  -- a declared name x (with its value e): the spec, and e checked
  function TY.decl(x, ty, what, e)
    local sp = TY.spec(ty) x.tyspec = sp TY.check(e, ty, sp, what) return sp end
  -- an expression without effects: as the last line of a { } function body its value is surely lost (D23)
  local INERT = {num = true, bool = true, null = true, name = true, emptymap = true, lambda = true, key = true}
  local function inert(e)
    if INERT[e.k] then return true end
    if e.k == "str" then for _, x in ipairs(e.parts) do if x.node and not inert(x.node) then return false end end return true end
    if e.k == "paren" or e.k == "nn" then return inert(e.e) end
    if e.k == "list" or e.k == "map" then for _, x in ipairs(e.items) do if not inert(x) then return false end end return true end
    if e.k == "neg" or e.k == "not" then return inert(e.x) end
    if e.k == "get" then return inert(e.o) end
    if e.k == "idx" then return inert(e.o) and inert(e.i) end
    if e.a and e.b and (e.k == "arith" or e.k == "range" or e.k == "elvis" or e.k == "in" or e.k == "cmp" or e.k == "eq" or e.k == "and" or e.k == "or") then return inert(e.a) and inert(e.b) end
    return false end
  local shadows = 0
  -- the parameter names of a fun or data class, with what a call must give: req[i] for one without a default (D8 at the call)
  local function pnames(s, what) local l = {req = {}, what = what, n = s.n, cid = what == "data class" and serial .. ":" .. s.at or nil}
    for i, p in ipairs(s.params) do l[i] = p.n if not p.default then l.req[i] = true end end return l end
  local function param(p)                         -- a parameter that hides an outer name gets its own Lua name: `fun f(x = x)`
    local outer = lookup(p.n) p.v = declare(p.n, "param", p.at)
    if outer then shadows = shadows + 1 p.v.lua = "__p" .. shadows .. "_" .. p.v.lua end end
  local function vdecl(n, kind, p)               -- a script's top-level ones were declared ahead (pending): now they are here
    local v = scope.top and not ses and scope.vars[n] if v and v.pending and v.at == p then v.pending = nil return v end
    return declare(n, kind, p) end
  function CK.recover.decl(s) if not s.v then s.v = vdecl(s.n, s.kind, s.na) end end
  function CK.recover.destr(s) for _, n in ipairs(s.names) do pcall(vdecl, n.n, s.kind, n.at) end end
  -- val x = a ?: return / break / continue (Kotlin): the jump is a statement after the declaration, when x is null
  local function elvisjump(s, key)               -- a ?: b ?: return: the chain is right-nested; the jump ends it
    local e, up = s[key], nil
    while e and e.k == "elvis" and e.b.k == "elvis" do up, e = e, e.b end
    if not (e and e.k == "elvis" and e.b.k == "jumpx") then return end
    s.jump = e.b.s if up then up.b = e.a else s[key] = e.a end end
  RX.throwx = function(e) rx(e.e) end
  RX.jumpx = function(e) fail(e.at, "D2", "'" .. e.w .. "' as a value only after ?: that gives a val, a var or a name its value: val x = a ?: " .. e.w) end
  RS.decl = function(s) elvisjump(s, "e") local k = named[s.n] or 0 if s.e then rx(s.e) end
    if s.jump then local k2 = named[s.n] or 0 RS[s.jump.k](s.jump) s.jumpref = (named[s.n] or 0) > k2 end s.selfref = (named[s.n] or 0) > k s.v = vdecl(s.n, s.kind, s.na) s.v.pos, s.v.line = s.at, s.l
    if s.ty then local w = s.kind .. " " .. s.n local sp = TY.decl(s, s.ty, w, s.e) s.v.tyspec = sp
      if not s.e and not s.ty.nullable then fail(s.na, "D33", w .. ": " .. sp .. " needs a value, or declare it " .. sp .. "?") end
      -- val n: Int = x ?: return: the check is of the value that stays, after the jump took the null
      if s.e and s.jump then s.tyj, s.tyw = sp, w elseif s.e then s.e = TY.wrap(s.e, sp, w) end end end
  RS.destr = function(s) rx(s.e) s.vs = {} for i, n in ipairs(s.names) do s.vs[i] = vdecl(n.n, s.kind, n.at) s.vs[i].pos, s.vs[i].line = s.at, s.l if n.ty then s.vs[i].tyspec = TY.decl(n, n.ty, s.kind .. " " .. n.n) end end end
  local function defaults(ps, i) local p = ps[i] if not p.default then return end
    laterp = {} for j = i + 1, #ps do laterp[ps[j].n] = true end rx(p.default) laterp = nil end
  RS.fun = function(s)
    local v = (s.top or s.blockfun) and scope.vars[s.n] or declare(s.n, "fun", s.na) s.v = v s.defined = true
    v.params = pnames(s, "fun")
    local saved = curfun if s.top then curfun = s s.deps, s.fdeps = {}, {} end
    -- fun f() = run { … }: the body is a value, so the block would give its output as
    -- text and a call as a statement would show nothing; the two meanings are spelt apart
    if s.e and s.e.k == "block" and s.e.L.commands then local verb = false
      for _, c in ipairs(s.e.chain) do if ANSWER[c.n] or c.n == "start" or c.n == "run" then verb = true end end
      if not verb then fail(s.e.b.at, "D32", "fun " .. s.n .. "() = " .. s.e.b.name .. " { … } would give the command's output as text, so a call as a statement would show nothing: to run the command write fun " .. s.n .. "() { " .. s.e.b.name .. " { … } }; for its output write = " .. s.e.b.name .. " { … }.text()") end end
    local sret, sbody = curret, curbody curret, curbody = s, s   -- defaults are part of the function: they run at its calls
    boundary("fun", function() open()
      -- a default sees the parameters before it (Kotlin's fun f(a, b = a * 2))
      for i, p in ipairs(s.params) do defaults(s.params, i) param(p) if p.ty then TY.decl(p, p.ty, "parameter " .. p.n .. " of " .. s.n, p.default) end end
      if s.rty then s.rtyspec = TY.spec(s.rty) end
      if s.e then rx(s.e) if s.rtyspec then TY.check(s.e, s.rty, s.rtyspec, "the value of " .. s.n) s.e = TY.wrap(s.e, s.rtyspec, "the value of " .. s.n) end else rxs(s.body) end
      shut() end)
    curret, curbody = sret, sbody
    if not s.e and not s.hasret then              -- a { } body without `return value`: it gives no value
      local last = s.body[#s.body]
      if last and last.k == "expr" and inert(last.e) then
        failline(last.l, "D23", "the value of this line is lost: a function with { } gives a value only by return; write 'return …', or 'fun " .. s.n .. "(…) = …'") end
      local ends = last and (last.k == "throw" or (last.k == "expr" and last.e.k == "call" and last.e.f.k == "name" and last.e.f.pre and last.e.f.n == "exit"))
      if not ends then v.novalue = true end end
    curfun = saved end
  RS.data = function(s)
    local v = (s.top or s.blockfun) and scope.vars[s.n] or declare(s.n, "fun", s.na) s.v = v s.defined = true
    v.params = pnames(s, "data class")
    local saved, sbody = curfun, curbody curbody = s
    if s.top then curfun = s s.deps, s.fdeps = {}, {} end
    open() for i, p in ipairs(s.params) do defaults(s.params, i) param(p) if p.ty then TY.decl(p, p.ty, "property " .. p.n .. " of " .. s.n, p.default) end end shut() curbody = sbody
    curfun = saved end
  RS.nop = function() end
  RS.when = rxwhen
  RS["if"] = function(s) for _, arm in ipairs(s.arms) do rx(arm.c) rxbody(arm.b) end if s.els then rxbody(s.els.b) end end
  local function loop(s) ctx.loops[#ctx.loops + 1] = s labels = labels + 1 s.label = "__c" .. labels rxbody(s.body) ctx.loops[#ctx.loops] = nil end
  RS["while"] = function(s) rx(s.c) loop(s) end
  RS["for"] = function(s) rx(s.e) open() for _, n in ipairs(s.names) do n.v = declare(n.n, "val", n.at) end if s.ty then s.tyspec = TY.spec(s.ty) end loop(s) shut() end
  RS.jump = function(s)
    local tag = s.w == "break" and "b" or "c"
    local c = ctx while c.kind == "try" and #c.loops == 0 do c = c.up end
    local lp = c.loops[#c.loops]
    if not lp then fail(s.at, "D16", "'" .. s.w .. "' outside a loop" .. (c.kind ~= "top" and c.kind ~= "fun" and " (" .. (CTXWORD[c.kind] or "a " .. c.kind) .. " is in between" .. (c.kind == "tryexpr" and "; a statement try lets it through" or "") .. ")" or "")) end
    local _, intry, outer = crosstries(tag) s.intry = intry if outer then outer.loop = lp end
    if s.w == "continue" then lp.used = true s.loop = lp end end
  RS.ret = function(s) if s.e and curret then curret.hasret = true end
    local c c, s.intry = crosstries("r")
    if c.kind ~= "fun" then fail(s.at, "D17", c.kind == "lambda" and "no return in a lambda; its last expression is its value" or c.kind == "top" and "no return at the top level; use exit(n)" or "no return inside " .. (CTXWORD[c.kind] or c.kind) .. (c.kind == "tryexpr" and "; write a statement try that assigns a var, or returns, in its bodies" or
    (c.kind == "ifexpr" or c.kind == "when") and "; write it as a statement whose branches return, or give null and test it: val x = (if (…) … else null) ?: return" or "")) end
    if s.e then rx(s.e) end
    if curret and curret.rtyspec and c.kind == "fun" then local w = "the value of " .. curret.n
      if s.e then TY.check(s.e, curret.rty, curret.rtyspec, w) end s.e = TY.wrap(s.e or {k = "null", l = s.l}, curret.rtyspec, w) end end
  RS.throw = function(s) rx(s.e) end
  RS.try = function(s)
    boundary("try", function() rxbody(s.body) end, s)
    for _, c in ipairs(s.catches or {}) do if c.t then rxtype(c.t) end
      boundary("try", function() open() c.v = declare(c.n, "val", c.na) rxs(c.b.stmts) shut() end, s) end
    if s.fin then boundary("finally", function() rxbody(s.fin.b) end) end end
  RS.assign = function(s) if s.lv.k == "name" and not s.op then elvisjump(s, "rhs") end
    if s.lv.k == "name" then use(s.lv, true) else rx(s.lv) end if s.rhs then rx(s.rhs) end if s.jump then RS[s.jump.k](s.jump) end
    local v = s.lv.k == "name" and s.lv.v
    -- a typed var: every value it takes, x += 1 too
    if v and v.tyspec and s.jump then s.tyj, s.tyw = v.tyspec, "var " .. s.lv.n end
    if v and v.tyspec and not s.jump then
      if s.op then s.rhs = {k = "arith", op = s.op, a = {k = "name", n = s.lv.n, at = s.lv.at, v = v}, b = s.rhs or {k = "num", v = "1", l = s.l}, at = s.lv.at} s.op = nil end
      TY.check(s.rhs, {at = s.lv.at, nullable = v.tyspec:sub(-1) == "?"}, v.tyspec, "var " .. s.lv.n) s.rhs = TY.wrap(s.rhs, v.tyspec, "var " .. s.lv.n) end end
  RS.expr = function(s) elvisjump(s, "e") rx(s.e) if s.jump then RS[s.jump.k](s.jump) end end   -- a ?: return as a statement

  if ses then open() for n, k in pairs(ses.names) do scope.vars[n] = {kind = k, lua = "__s." .. luaname(n), params = ses.params and ses.params[n]} end end   -- earlier lines: a scope around the line
  open() scope.top = true scope.order = {} local top = scope
  local tops = {}                                 -- top-level functions and data classes: known on every line (hoisted)
  -- under --check a name declared twice is kept as an error and the first declaration stays
  function CK.ahead(n, kind, p) local ok, v = pcall(declare, n, kind, p) if ok then return v end if not CK.on then error(v, 0) end CK.keep(v) end
  -- at the prompt a line runs in order: its functions exist from their definitions on
  for _, s in ipairs(tree or {}) do if s.k == "fun" or s.k == "data" then local v = CK.ahead(s.n, "fun", s.na) if v then v.node = s tops[#tops + 1] = s end
    if ses then s.blockfun = true end end end
  -- a script's top-level vals and vars: function bodies may name them before their line
  if not ses then for _, s in ipairs(tree or {}) do
    if s.k == "decl" then local v = CK.ahead(s.n, s.kind, s.na) if v then v.pending, v.at = true, s.na end
    elseif s.k == "destr" then for _, n in ipairs(s.names) do local v = CK.ahead(n.n, s.kind, n.at) if v then v.pending, v.at = true, n.at end end end end end
  if value then rx(value) else rxs(tree) end
  -- fun main() that nothing calls: a script runs from its first line
  if not ses then for _, f in ipairs(tops) do if f.k == "fun" and f.n == "main" and f.v and not f.v.ref then
    local ok, e = pcall(fail, f.na, "D35", "fun main() is never called: a script runs from its first line and has no entry point; call main() at the end, or write the code at the top level")
    if CK.on then CK.keep(e) else error(e, 0) end end end end
  -- the errors of the names are all told; the code is made only when there are none (its own errors, D36 …, come one by one)
  if CK.on and #CK.on > 0 then return nil end
  -- Lua allows 200 locals in a chunk: a script's top-level names past the 100th are fields of __g;
  -- locals and the values of an expression share 255 registers, so 100 names leave room for literals of CHUNK values nested three deep
  local spilled = false
  if not ses and #top.order > 100 then spilled = true for i, v in ipairs(top.order) do if i > 100 then v.lua = "__g." .. luaname(v.n) end end end
  if ses then opts.declared, opts.params = {}, {} for n, v in pairs(top.vars) do opts.declared[n] = v.kind opts.params[n] = v.params end end
  -- hoisting (spec/10-dsh.md): a script's top-level functions exist before its first line runs. One that uses top-level vals
  -- (itself or through the functions it calls) is ready once the last of them has its value; called before, it names that line.
  local hoist = not ses and #tops > 0
  local marks = {}                                -- position of a val's statement -> functions it makes ready
  if hoist then
    local function later(a, b) return b and (not a or b.pos > a.pos or (b.pos == a.pos and b.n > a.n)) end
    for _, f in ipairs(tops) do for _, v in ipairs(f.deps) do if later(f.rd, v) then f.rd = v end end end
    repeat local changed = false
      for _, f in ipairs(tops) do for _, g in ipairs(f.fdeps) do if later(f.rd, g.rd) then f.rd = g.rd changed = true end end end
    until not changed
    for _, f in ipairs(tops) do if f.rd then local m = marks[f.rd.pos] or {} marks[f.rd.pos] = m m[#m + 1] = f.v.lua .. " = __d.ready(" .. f.v.lua .. ")" end end
    for _, v in ipairs(top.order) do v.pre = true end   -- every top-level name is a local of line 1, so the jumps below enter no scope
  end

  -- emit: tree -> fragments -----------------------------------------------------
  local EX, ES = {}, {}
  local function E(e) return EX[e.k](e) end
  local function istest(x, t)                    -- the Lua test of `x is T`
    local k = t.sv and "__d.cidof(" .. t.sv.lua .. ")" or q(t.cid or t.kind)
    return J(F(lead(x), "__d.is("), x, ", " .. k .. ((t.cid or t.sv) and ", true" or ", false") .. (t.nullable and ", true)" or ")")) end
  local emitstmts, valuestmt, mixedtry
  local function body(b, valued) return emitstmts(b.stmts, valued), b.cl end
  local function loc(v) local h = sub(v.lua, 1, 4) return (h == "__s." or h == "__g." or v.pre) and "" or "local " end   -- a session name (or a spilled one) is a field, not a local
  local function fill(x, f) x.hole.f = f local t = x.frag t[1] = nil for i, p in ipairs(f) do t[i] = p end for k, v in pairs(f) do if type(k) ~= "number" then t[k] = v end end end

  EX.num = function(e)
    if not e.v:find("[.eE]") or e.v:find("^0[xX]") then local f = F(e.l, luaint(e.v)) f.num = true f.lit = true f.max = litmax(tonumber(e.v)) return f end
    local v = exactnum(e.v)          -- a number with a point or an exponent is exact: 0.1 is 1/10 (spec/10 "Numbers")
    if not v then fail(e.at, "D2", "the number " .. e.v .. " has no exact value that fits in 64 bits; for an approximate value write " .. e.v .. ".toDouble()") end
    if type(v) == "table" then local f = F(e.l, C.ratref(v[1], v[2])) f.rat = v return f end
    local f = F(e.l, luaint(tostring(v))) f.num = true f.lit = true f.max = litmax(v) return f end
  EX.raw = function(e) return F(e.l, e.lua) end
  EX.tyck = function(e) local x = E(e.e) local f = J(F(lead(x) > 0 and lead(x) or e.l or 0, "__d.ty("), x, ", " .. q(e.spec) .. ", " .. q(e.what) .. ")") f.call = true return f end
  local function tyline(v, spec, what) return " " .. v .. " = __d.ty(" .. v .. ", " .. q(spec) .. ", " .. q(what) .. ")" end
  EX.bool = function(e) local f = F(e.l, e.v) f.bool = true f.lit = true return f end
  EX.null = function(e) local f = F(e.l, "nil") f.lit = true f.null = true return f end
  EX.key = function(e) return F(e.l, q(e.s)) end
  EX.name = function(e)
    local f = F(lineof(e.at), e.v and e.v.lua or e.pre and (luaname(e.n) == e.n and "__d." .. e.n or "__d[" .. q(e.n) .. "]") or e.n) f.var = e.v return f end
  EX.str = function(e)
    local parts, l0 = e.parts, e.l
    local f
    if #parts == 0 then f = F(l0, '""') f.lit = true f.str = ""
    else
      local vals = false for _, x in ipairs(parts) do if x.node then vals = true end end
      if not vals then
        f = {} for i, x in ipairs(parts) do f[#f + 1] = {i == 1 and l0 or x.line, (i > 1 and ".. " or "") .. q(x.lit)} end
        if #parts > 1 then f[1][2] = "(" .. f[1][2] f[#f][2] = f[#f][2] .. ")" end
        f.lit = true f.str = #parts == 1 and parts[1].lit or nil
      else
        -- a null in a template is an error that names the hole; the names ride along
        local nm = {} for i, x in ipairs(parts) do nm[i] = x.node and (x.src or "?"):gsub("[\1\n]", " ") or "" end
        f = F(l0, "__d.tcat(" .. q(concat(nm, "\1")))
        for i, x in ipairs(parts) do f[#f + 1] = {0, ", "}
          if x.node then local v
            -- a.b in a template: a missing key is named as the cause (__d.tget)
            if x.node.k == "get" and not x.node.safe then local o = E(x.node.o) v = J(F(lead(o), "__d.tget("), o, ", " .. q(x.node.m) .. ", " .. q(nm[i]) .. ")") v.call = true
            else v = E(x.node) if x.dot then v = J(F(lead(v), "__d.tdot("), v, ", " .. q(x.dot) .. ", " .. q(nm[i]) .. ")") v.call = true end end
            if v.null then fail(x.node.at or e.at, "D2", "null in a template: a template does not turn null into the text null; to show the word write it as text") end if x.paren then v = J("(", v, ")") end if e.globq then v = J("__d.globq(", v, ")") end for _, p in ipairs(v) do f[#f + 1] = p end else f[#f + 1] = {x.line, q(x.lit)} end end
        f[#f + 1] = {0, ")"} f.call = true
      end
    end
    f.kind = "string" return f end
  EX.paren = function(e) local x = E(e.e) local f = J(F(e.l, "("), x, ")") f.bool = x.bool f.range = x.range f.kind = x.kind return f end
  EX.emptymap = function(e) local f = F(e.l, "__d.M()") f.call = true return f end
  local function items(e) local o = {} for i, x in ipairs(e.items) do o[i] = E(x) end return o end
  EX.list = function(e) local f = literal(e.l, false, items(e)) f.call = true f.kind = "list" return f end
  EX.map = function(e) local f = literal(e.l, true, items(e)) f.call = true return f end
  local curlambda
  -- the script's functions by what Lua sees of them (line, parameters, the first one's Lua name), for call traces
  -- (spec/10 "Call traces"): "line.n.first" (n parameters, or v for a lambda that takes it) -> name ("" for a lambda).
  -- A catch body, a value if and the like are functions of the compiler's own and are not listed; a named one wins a shared key.
  -- A named one or a lambda gets parameters of its own at the end (FN.hide), unused, so its key is its alone: one without
  -- parameters would share the compiler's function() (a try body on its line), and two on one line would share one
  -- FN.at: key -> name; FN.order: the keys in order
  local FN = {at = {}, order = {}, key = function(l, n, first) return l .. "." .. n .. "." .. (n ~= "v" and first or "") end}
  local function fnat(l, n, first, name) local k = FN.key(l, n, first) local o = FN.at[k]
    if o == nil then FN.order[#FN.order + 1] = k end
    if o == nil or o == "" then FN.at[k] = name end end
  -- the names of a named function's parameters, then the ones it gets so that its key is new: -> the head's names
  function FN.hide(l, names, name)
    local h = {} for i, x in ipairs(names) do h[i] = x end
    if #h == 0 then h[1] = "__tr" end
    while FN.at[FN.key(l, #h, h[1])] ~= nil do h[#h + 1] = "__tr" .. #h end
    fnat(l, #h, h[1], name) return h end
  -- (below: a table map { } lambda's static shape, and its Lua text)
  local lamshape, shapelit
  EX.lambda = function(e)
    local saved = curlambda curlambda = e
    -- (one with no parameter that does not use it has none: { 5 } is a () -> Int as well, M.needs)
    local names = {} if e.params then for i, p in ipairs(e.params) do names[i] = p.v.lua end elseif e.useit then names[1] = "it" end
    -- one with parameters gets hidden ones as a named function does; one that uses it
    -- takes ... and its key ("v") is a lambda's alone
    if e.useit then fnat(e.l, "v", names[1], "") else names = FN.hide(e.l, names, "") end
    -- a lambda that uses it, called with no argument: Kotlin's it would be the outer lambda's (or not compile); dsh's would be
    -- null quietly, so it is an error
    -- (registered, __d.itl, so that a map's method gives it the entry where it is stored in a value: NT.kvf)
    local head = e.useit and "__d.itl(function(...) local it = __d.itarg(...) " or "function(" .. concat(names, ", ") .. ") "
    if e.params then for _, p in ipairs(e.params) do if p.tyspec then head = head .. tyline(p.v.lua, p.tyspec, "parameter " .. p[1]) .. " " end end end
    local f = J(F(e.l, head), emitstmts(e.body, true), F(e.cl, e.useit and "return nil end)" or "return nil end")) f.fn = true curlambda = saved
    -- a lambda whose shape is seen, stored or passed (val f = { [b: it.a] }; t.map(f)): its value carries the shape, so
    -- naming it gives the same columns as writing it inline (spec/16 §15.1); the inline map's call has it already
    local sh = not e.inmap and lamshape(e)
    if sh then f = J(F(e.l, "__d.lshape("), f, F(e.cl, ", " .. shapelit(sh) .. ")")) f.fn = true end
    return f end
  EX.tryx = function(e) local f = J(F(e.l, "(function() local __r; "), ES.try(e.s, nil, true, e.lam).f, " return __r end)()") f.call = true f.iife = true return f end
  EX.ifx = function(e)
    local c = E(e.c)
    local a = body(e.a, "value")
    local b, cl
    if e.b.k == "ifx" then local x = E(e.b) b = J(F(lead(x), "do return ("), x, ") end") cl = 0 else b, cl = body(e.b, "value") end
    local f = J(F(e.l, "(function() if "), cb(c), " then ", a, " else ", b, F(cl, " end return nil end)()")) f.call = true f.iife = true
    return f end
  local wn = 0
  local function emitwhen(e, bv, stmtform)        -- bv: the branches give the value (a when as a value, or the last statement of a lambda)
    local valued, w = e.valued and not stmtform, nil   -- stmtform: a value when written as statements that assign or return (no closure)
    if e.subj then wn = wn + 1 w = "__w" .. wn end
    local o = J(F(e.l, (valued and "(function() " or "do ") .. (w and "local " .. w .. " = " or "")))
    if w then o = J(o, E(e.subj), "; ") end
    local first = true
    for _, arm in ipairs(e.arms) do
      if arm.els then o = J(o, first and F(arm.l, "if true then ") or F(arm.l, " else "))
      else local c
        for _, cd in ipairs(arm.conds) do local x = not cd.istype and E(cd.e) local t
          if cd.istype then t = istest(F(arm.l, w), cd.istype) if cd.neg then t = J(F(arm.l, "(not "), t, ")") end
          elseif cd.isin then t = J(F(lead(x), cd.neg and "(not __d.has(" or "__d.has("), x, ", " .. w .. (cd.neg and "))" or ")"))
          elseif w then t = J(F(lead(x), "__d.weq(" .. w .. ", "), x, ", 'a when branch')")
          else t = cb(x) end
          c = c and J(c, " or ", t) or t end
        o = J(o, F(arm.l, first and "if " or " elseif "), c, " then ") end
      o = J(o, (body(arm.b, bv))) first = false
    end
    if first then return J(o, F(e.close, valued and "return nil end)()" or "end")) end
    return J(o, F(e.close, valued and " end return nil end)()" or " end end")) end
  EX.when = function(e) local f = emitwhen(e, "value") f.call = true f.iife = true return f end
  -- a value if/when where its value is assigned or returned: statements, not a closure per evaluation.
  -- bv: {to = lua} assigns the value, {ret = tag} or true returns it
  local function isvalueif(e) return e.k == "ifx" or (e.k == "when" and e.valued) end
  function valuestmt(e, bv)
    if e.k == "when" then return emitwhen(e, bv, true) end
    local a = body(e.a, bv)
    local b, cl
    if isvalueif(e.b) and e.b.k == "ifx" then b = valuestmt(e.b, bv) cl = 0 else b, cl = body(e.b, bv) end
    return J(F(e.l, "if "), cb(E(e.c)), " then ", a, " else ", b, F(cl, " end")) end
  EX.block = function(e)
    for _, x in ipairs(e.subs) do local f = E(x.node) if x.paren then f = J("(", f, ")") end fill(x, f) end
    local chain = {}
    for i, c in ipairs(e.chain) do local a = {} for j, x in ipairs(c.args) do a[j] = E(x) end
      if c.args.named then a.named = {} for j, x in ipairs(c.args.named) do a.named[j] = {n = x.n, at = x.at, f = E(x.e)} end end
      chain[i] = {n = c.n, at = c.at, args = a} end
    local f = e.L.lower(C, e.b, e.node, chain)
    f.runstmt = e.b.stmt and f.runstmt
    return f end
  EX.get = function(e) local o = E(e.o) local f = J(F(lead(o), e.safe and "__d.sget(" or "__d.get("), o, ", " .. q(e.m) .. ")") f.call = true return f end
  EX.idx = function(e) local o, i = E(e.o), E(e.i) local f = J(F(lead(o), "__d.idx("), o, ", ", i, ")") f.call = true return f end
  EX.nn = function(e) local x = E(e.e) local f = J(F(lead(x), "__d.nn("), x, ")") f.call = true return f end
  -- consumers that drop a lambda's value: a mixed try at its end is fine there (D28 is for lambdas whose value may be used)
  local DROPS = {forEach = true, forEachIndexed = true, task = true, test = true, watch = true, ["repeat"] = true}
  -- consumers known to use a lambda's value: D28 is checked there only (a user's function may drop it)
  local USES = set"map mapIndexed mapNotNull flatMap filter filterNot filterIndexed sortedBy sortedByDescending groupBy associateBy associateWith fold reduce sumOf maxBy minBy any all none count first last firstOrNull find partition let getOrElse mapValues takeWhile dropWhile replace replaceFirst"
  local MAPKV = set"forEach map filter mapValues count"
  local function markdrops(n, a) for _, x in ipairs(a) do if x.k == "lambda" then x.drops, x.uses, x.stmtok = DROPS[n], USES[n], n == "let" or n == "getOrElse" end end end   -- x?.let { run { … } } is a statement as often as a value: no D29
  -- the static shape of a table map { } lambda (spec/16 §15.1): "same" (its
  -- parameter, or the parameter's copy(…)), a list of names (a map literal with literal keys, none twice), an if or
  -- when whose branches all give one shape; nil for anything else (the first result decides at run time)
  function lamshape(lam)
    local pv = lam.pv
    local function keysof(m)
      if m.k == "emptymap" then return {} end
      local ks, seen = {}, {}
      for i = 1, #m.items, 2 do local k, n = m.items[i], nil
        if k.k == "key" then n = k.s elseif k.k == "str" and #k.parts == 1 and k.parts[1].lit and not k.parts[1].node then n = k.parts[1].lit end
        if not n or n == "" or seen[n] then return nil end
        seen[n] = true ks[#ks + 1] = n end
      return ks end
    local function same(a, b)
      if a == nil or b == nil then return nil end
      if a == "same" or b == "same" then return a == b and a or nil end
      if #a ~= #b then return nil end
      for i = 1, #a do if a[i] ~= b[i] then return nil end end
      return a end
    local ofstmts
    local function of(e)
      while e.k == "paren" do e = e.e end
      if e.k == "name" then return pv and e.v == pv and "same" or nil end
      if e.k == "mcall" and e.m == "copy" and not e.safe and not e.trailonly and e.o.k == "name" and pv and e.o.v == pv then
        local a = e.args
        if a.copy or (#a == 1 and not a.named and (a[1].k == "map" or a[1].k == "emptymap") and keysof(a[1])) then return "same" end
        return nil end
      if e.k == "map" or e.k == "emptymap" then return keysof(e) end
      if e.k == "ifx" then return same(ofstmts(e.a.stmts), e.b.k == "ifx" and of(e.b) or e.b.stmts and ofstmts(e.b.stmts)) end
      if e.k == "when" and e.haselse then local r = "?"
        for _, arm in ipairs(e.arms) do local s = ofstmts(arm.b.stmts) if r == "?" then r = s else r = same(r, s) end if r == nil then return nil end end
        return r ~= "?" and r or nil end
      return nil end
    function ofstmts(st)
      local s = st[#st]
      if not s then return nil end
      if s.k == "expr" then return of(s.e) end
      if s.k == "when" then return of(s) end
      if s.k == "if" and s.els then local r = ofstmts(s.els.b.stmts)
        for _, arm in ipairs(s.arms) do r = same(r, ofstmts(arm.b.stmts)) end
        return r end
      return nil end
    return ofstmts(lam.body) end
  function shapelit(sh) if sh == "same" then return '"same"' end local t = {} for i, n in ipairs(sh) do t[i] = q(n) end return "{" .. concat(t, ", ") .. "}" end
  EX.mcall = function(e)
    if e.o.k == "num" and e.m == "toDouble" and #e.args == 0 and not e.trailonly and not e.args.copy and not e.args.named then
      local d = tonumber(e.o.v) * 1.0
      if d == math.huge then fail(e.o.at, "D2", "the number " .. e.o.v .. " is past the largest Double (1.7976931348623157e308)") end
      local t = string.format("%.17g", d) if not t:find("[.eEn]") then t = t .. ".0" end
      return F(e.o.l, "(" .. t .. ")") end
    local o, m, a = E(e.o), e.m, e.args e.okind = o.kind
    markdrops(m, a)
    -- a server is left out (spec/16 §11): D5 when the script compiles, as an unknown name
    if (m == "serve" or m == "socket") and e.o.k == "name" and e.o.n == "http" and e.o.pre then fail(e.at, "D5", "http has no method '" .. m .. "'; dialectsh scripts have no " .. (m == "serve" and "server" or "raw sockets")) end
    local tsh = m == "map" and not e.safe and not a.copy and a[#a] and a[#a].k == "lambda" and lamshape(a[#a]) or nil
    if tsh then a[#a].inmap = true end
    if not e.trailonly and o.kind and KINDM[o.kind] and not KINDM[o.kind][m] then fail(e.at, "D22", KINDNAME[o.kind] .. " has no method '" .. m .. "'" .. (KINDPROP[o.kind] and KINDPROP[o.kind][m] and "; it is a property: write ." .. m or (m == "toSet" or m == "toMutableSet") and NOSET or otherhint(o.kind, m) or m == "input" and o.kind == "list" and "; .input(…) feeds commands: jq takes its input as jq(value) { … }, awk as awk(files) { … } or a command's .input" or o.kind == "string" and m == "size" and "; its length is .length" or nearhint(KINDM[o.kind], m) or "")) end
    local fa = {}
    if a.copy then local kv = {} for _, x in ipairs(a.named) do kv[#kv + 1] = F(lineof(x.at), q(x.n)) kv[#kv + 1] = E(x.e) end fa[1] = J(F(0, "__d.M("), joinargs(kv), ")")
    elseif a.named then
      -- options (spec/16 L1): on a receiver of a known kind the names are checked here; the box comes before the lambda
      local ko = o.kind and KINDOPTS[o.kind]
      -- http.get(…) and the other verbs on the prelude's http: the option names are checked here (lib/pure/dnet.lua's lists)
      if e.o.k == "name" and e.o.n == "http" and e.o.pre and HTTPOPTS[m] then
        for _, x in ipairs(a.named) do local ok = false for _, k in ipairs(HTTPOPTS[m]) do if k == x.n then ok = true end end
          if not ok then fail(x.at, "D8", m .. " has no option '" .. x.n .. "'; its options are " .. concat(HTTPOPTS[m], ", ")) end end end
      if not (o.kind and KINDM[o.kind]) and not OPTNAMES[m] then fail(a.named[1].at, "D8", m .. " takes no options (no name = value); named arguments work for functions declared with fun (and copy) and for a method's options") end
      if not (o.kind and KINDM[o.kind]) and ANYOPTS[m] then
        for _, x in ipairs(a.named) do if not ANYOPTS[m][x.n] then fail(x.at, "D8", m .. " has no option '" .. x.n .. "'; its options are " .. concat(ANYOPTS[m], ", ")) end end end
      if o.kind and KINDM[o.kind] then local acc = ko and ko[m]
        if not acc then fail(a.named[1].at, "D8", KINDNAME[o.kind] .. "'s " .. m .. " takes no options (no name = value)") end
        for _, x in ipairs(a.named) do local ok = false for _, k in ipairs(acc) do if k == x.n then ok = true end end
          if not ok then fail(x.at, "D8", m .. " has no option '" .. x.n .. "'; its options are " .. concat(acc, ", ")) end end end
      local n = #a - (a.trail and 1 or 0)
      for i = 1, n do fa[i] = E(a[i]) end
      local kv = {} for _, x in ipairs(a.named) do kv[#kv + 1] = F(lineof(x.at), q(x.n)) kv[#kv + 1] = E(x.e) end
      fa[#fa + 1] = J(F(0, "__d.N("), joinargs(kv), ")")
      if a.trail then fa[#fa + 1] = E(a[#a]) end
      local f
      if e.safe then f = J(F(lead(o), "__d.smt("), o, ", " .. q(m) .. ", function() return ", joinargs(fa), " end)")
      elseif tsh then f = J(F(lead(o), "__d.tmap("), o, ", " .. shapelit(tsh) .. ", false, ", joinargs(fa), ")")
      else f = J(F(lead(o), "__d.m("), o, ", " .. q(m) .. ", ", joinargs(fa), ")") end
      f.call = true return f
    else for i, x in ipairs(a) do fa[i] = E(x) end end
    local f
    -- a map's forEach/map/filter/mapValues pass k, v: a one-parameter lambda (Kotlin's entry) is refused there at run time
    local last = a[#a] local one = MAPKV[m] and last and last.k == "lambda" and last.one and #a == 1 and not a.copy
    local dm = one and "__d.m1(" or "__d.m("
    if tsh then f = J(F(lead(o), "__d.tmap("), o, ", " .. shapelit(tsh) .. ", " .. tostring(one and true or false) .. ", ", joinargs(fa), ")") f.call = true return f end
    if e.trailonly then f = J(F(lead(o), e.safe and (one and "__d.sm1(" or "__d.sm(") or dm), o, ", " .. q(m) .. ", ", joinargs(fa), ")")
    elseif e.safe and one then f = J(F(lead(o), "__d.sm1("), o, ", " .. q(m) .. ", ", joinargs(fa), ")")   -- a lambda has no effects to delay
    elseif e.safe and #fa > 0 then f = J(F(lead(o), "__d.smt("), o, ", " .. q(m) .. ", function() return ", joinargs(fa), " end)")   -- x?.f(args): args only when x is not null
    else f = J(F(lead(o), e.safe and "__d.sm(" or dm), o, ", " .. q(m), #fa > 0 and ", " or "", joinargs(fa), ")") end
    f.call = true return f end
  -- pure arguments: their order cannot be seen
  local PURE = {num = true, bool = true, null = true, lambda = true, emptymap = true}
  local function pure(x) if x.k == "str" then for _, p in ipairs(x.parts) do if p.node then return false end end return true end return PURE[x.k] end
  -- named arguments: a fun declared by name gets them in its parameters (missing ones are null, so defaults apply); they are
  -- evaluated in source order (bound first when that differs from the parameters' order); a prelude function gets them as a map
  -- before a trailing lambda (task("b", deps = ["a"]) { }). Returns the argument list, and the source-order values if bound first.
  local function namedcall(e, a)
    local callee = e.f.k == "name" and e.f
    local v = callee and callee.v
    if lenient then local l = {} for i = 1, #a do l[i] = E(a[i]) end for _, x in ipairs(a.named or {}) do l[#l + 1] = E(x.e) end return l end
    if v and v.params then
      local slots, n, order, nodes = {}, #v.params, {}, {}
      local npos = #a - (a.trail and 1 or 0)
      local function sig() local t = {} for i, pn in ipairs(v.params) do t[i] = pn .. ((v.params.req and not v.params.req[i]) and " = …" or "") end
        return (v.params.what or "fun") .. " " .. (v.params.n or callee.n) .. "(" .. concat(t, ", ") .. ")" end
      if npos + (a.trail and 1 or 0) > n then fail(e.at, "D8", "too many arguments: " .. sig()) end
      for i = 1, npos do slots[i] = a[i] order[#order + 1] = i end
      for _, x in ipairs(a.named or {}) do local k
        for i, pn in ipairs(v.params) do if pn == x.n then k = i end end
        if not k then fail(x.at, "D8", "no parameter '" .. x.n .. "'") end
        if slots[k] then fail(x.at, "D8", "'" .. x.n .. "' is given twice") end slots[k] = x.e order[#order + 1] = k end
      if a.trail then if slots[n] then fail(e.at, "D8", "the trailing lambda and '" .. v.params[n] .. "' both give the last parameter") end slots[n] = a[#a] order[#order + 1] = n end
      if v.params.req then for i = 1, n do if v.params.req[i] and not slots[i] then
        fail(e.at, "D8", "no argument for '" .. v.params[i] .. "': " .. sig() .. (a.trail and i < n and "; a trailing lambda gives the last parameter" or "")) end end end
      local last = 0 for i = 1, n do if slots[i] then last = i end end
      local prev, inorder = 0, true
      for _, k in ipairs(order) do if not pure(slots[k]) then if k < prev then inorder = false end prev = k end end
      local l = {}
      if inorder then for i = 1, last do l[i] = slots[i] and E(slots[i]) or F(0, "nil") end return l end
      local vals, ps, name = {}, {}, {}
      for j, k in ipairs(order) do ps[j] = "__a" .. j name[k] = ps[j] vals[j] = E(slots[k]) end
      for i = 1, last do l[i] = F(0, name[i] or "nil") end
      return l, vals, ps end
    if callee and callee.pre then
      local po = PRELUDEOPTS[callee.n]
      if not po then fail(a.named[1].at, "D8", callee.n .. " takes no options (no name = value)") end
      do for _, x in ipairs(a.named) do local ok = false for _, k in ipairs(po.opts) do if k == x.n then ok = true end end
        if not ok then fail(x.at, "D8", callee.n .. " has no option '" .. x.n .. "'" .. (#po.opts > 0 and "; its options are " .. concat(po.opts, ", ") or "; it takes none")) end end end
      local l = {} for i = 1, #a - (a.trail and 1 or 0) do l[#l + 1] = E(a[i]) end
      local kv = {} for _, x in ipairs(a.named) do kv[#kv + 1] = F(lineof(x.at), q(x.n)) kv[#kv + 1] = E(x.e) end
      l[#l + 1] = J(F(0, "__d.N("), joinargs(kv), ")")
      if a.trail then l[#l + 1] = E(a[#a]) end
      return l end
    fail(e.at, "D8", "named arguments need a function declared with fun, or one of the prelude") end
  EX.call = function(e)
    local v = e.f.k == "name" and e.f.v
    -- glob("$dir/*.txt"): the value's text is a name, not a pattern (as run { ls $dir/*.txt } keeps it)
    if e.f.k == "name" and e.f.pre and e.f.n == "glob" and e.args[1] and e.args[1].k == "str" then e.args[1].globq = true end
    if e.f.k == "name" and e.f.pre then markdrops(e.f.n, e.args)
      local most = PREARITY[e.f.n] if most and #e.args > most then fail(e.args[most + 1].at or e.f.at, "D8", e.f.n .. " takes " .. (most == 1 and "one argument" or most .. " arguments") .. ", not " .. #e.args) end end
    local po = e.f.k == "name" and e.f.pre and PRELUDEOPTS[e.f.n]
    if po and #e.args - (e.args.trail and 1 or 0) ~= po.pos then
      fail(e.at, "D8", e.f.n .. " takes " .. po.pos .. " argument" .. (#po.opts > 0 and " and its options by name" or "") .. ": " .. po.form) end
    if v and v.novalue and not e.discard then fail(e.f.at, "D24", "'" .. e.f.n .. "' gives no value (its { } body has no return with a value); call it as a statement") end
    local fe, a = E(e.f), e.args
    local fa, vals, ps
    if a.named or (v and v.params) then fa, vals, ps = namedcall(e, a) else fa = {} for i, x in ipairs(a) do fa[i] = E(x) end end
    local f
    if e.f.k == "name" then f = J(fe, "(", joinargs(fa), ")")
    else f = J(F(lead(fe), "__d.call("), fe, #fa > 0 and ", " or "", joinargs(fa), ")") end
    if vals then f = J(F(lead(fe), "(function(" .. concat(ps, ", ") .. ") return ("), f, ") end)(", joinargs(vals), ")") end
    f.call = true return f end
  EX.neg = function(e) local x = E(e.x) if x.rat then local v = {x.rat[1], x.rat[2], not x.rat[3]} local f = F(e.l, C.ratref(v[1], v[2], v[3])) f.rat = v return f end
    -- (literals whose magnitude is at most 2^63 - 1: f.max is exact, math.huge where it is not known)
    if x.num and x.max <= math.maxinteger then local f = J(F(e.l, "(-"), x, ")") f.num = true f.max = x.max return f end local f = J(F(e.l, "__d.neg("), x, ")") f.call = true return f end
  EX["not"] = function(e) local f = J(F(e.l, "(not "), cb(E(e.x)), ")") f.bool = true return f end
  EX.arith = function(e) local a, b, v = E(e.a), E(e.b), e.op
    if (v == "+" or v == "-") and a.num and b.num and a.max and b.max and a.max <= math.maxinteger - b.max then   -- literals whose sum stays in 64 bits (max: exact Ints)
      local f = J(F(lead(a), "("), a, " " .. v .. " ", b, ")") f.num = true f.max = a.max + b.max return f end
    -- a positive integer literal on the right: a shorter runtime path, overflow still checked
    local k = (v == "+" or v == "-" or v == "%") and #b == 1 and b.num and type(b[1][2]) == "string" and b[1][2]:find("^%d+$") and tonumber(b[1][2])
    if k and k > 0 and math.type(k) == "integer" then local f = J(F(lead(a), "__d." .. ARITH[v] .. "k("), a, ", ", b, ")") f.call = true return f end
    local f = J(F(lead(a), "__d." .. ARITH[v] .. "("), a, ", ", b, ")") f.call = true return f end
  EX.range = function(e) local a, b, incl = E(e.a), E(e.b), e.op == ".."
    if e.op == "step" then local f = J(F(lead(a), "__d.step("), a, ", ", b, ")") f.call = true return f end
    if e.op == "downTo" then local f = J(F(lead(a), "__d.range("), a, ", ", b, ", true, -1)") f.call = true return f end
    local f = J(F(lead(a), "__d.range("), a, ", ", b, incl and ", true)" or ", false)") f.call = true f.range = {a = a, b = b, incl = incl} return f end
  EX.elvis = function(e) local a, b = E(e.a), E(e.b) local f = J(F(lead(a), "__d.elv("), a, ", function() return ", b, " end)") f.call = true return f end
  EX["in"] = function(e) local a, b = E(e.a), E(e.b) local i = e.op == "in"
    local f = J(F(lead(a), i and "__d.has(" or "(not __d.has("), b, ", ", a, i and ")" or "))") f.bool = true return f end
  EX.is = function(e) local f = istest(E(e.a), e.t) if e.neg then f = J(F(lead(f), "(not "), f, ")") end f.bool = true return f end
  local mtalias, tyalias = false, false
  EX.cmp = function(e) local a, b = E(e.a), E(e.b)
    -- a name against a number literal: Lua's own comparison when the name holds a number; the
    -- name is read more than once, which a name allows
    local nm = e.a.k == "name" and e.a.v and b.num and b.lit and b.max < 2^53 and a or e.b.k == "name" and e.b.v and a.num and a.lit and a.max < 2^53 and b
    -- a plain number: a Double or an Int (a Rational is a box, which math.type does not take; NaN compares false either way)
    if nm then if not mtalias then mtalias = true prologue[#prologue + 1] = "local __mt = __d.mtype" end
      local function pl() return J(F(0, "__mt("), nm, ")") end
      local f = J(F(lead(a), "("), pl(), " and ", a, " " .. e.op .. " ", b, " or not ", pl(), " and __d.cmp(" .. q(e.op) .. ", ", a, ", ", b, "))") f.bool = true return f end
    local f = J(F(lead(a), "__d.cmp(" .. q(e.op) .. ", "), a, ", ", b, ")") f.bool = true return f end
  EX.eq = function(e) local a, b, v = E(e.a), E(e.b), e.op
    local f
    if v == "===" or v == "!==" then f = J(F(lead(a), v == "===" and "__d.same(" or "(not __d.same("), a, ", ", b, v == "===" and ")" or "))")
    elseif (a.lit and not (a.num and a.max >= 2^53)) or (b.lit and not (b.num and b.max >= 2^53)) then   -- an integer literal past 2^53 against a Double: dsh's comparison
      -- a literal: Lua's == (fast), except where text could read as the number: x == 0 asks the runtime when x is a string
      -- and the raw test said no; "0" == x likewise (D.eqs, D.eqn: dsh refuses rather than answer false quietly)
      local L, O = a, b if not (a.lit and not (a.num and a.max >= 2^53)) then L, O = b, a end
      local function numtext(t) return t and t:find("%d") and not t:find("[^%s%d+%-./eE]") end   -- could read as a number (the runtime decides)
      local numstr = numtext(L.str) or numtext(O.str)
      -- known when compiled: a number literal against text that reads as a number, or against a command's output
      -- (the conversion named is one that reads this text: "1e20" is no Int, nor a Rational that fits)
      local function readas(t) if not t then return "s.toInt()" end
        local k, sg, a, b, ex = NT.shape(t)
        if k == "fraction" then return NT.fraction(a, b, sg == "-") and "s.toRational()" end
        local w = t:match("^%s*([+-]?%d+)%s*$")
        if w and math.tointeger(tonumber(w)) then return t:find("^[+-]?%d+$") and "s.toInt()" or "s.trim().toInt()" end
        if NT.decimal(a, b, ex, sg == "-") then return "s.toRational()" end return "s.toDouble() (approximate)" end
      local tx = L.num and O.str or L.str
      local function isnum(t) local k, _, _, b = NT.shape(t or "") return k == "decimal" or k == "fraction" and b:find("[1-9]") ~= nil end
      if (L.num and (isnum(O.str) or O.capture)) or (O.num and O.lit and isnum(L.str)) then local way = readas(tx)
        fail(e.at, "D2", "'" .. v .. "' compares text with a number, which are never equal in dialectsh script (text is not read as a number): " .. (way and "for the number write " .. way .. ", " or "") .. "for the text n.toString()") end
      if L.num and not O.lit and (O.var and #O == 1) then
        if not tyalias then tyalias = true prologue[#prologue + 1] = "local __ty = __d.ltype" end
        f = J(F(lead(a), "("), a, " == ", b, " or __ty(", O, ') == "string" and __d.eqs(', a, ", ", b, v == "==" and "))" or ", \"'!='\"))")
        if v ~= "==" then f = J(F(lead(f), "(not "), f, ")") end
      elseif L.num and not O.lit then f = J(F(lead(a), v == "==" and "__d.eqn(" or "(not __d.eqn("), O, ", ", L, v == "==" and ")" or ", \"'!='\"))")
      elseif (L.str == nil and not L.num and not L.bool and not L.null) or numstr then f = J(F(lead(a), v == "==" and "__d.eq(" or "(not __d.eq("), a, ", ", b, v == "==" and ")" or ", \"'!='\"))")
      else f = J(F(lead(a), "("), a, v == "==" and " == " or " ~= ", b, ")") end
    else f = J(F(lead(a), v == "==" and "__d.eq(" or "(not __d.eq("), a, ", ", b, v == "==" and ")" or ", \"'!='\"))") end
    f.bool = true return f end
  EX["and"] = function(e) local a, b = E(e.a), E(e.b) local f = J(F(lead(a), "("), cb(a), " and ", cb(b), ")") f.bool = true return f end
  EX["or"] = function(e) local a, b = E(e.a), E(e.b) local f = J(F(lead(a), "("), cb(a), " or ", cb(b), ")") f.bool = true return f end

  -- statements: each gives {f = frag, e = frag of an expression statement}
  local function emitif(s, bv)
    local o, cl
    for i, arm in ipairs(s.arms) do local c = E(arm.c) local b b, cl = body(arm.b, bv)
      if i == 1 then o = J(F(s.l, "if "), cb(c), " then ", b) else o = J(o, F(arm.el, " elseif "), cb(c), " then ", b) end end
    if s.els then local b b, cl = body(s.els.b, bv) o = J(o, F(s.els.el, " else "), b) end
    return J(o, F(cl, " end")) end
  local function emitparams(s) local names, pre = {}, {}
    for _, p in ipairs(s.params) do names[#names + 1] = p.v.lua
      if p.default then pre[#pre + 1] = J(" if " .. p.v.lua .. " == nil then " .. p.v.lua .. " = ", E(p.default), " end") end end
    for _, p in ipairs(s.params) do if p.tyspec then pre[#pre + 1] = F(0, tyline(p.v.lua, p.tyspec, (s.k == "data" and "property " or "parameter ") .. p.n .. " of " .. s.n)) end end
    return names, pre end
  -- a fun with defaults: the arguments a call must give, for a declared function type (val g: (A) -> R = f)
  local function needs(s) local n = 0 for i, p in ipairs(s.params) do if not p.default then n = i end end
    if n == #s.params then return "" end return " __d.need(" .. s.v.lua .. ", " .. n .. ")" end
  local function head(s)                          -- a top-level one is a name of the file (or of the session); a ready-check wraps it
    local v = s.v
    if v.fwd and (not s.top or not ses.names[s.n]) then return v.lua .. " = __d.define(" .. v.lua .. ", function(", ")" end   -- fills the stub
    if not s.top then return "local function " .. v.lua .. "(", "" end
    if s.rd then return v.lua .. " = __d.early(" .. q(s.n) .. ", " .. q(s.rd.n) .. ", " .. s.rd.line .. ", function(", ")" end
    return v.lua .. " = function(", "" end
  ES.fun = function(s)
    local names, pre = emitparams(s)
    names = FN.hide(s.l, names, s.n)
    local bodyf, cl
    if s.e and isvalueif(s.e) then bodyf = J(valuestmt(s.e, {ret = false}), " return nil") cl = 0
    elseif s.e then local x = E(s.e) bodyf = J(F(lead(x), "return ("), x, ") ") cl = 0 else bodyf = J(emitstmts(s.body, false), s.rtyspec and "return __d.ty(nil, " .. q(s.rtyspec) .. ", " .. q("the value of " .. s.n) .. ")" or "return nil") cl = s.cl end
    local h, tail = head(s)
    return {f = J(F(s.l, h .. concat(names, ", ") .. ") "), J(table.unpack(pre)), " ", bodyf, F(cl, " end" .. tail .. needs(s)))} end
  ES.data = function(s)                           -- data class P(val x, val y = 0): a constructor; the value is a map that knows its class
    local names, pre = emitparams(s)
    local hnames = FN.hide(s.l, names, s.n)
    local keys, vars, tys = {}, {}, {} for i, p in ipairs(s.params) do keys[i] = q(p.n) if p.var then vars[#vars + 1] = p.n end if p.tyspec then tys[#tys + 1] = "[" .. q(p.n) .. "] = " .. q(p.tyspec) end end
    -- the declared types go with the keys: a var property and copy() check them (lib/rt/dshcore.lua regclass)
    if #tys > 0 then keys[#keys + 1] = "ty = {" .. concat(tys, ", ") .. "}" end
    local h, tail = head(s)
    if ses and s.top and not s.v.fwd then h, tail = s.v.lua .. " = __d.ctor(" .. q(s.v.params.cid) .. ", function(", ")" end   -- is P on a later line asks the class P is then
    local o = J(F(s.l, h .. concat(hnames, ", ") .. ")"))
    for _, x in ipairs(pre) do o = J(o, x) end
    return {f = J(o, " return __d.rec(" .. q(s.n) .. ", " .. q(s.v.params.cid) .. ", " .. q(concat(vars, " ")) .. ", {" .. concat(keys, ", ") .. "}" .. (#names > 0 and ", " .. concat(names, ", ") or "") .. ") end" .. tail .. needs(s))} end
  local function withjump(s, f, target) if not s.jump then return f end
    return {f = J(f.f, F(s.jump.l, " if " .. target .. " == nil then "), ES[s.jump.k](s.jump).f, " end")} end
  EX.throwx = function(e) local f = J(F(e.l, "__d.throw("), E(e.e), ")") f.call = true return f end
  EX.rawlua = function(e) return F(0, e.v) end
  ES.decl = function(s)                          -- val x = a ?: return x: the jump sees the outer x, so a temp holds a first
    if s.jump and (s.jumpref or s.tyj) then local v = s.v
      local val = s.tyj and "__d.ty(__j, " .. q(s.tyj) .. ", " .. q(s.tyw) .. ")" or "__j"
      return {f = J(F(s.l, "local __j = "), E(s.e), F(s.jump.l, " if __j == nil then "), ES[s.jump.k](s.jump).f, " end " .. loc(v) .. v.lua .. " = " .. val)} end
    return withjump(s, ES.decl0(s), s.v.lua) end
  ES.decl0 = function(s) local v = s.v local lc = loc(v)
    if not s.e then return {f = F(s.l, lc .. v.lua .. (lc == "" and " = nil" or ""))} end
    -- the branches assign a temp (a branch may declare a name that hides the target), then the target takes it
    if isvalueif(s.e) and not s.selfref then return {f = J(F(s.l, (lc == "" and "" or lc .. v.lua .. "; ") .. "do local __v; "), valuestmt(s.e, {to = "__v"}), " " .. v.lua .. " = __v end")} end
    return {f = J(F(s.l, lc .. v.lua .. " = "), E(s.e))} end
  ES.destr = function(s) local lua = {} for i, v in ipairs(s.vs) do lua[i] = v.lua end
    local ck = "" for i, v in ipairs(s.vs) do if v.tyspec then ck = ck .. tyline(v.lua, v.tyspec, s.kind .. " " .. v.n) end end
    -- names on both sides of the 100th top-level one: the locals are declared first, then all are assigned
    local lc, mixed = {}, false for _, v in ipairs(s.vs) do if loc(v) == "" then mixed = true else lc[#lc + 1] = v.lua end end
    local head = not mixed and "local " or #lc > 0 and "local " .. concat(lc, ", ") .. "; " or ""
    return {f = J(F(s.l, head .. concat(lua, ", ") .. " = __d.unpack(" .. #lua .. ", "), E(s.e), ")" .. ck)} end
  ES.nop = function(s) return {f = F(s.l, "")} end
  ES.when = function(s, bv) return {f = emitwhen(s, bv)} end
  ES["if"] = function(s, bv) return {f = emitif(s, bv)} end
  local function loopbody(s, header) local b, cl = body(s.body, false)
    return J(header, " ", b, s.used and (" ::" .. s.label .. ":: ") or " ", F(cl, "end")) end
  ES["while"] = function(s) return {f = loopbody(s, J(F(s.l, "while "), cb(E(s.c)), " do"))} end
  ES["for"] = function(s)
    local x = E(s.e) local lua = {} for i, n in ipairs(s.names) do lua[i] = n.v.lua end
    local header
    if #lua == 1 and x.range then local ia, ib = x.range.a, x.range.b         -- integer literals need no check
      local function chk(e) local t = #e == 1 and e[1][2] if type(t) == "string" and t:find("^%-?%d+$") then return e end return J("__d.ri(", e, ")") end
      local lit = #ib == 1 and type(ib[1][2]) == "string" and ib[1][2]:find("^%-?%d+$")
      header = J(F(s.l, "for " .. lua[1] .. " = "), chk(ia), ", ", (x.range.incl or lit) and chk(ib) or J("__d.ru(", ib, ")"), (x.range.incl or not lit) and "" or " - 1", " do")
    elseif #lua == 1 then header = J(F(s.l, "for __i, " .. lua[1] .. " in __d.each("), x, ") do")
    else header = J(F(s.l, "for __i, " .. concat(lua, ", ") .. " in __d.eachn(" .. #lua .. ", "), x, ") do") end
    if s.tyspec then header = J(header, tyline(lua[1], s.tyspec, "loop variable " .. s.names[1].n)) end
    return {f = loopbody(s, header)} end
  ES.jump = function(s)
    if s.intry then return {f = F(s.l, s.w == "break" and "do return \"b\" end" or "do return \"c\" end")} end
    return {f = F(s.l, s.w == "break" and "break" or "goto " .. s.loop.label)} end
  ES.ret = function(s)
    local tag = s.intry and "\"r\", " or ""
    if s.e and isvalueif(s.e) then return {f = valuestmt(s.e, s.intry and {ret = true} or {ret = false})} end
    if not s.e then return {f = F(s.l, s.intry and "do return \"r\" end" or "do return end")} end return {f = J(F(s.l, "do return " .. tag .. "("), E(s.e), ") end")} end
  ES.throw = function(s) return {f = J(F(s.l, "__d.throw("), E(s.e), ")")} end
  ES.try = function(s, _, valued, lam)           -- valued: try as a value; try and catch bodies assign their last value to __r
    local d = s.disp                              -- lam: the try ends a lambda, whose last line keeps a statement's meaning
    local bv = valued and {to = "__r", lam = lam} or false
    -- a try body's lines may be there for the error they raise (try { s.toInt() } catch …): no D36 in it
    intry = intry + 1 local b0, last = body(s.body, bv) intry = intry - 1
    local o = J(F(s.l, (d and "do local __t, __v = " or "") .. "__d.try(function() "), b0, " end")
    local cs, typed = s.catches or {}, false for _, c in ipairs(cs) do if c.t then typed = true end end
    -- the catch body's parameter is __e, so that its key (FN) is never one of the script's functions
    if #cs == 1 and not typed then local c = cs[1] local b, cl = body(c.b, bv) last = cl o = J(o, F(c.l, ", function(__e) local " .. c.v.lua .. " = __e "), b, F(cl, " end"))
    elseif #cs > 0 then                           -- catch clauses by kind: the first that takes the error runs; none: it goes on
      local conds = {}
      for i, c in ipairs(cs) do local b, cl = body(c.b, bv) last = cl
        local test = c.t and istest(F(c.l, "__e"), c.t) or F(c.l, "true") conds[i] = test
        o = J(o, F(c.l, i == 1 and ", function(__e) if " or " elseif "), test, F(c.l, " then local " .. c.v.lua .. " = __e "), b) end
      o = J(o, F(last, " end end"))
      local m = {} for i, t in ipairs(conds) do m[#m + 1] = i > 1 and " or " or "" m[#m + 1] = t end
      typed = J(F(last, ", function(__e) return "), J(table.unpack(m)), " end")
    else o = J(o, ", nil") end
    if s.fin then local b, cl = body(s.fin.b, false) last = cl o = J(o, F(s.fin.l, ", function() "), b, F(cl, " end")) elseif typed then o = J(o, ", nil") end
    if typed then o = J(o, typed) end
    o = J(o, ")")
    if d then local w = {}                       -- on the line of the last }: carry out (or pass on) what the bodies returned
      if d.r then w[#w + 1] = "if __t == \"r\" then " .. (d.r == "local" and "return __v" or "return \"r\", __v") .. " end" end
      if d.b then w[#w + 1] = "if __t == \"b\" then " .. (d.b == "local" and "break" or "return \"b\"") .. " end" end
      if d.c then w[#w + 1] = "if __t == \"c\" then " .. (d.c == "local" and "goto " .. s.loop.label or "return \"c\"") .. " end" end
      o = J(o, F(last, " " .. concat(w, " ") .. " end")) end
    return {f = o} end
  ES.assign = function(s)                        -- x = a ?: break: x keeps its value when a is null
    if not s.jump then return ES.assign0(s) end
    local rhs = s.rhs s.rhs = {k = "rawlua", v = s.tyj and "__d.ty(__j, " .. q(s.tyj) .. ", " .. q(s.tyw) .. ")" or "__j"} local a = ES.assign0(s) s.rhs = rhs
    return {f = J(F(s.l, "do local __j = "), E(rhs), F(s.jump.l, " if __j == nil then "), ES[s.jump.k](s.jump).f, F(s.l, " end "), a.f, " end")} end
  ES.assign0 = function(s)
    local lv, op = s.lv, s.op and ARITH[s.op]
    -- x = if …, x += if …: statements into a temp (the old x read first), then x; a[i] = if … and o.f = if … keep the
    -- closure, so the target is evaluated before the right side, as with any other right side
    if s.rhs and isvalueif(s.rhs) and lv.k == "name" then local nm = EX.name(lv)
      if not op then return {f = J(F(s.rhs.l, "do local __v; "), valuestmt(s.rhs, {to = "__v"}), " ", nm, " = __v end")} end
      return {f = J(F(s.rhs.l, "do local __o, __v = "), F(s.rhs.l, lv.v and lv.v.lua or text(nm)), "; ", valuestmt(s.rhs, {to = "__v"}), " ", nm, " = __d." .. op .. "(__o, __v) end")} end   -- x += if …: the old x first
    local function rhs() return s.rhs and E(s.rhs) or F(0, "1") end
    if lv.k == "name" then local nm = EX.name(lv) local r = rhs()
      local k = op and (op == "add" or op == "sub" or op == "mod") and s.rhs and s.rhs.k == "num" and tostring(s.rhs.v):find("^%d+$") and math.tointeger(tonumber(s.rhs.v))
      -- x++ and x-- (no right side) step by the literal 1
      if op and not s.rhs and (op == "add" or op == "sub") then k = 1 end
      if k and k > 0 then op = op .. "k" end   -- i += 1: the literal path of EX.arith
      if op then return {f = J(nm, " = ", F(lead(nm), "__d." .. op .. "("), F(lead(nm), lv.v and lv.v.lua or text(nm)), ", ", r, ")")} end
      return {f = J(nm, " = ", r)} end
    local o = E(lv.o)
    if lv.k == "idx" then local i = E(lv.i) local r = rhs()
      if op then return {f = J(F(lead(o), "do local __t, __k = "), o, ", ", i, "; local __x = __d.idx(__t, __k); __d.seti(__t, __k, __d." .. op .. "(__x, ", r, ")) end")} end   -- the old value before the right side (Kotlin)
      return {f = J(F(lead(o), "__d.seti("), o, ", ", i, ", ", r, ")")} end
    local r = rhs()
    if op then return {f = J(F(lead(o), "do local __t = "), o, "; local __x = __d.get(__t, " .. q(lv.m) .. "); __d.setf(__t, " .. q(lv.m) .. ", __d." .. op .. "(__x, ", r, ")) end")} end
    return {f = J(F(lead(o), "__d.setf("), o, ", " .. q(lv.m) .. ", ", r, ")")} end
  -- a value surely pure, dropped as a statement: s.trim(), xs.sorted(), a == b, a + 1
  -- on a receiver whose kind is not known, toList() may read a Sequence: that is an effect
  local READS = set"toList toMutableList"
  local PUREM = set"trim trimStart trimEnd trimIndent uppercase lowercase replace replaceFirst substring take drop takeLast dropLast sorted sortedBy sortedDescending sortedByDescending reversed distinct map mapIndexed mapNotNull filter filterNot filterNotNull filterIndexed plus minus split lines padStart padEnd removePrefix removeSuffix toInt toLong toDouble toString toList toMutableList joinToString isEmpty isNotEmpty isBlank startsWith endsWith flatten zip chunked groupBy associateBy partition"
  local DROPK = {eq = "a comparison", cmp = "a comparison", arith = "arithmetic", str = "a string", num = "a number", bool = "a Boolean", list = "a list", map = "a map", emptymap = "a map"}
  local function dropped(e)
    if e.k == "mcall" and PUREM[e.m] and not e.safe and (e.okind and KINDM[e.okind] and KINDM[e.okind][e.m] or not e.okind and not READS[e.m]) then return "the value of ." .. e.m .. "() is dropped: it gives a new value and changes nothing" .. (e.m == "map" and "; for its effects write forEach { }" or "; keep it (x = x." .. e.m .. "(…)) or use it") end
    local w = DROPK[e.k] if not w then return nil end
    -- File("conf") / name: a path, which does nothing on its own (blind test 185: the write was left out)
    local f = e while f.k == "arith" and f.op == "/" do f = f.a end
    if f ~= e and f.k == "call" and f.f.k == "name" and f.f.n == "File" then
      return "a path on its own line is dropped: File(…) / name only names the file; to write it: (File(…) / name).writeText(text)" end
    if e.k == "eq" then return "the answer of '" .. e.op .. "' is dropped" .. (e.op == "==" and "; to assign write =" or "") .. "; for a check write assert(…) or if (…)" end
    return w .. " on its own line is dropped: its value is never used" end
  local exprstmt
  -- checked after the line compiles, so an error found there (D22 …) is the one shown
  ES.expr = function(s, bv)
    local r = exprstmt(s, bv)
    if not bv and not ses and not s.jump and intry == 0 then local why = dropped(s.e) if why then failline(s.l, "D36", why) end end
    return r end
  exprstmt = function(s, bv)
    if s.e.k == "lambda" and not bv then failline(s.l, "D35", "a lambda that nobody calls: { … } on its own line is a lambda in dialectsh script (as in Kotlin), not a block, so its code would never run; for a scope write if (true) { … }, or a function") end
    if s.jump then if bv then fail(s.jump.at, "D2", "'" .. (s.jump.w or "return") .. "' after ?: where a value is needed; give it a name first: val x = a ?: " .. (s.jump.w or "return")) end
      return {f = J(F(s.l, "if "), E(s.e), F(s.jump.l, " == nil then "), ES[s.jump.k](s.jump).f, " end")} end
    local valuectx = bv == "value" or (type(bv) == "table" and not bv.lam)   -- bv.lam: the last line of a lambda, inside its try
    if s.e.k == "call" and not valuectx then s.e.discard = true end   -- a statement (or a lambda's last line): no value is needed
    -- the last statement of a valued body is its value; a command block only when it asks for an answer (.text() …):
    -- `task("b") { run { make } }` still runs make with its output on the terminal
    if bv and s.e.k == "block" and s.e.b.stmt then local ask = not s.e.L.commands or valuectx   -- a branch of an if or when used as a value captures, as fun f() = run { } does
      for _, c in ipairs(s.e.chain) do if ANSWER[c.n] then ask = true end
        if c.n == "start" and bv == true and curlambda and not curlambda.drops then ask = true end end   -- xs.map { run { … }.start() }: the jobs are the value
      if ask then s.e.b.stmt = false s.e.b.ctx = "value" end end
    local x = E(s.e) local f = x
    local first = x[1] and x[1][2]
    if not x.call or x.iife or (type(first) == "string" and sub(first, 1, 1) == "(") then f = J(F(lead(x), "__d.nop("), x, ")") end
    if x.runstmt then return {f = x} end
    return {f = f, e = x} end
  -- a lambda's last try where one body ends in a value and another ends without one (a statement, a command alone, a call
  -- that gives nothing): when it fails, or when it does not, the lambda's value is a quiet null
  local NOVALUEPRE = {println = true, print = true, eprintln = true, eprint = true, onExit = true, assert = true, sleep = true, exit = true}
  local gives
  function gives(b)                         -- true: a value; false: none; nil: cannot tell here
    local s = b.stmts[#b.stmts]
    if not s then return false end
    if s.k == "try" then local g = gives(s.body)   -- a nested try: what all its bodies give, if they agree
      for _, c in ipairs(s.catches or {}) do if gives(c.b) ~= g then return nil end end return g end
    local function agree(bs) local g = gives(bs[1]) for i = 2, #bs do if gives(bs[i]) ~= g then return nil end end return g end
    if s.k == "if" then if not s.els then return false end local bs = {} for _, a in ipairs(s.arms) do bs[#bs + 1] = a.b end bs[#bs + 1] = s.els.b return agree(bs) end
    if s.k == "when" then if not s.haselse then return false end local bs = {} for _, a in ipairs(s.arms) do bs[#bs + 1] = a.b end return agree(bs) end
    if STMTWORD[s.k] then return false end
    if s.k ~= "expr" then return nil end
    local x = s.e
    if x.k == "block" then if not x.L.commands then return true end
      for _, c in ipairs(x.chain) do if ANSWER[c.n] then return true end end return false end
    if x.k == "call" and x.f.k == "name" then if x.f.v and x.f.v.novalue then return false end if x.f.pre and NOVALUEPRE[x.f.n] then return false end end
    if x.k == "mcall" and DROPS[x.m] then return false end
    if x.k == "ifx" or x.k == "when" or x.k == "tryx" then return nil end
    return true end
  function mixedtry(s)
    local bodies = {{b = s.body, w = "the try"}} for _, c in ipairs(s.catches or {}) do bodies[#bodies + 1] = {b = c.b, w = "the catch", l = c.l} end
    local yes, no
    for _, x in ipairs(bodies) do local g = gives(x.b) if g == true then yes = yes or x elseif g == false then no = no or x end end
    if yes and no then local last = no.b.stmts[#no.b.stmts]
      failline(last and last.l or no.l or s.l, "D28", "this lambda ends in a try where " .. yes.w .. " gives a value and " .. no.w ..
        " gives none, so the lambda's value would be a quiet null " .. (no.w == "the catch" and "when it fails" or "when it works") ..
        "; end " .. no.w .. " with a value (null if that is meant)") end end
  -- a fun's stub before its definition: the arguments a call must give and its parameters, for a declared function
  -- type and a map's method (as the function itself tells them once defined)
  local function stubneed(s) if s.k ~= "fun" or not s.params then return "" end
    local n = 0 for i, p in ipairs(s.params) do if not p.default then n = i end end
    return ", " .. n .. ", " .. #s.params end
  -- valued: the last statement is the value (an expression; a statement if or when gives the value of its branches)
  function emitstmts(l, valued)
    local o = {}
    for _, s in ipairs(l) do if (s.k == "fun" or s.k == "data") and s.v and s.v.fwd and not (s.top and ses.names[s.n]) then   -- named by a function above its definition (a prompt line keeps an earlier line's)
      o[#o + 1] = {0, {f = F(l[1].l, loc(s.v) .. s.v.lua .. " = __d.notyet(" .. q(s.n) .. ", " .. (ses and s.top and "nil" or s.l) .. stubneed(s) .. ") ")}} end end
    for i, s in ipairs(l) do
      local cl, it = curlambda, intry
      local ok, e = true, nil
      if CK.on then ok, e = pcall(CK.emitone, o, l, i, s, valued) else CK.emitone(o, l, i, s, valued) end
      if not ok then CK.keep(e) curlambda, intry = cl, it end
    end
    return o
  end
  function CK.emitone(o, l, i, s, valued)
      local bv = i == #l and valued               -- true (a lambda) or "value" (a branch of an if or when used as a value)
      if bv and s.k == "expr" and isvalueif(s.e) then o[#o + 1] = {0, {f = valuestmt(s.e, bv)}} o[#o + 1] = {0, " "}   -- its branches give the value
      elseif (bv == true or (type(bv) == "table" and bv.lam)) and s.k == "try" then   -- a lambda's last try gives its value, as a lambda's last line would
        if bv == true and curlambda and curlambda.uses then mixedtry(s) end
        local x = EX.tryx({s = s, l = s.l, lam = true})
        o[#o + 1] = {0, {f = bv == true and J(F(s.l, "do return ("), x, ") end ") or J(F(s.l, bv.to .. " = ("), x, ") ")}}
      else
      if bv == true and curlambda and curlambda.uses and not curlambda.stmtok and s.k == "expr" and s.e.k == "block" and s.e.b.stmt and s.e.L.commands then
        local start = false for _, c in ipairs(s.e.chain) do if c.n == "start" or ANSWER[c.n] then start = true end end
        if not start then failline(s.l, "D29", "this lambda's value is used, but it ends in " .. s.e.b.name .. " { }, which runs the command and gives null; " ..
          "write " .. s.e.b.name .. " { … }.ok() for a test, .text() for the output, .status() for the exit status") end end
      local r = ES[s.k](s, bv)
      -- each statement is one nested piece (written in place, not copied again by every block around it)
      if bv and r.e and type(bv) == "table" and bv.to then o[#o + 1] = {0, {f = J(F(lead(r.e), bv.to .. " = ("), r.e, ") ")}}
      elseif bv and r.e and type(bv) == "table" and bv.ret then o[#o + 1] = {0, {f = J(F(lead(r.e), "do return \"r\", ("), r.e, ") end ")}}
      elseif bv and r.e then o[#o + 1] = {0, {f = J(F(lead(r.e), "do return ("), r.e, ") end ")}}   -- ( ): no tail call, so errors keep this line
      else o[#o + 1] = {0, {f = r.f}} o[#o + 1] = {0, " "} end end
    end

  -- the map of functions as a comment on the last line (lib/rt/sh.lua reads the last one): " --dsh:fns:3.1.x.f,7.v..".
  -- Always there, so the text of a string on that line is never taken for it
  local function fnmark()
    local o = {} for i, k in ipairs(FN.order) do o[i] = k .. "." .. FN.at[k] end return " --dsh:fns:" .. concat(o, ",") end
  local out
  if spilled then table.insert(prologue, 1, "local __g = {}") end
  C.ratflush()
  if value then local x = E(value) out = J(F(lead(x) > 0 and lead(x) or 1, probe and "__d.probe((" or "__d.println(("), x, probe and "), " .. q(probe) .. ")" or "))")
  elseif hoist then
    -- a top-level statement; under --check its error is kept and the next one is made
    function CK.emittop(s)
      if not CK.on then return ES[s.k](s, false).f end
      local cl, it = curlambda, intry local ok, r = pcall(ES[s.k], s, false)
      if ok then return r.f end
      CK.keep(r) curlambda, intry = cl, it return F(s.l, "") end
    -- the functions are defined before line 1 runs: line 1 jumps to the first, each jumps to the next, the last back to
    -- line 1; when the text reaches a definition later, it steps over it. Bodies stay on their own lines.
    local o, n, k = {}, 0, #tops
    for _, s in ipairs(tree) do
      local f = CK.emittop(s)
      if s.k == "fun" or s.k == "data" then n = n + 1
        f = J(F(s.l, "goto __k" .. n .. " ::__h" .. n .. ":: "), f, " goto " .. (n == k and "__b" or "__h" .. (n + 1)) .. " ::__k" .. n .. "::") end
      local m = marks[s.at] if m and (s.k == "decl" or s.k == "destr") then f = J(f, "; " .. concat(m, "; ")) end
      o[#o + 1] = {0, {f = f}} o[#o + 1] = {0, " "}
    end
    local ns = {} for _, v in ipairs(top.order) do if sub(v.lua, 1, 4) ~= "__g." then ns[#ns + 1] = v.lua end end
    out = J(F(1, "local " .. concat(ns, ", ") .. "; "), #prologue > 0 and F(1, concat(prologue, "; ") .. "; ") or nil, F(1, "goto __h1 ::__b:: "), o)
    prologue = {}
  else out = emitstmts(tree, false) end
  -- a script's tasks run when its body ends
  if not ses then local z = #src if sub(src, z, z) == "\n" then z = z - 1 end out = J(out, F(lineof(z > 0 and z or 1), "; __d.finish()" .. fnmark() .. (onexitat and " --dsh:onExit:" .. onexitat or ""))) end
  C.ratflush()
  if #prologue > 0 then out = J(F(1, concat(prologue, "; ") .. "; "), out) end
  return write(out)
end

local function translate(src, opts) return compile(src, opts or {}) end
-- dialectsh --check (spec/10 "Checking a script"): every error of the names and kinds in one run, or the first syntax
-- error (the parse does not go on after one); nothing runs. -> list of {line, col (characters, from 1), m}, sorted; the
-- code when clean. opts.verify(item) checks a block's own text (sh, re, make, jq: lib/runtime.lua R.blockcheck) and
-- gives its errors as {pos = byte in src} or {line =}, each with m
local function check(src, opts)
  local o = {} for k, v in pairs(opts or {}) do o[k] = v end o.check = {}
  local ok, code = pcall(compile, src, o)
  if not ok then if type(code) ~= "table" or code.k ~= "syntax" then error(code, 0) end o.check[#o.check + 1] = code code = nil end
  local starts = {1} for p in src:gmatch("\n()") do starts[#starts + 1] = p end
  -- the blocks' own text, when the parse got through (a syntax error is the only error told)
  -- (one error a place: the script's own, as Q2's $name in jq { }, before the block's)
  if ok and o.verify and o.check.blocks then local taken = {} for _, e in ipairs(o.check) do if e.pos then taken[e.pos] = true end end
    for _, b in ipairs(o.check.blocks) do for _, x in ipairs(o.verify(b)) do
      if x.pos then local l = 1 while starts[l + 1] and starts[l + 1] <= x.pos do l = l + 1 end x.line = l end
      if not (x.pos and taken[x.pos]) then o.check[#o.check + 1] = x end end end end
  local out, seen = {}, {}
  -- an error of a whole line points at its first character that is not a blank; the column counts characters (UTF-8
  -- lead bytes), as an editor does
  for i, e in ipairs(o.check) do local l = e.line or 1 local s0 = starts[l] or 1 local p = e.pos or s0
    if p == s0 then p = src:match("^[ \t]*()", s0) end
    local col = p > s0 and select(2, src:sub(s0, p - 1):gsub("[^\128-\191]", "")) + 1 or 1
    local m = tostring(e.m or e.msg) local key = l .. ":" .. col .. ":" .. m
    if not seen[key] then seen[key] = true out[#out + 1] = {line = l, col = col, m = m, i = i} end end
  table.sort(out, function(a, b) if a.line ~= b.line then return a.line < b.line end if a.col ~= b.col then return a.col < b.col end return a.i < b.i end)
  return out, #out == 0 and code or nil, o.check.onexit end
local function tool(src, opts) local t = {}
  local o = {span = function(c, a, z, x) t[#t + 1] = {c, a, z, x} end} for k, v in pairs(opts or {}) do o[k] = o[k] or v end
  local ok, e = pcall(compile, src, o) if not ok and type(e) ~= "table" then error(e, 0) end
  return t, {}, not ok and e or nil end

-- the prompt (spec/10-dsh.md "The prompt"): a dsh statement, `= expression`, or else the body of run { }
-- names: {n = kind} of the session's earlier lines. Positions are those of the line
local HEAD = "run {"
local STMT = set"val var fun if for while try throw when"
local function linekind(src, names)
  if find(src, "^%s*=") then return "value" end
  if find(src, "^%s*:") then return "stmt" end                     -- `: statement`: dsh, whatever follows
  local w, e = match(src, "^%s*([%a_][%w_]*)()") if not w then return "run" end
  if STMT[w] then return (find(src, "^=", e) and not find(src, "^==", e)) and "run" or "stmt" end   -- `val=1 cmd` is an assignment of run
  if w == "data" and find(src, "^%s+class%s+[%a_][%w_]*%s*%(", e) then return "stmt" end   -- `data class P(…)`: no command looks like this
  -- `sql { }`: a command word cannot be followed by these
  if BLOCKS[w] and not (BLOCKS[w].soft and names and names[w]) and (find(src, "^%s*{", e) and not find(src, "^%s*{}", e) or find(src, "^%(", e)) then return "stmt" end
  if (w == "env" or w == "args") and find(src, "^[%.%[]", e) then return "stmt" end
  -- env.X = v, the prelude's names: no command is named env.X
  -- a member form after NAME. (script.dir, http.get(u)); script.sh arg and http.server 8000 stay commands
  if PRELUDE16[w] and not (names and names[w]) and (find(src, "^%(", e) or find(src, "^%.[%a_][%w_]*%s*[(%[.=]", e) or find(src, "^%.[%a_][%w_]*%s*$", e)) then return "stmt" end
  if not (names and names[w]) then return "run" end
  if find(src, "^[%.%[(]", e) or find(src, "^%?%.", e) or (find(src, "^[+-][+-]", e) and sub(src, e, e) == sub(src, e + 1, e + 1) and not find(src, "^..[^%s;]", e)) then return "stmt" end
  local sp, op = match(src, "^(%s*)([-+*/%%]?=)", e)                -- `x = 1` is dsh; `X=1 cmd` stays an assignment of run
  if op and not find(src, "^%s*==", e) and not (op == "=" and sp == "") then return "stmt" end
  return "run" end
local function value(src) return (src:gsub("^(%s*)=", "%1 ")) end      -- same length, so positions stay
-- the dsh text of a line of kind k: the leading `=` or `:` blanked (same length)
local function dshtext(src, k) if k == "value" then return value(src) end if k == "stmt" then return (src:gsub("^(%s*):", "%1 ")) end return src end
local function runline(src, opts) return translate(HEAD .. src .. "\n}", opts) end
local function runtool(src, opts)
  local ev, soft, err = tool(HEAD .. src .. "\n}", opts)
  local o, n = {{"open", 1, 0}}, #HEAD
  for _, x in ipairs(ev) do local a, z = x[2] - n, x[3] - n if a >= 1 and a <= #src then o[#o + 1] = {x[1], a, math.min(z, #src), x[4]} end end
  if err and err.pos then err.pos = err.pos - n if err.pos < 1 then err.pos = 1 end if err.pos > #src then err.eof = err.eof or err.code == "E1" end end
  return o, soft, err end
-- a prompt line -> Lua text, its kind, the names it declares ({n = kind}) | raises as translate
-- params: the parameter names of the session's functions (for named arguments on later lines)
local function promptline(src, names, params)
  local k = linekind(src, names) local o = {session = {names = names or {}, params = params}}
  if k == "run" then return (runline(src, o)), k, {}, {} end
  if k == "value" then o.value = true elseif k == "stmt" and not find(src, "^%s*:") then o.probe = true end src = dshtext(src, k)
  return (translate(src, o)), k, o.declared or {}, o.params or {} end
-- spans of a prompt line; a statement also gets the error of a strict compile (unknown names)
local function prompttool(src, names, params)
  local k = linekind(src, names) local o = {session = {names = names or {}, params = params}}
  if k == "run" then return runtool(src, o) end
  if k == "value" then o.value = true end src = dshtext(src, k)
  local ev, soft, err = tool(src, o)
  if not err then local ok, e = pcall(translate, src, {session = o.session, value = o.value}) if not ok and type(e) == "table" then err = e end end
  return ev, soft, err, k end

return {
  program = true, chunk = true, environment = "dsh", translate = translate, check = check, tool = tool, keywords = KW, runline = runline, runtool = runtool,
  kinds = KINDM, kindopts = KINDOPTS, optnames = OPTNAMES, linekind = linekind, dshtext = dshtext, promptline = promptline, prompttool = prompttool, prelude = PRELUDE, blocks = BLOCKS, luaname = luaname,
  tree = function(src, opts) local o = {tree = true} for k, v in pairs(opts or {}) do o[k] = v end return compile(src, o) end,
  units = function(src, opts) local done return function() if done then return nil end done = true return translate(src, opts) end end,
  message = function(e) return (e.name and e.name .. ":" or "") .. (e.line and e.line .. ": " or "") .. tostring(e.m or e.msg) .. "\n" end,
}
