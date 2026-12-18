-- SPDX-License-Identifier: MIT
-- pure/kotlinname.lua: names a Kotlin, Java or Python user writes that dialectsh script spells another way, with the
-- dialectsh spelling: the hints of an unknown name (D5), read by the compiler (lib/fe_dsh.lua). A table of data. MIT
local KOTLINNAME = {}
-- Java's names
for n in ("LocalDate LocalDateTime LocalTime Instant Duration ZonedDateTime DateTimeFormatter"):gmatch("%S+") do KOTLINNAME[n] =
  "a time in dialectsh script is a number of seconds since 1970 UTC: now(), \"2026-11-29T10:15:00Z\".toEpoch(), t.utcText(\"%Y-%m-%d\"), " ..
  "t.localText(); a duration is a difference of seconds" end
KOTLINNAME.Optional = "a value that may be missing is null in dialectsh script: x ?: default, x?.let { … }"
KOTLINNAME.Files = "files are Files: File(p).readText(), File(p).lineSequence(), File(p).writeText(s), File(p).copyTo(q)"
KOTLINNAME.Path, KOTLINNAME.Paths = "dialectsh script has no Path: File(p) is the path and its IO, File(\"a\") " ..
  "/ \"b\" joins", "dialectsh script has no Path: File(p) is the path and its IO, File(\"a\") / \"b\" joins"
KOTLINNAME.Integer = "s.toInt() reads an integer (toIntOrNull() gives null for bad text); the largest integer is 9223372036854775807"
KOTLINNAME.switch = "dialectsh script's switch is when (x) { 1 -> … ; in 2..3 -> … ; else -> … }"
for n in ("listOf mutableListOf arrayListOf emptyList arrayOf"):gmatch("%S+") do KOTLINNAME[n] = "a list is written " ..
  "[1, 2] (or [] when empty), and can always be changed" end
for n in ("mapOf mutableMapOf hashMapOf linkedMapOf emptyMap"):gmatch("%S+") do KOTLINNAME[n] = "a map is written " ..
  "[a: 1, \"b c\": 2] (or [:] when empty), and can always be changed" end
for n in ("setOf mutableSetOf hashSetOf emptySet"):gmatch("%S+") do KOTLINNAME[n] = "dialectsh script has no sets: " ..
  "a list with .distinct(), or the keys of a map" end
KOTLINNAME.maxOf, KOTLINNAME.minOf = "write max(a, b), or xs.max() for a list", "write min(a, b), or xs.min() for a list"
KOTLINNAME.Pair, KOTLINNAME.Triple = "dialectsh script has no pairs: a list [a, b] destructures as val (x, y) = " ..
  "…", "a list [a, b, c] destructures as val (x, y, z) = …"
KOTLINNAME.error = "write throw \"message\""
KOTLINNAME.fail, KOTLINNAME.die = KOTLINNAME.error, KOTLINNAME.error
KOTLINNAME.require, KOTLINNAME.check = "write assert(condition, \"message\")", "write assert(condition, \"message\")"
KOTLINNAME.readLine = "the script's own input is stdin: for (line in stdin) { … } as it comes, stdin.text() all of it; a command's lines: run { … }.lines()"
KOTLINNAME.File = "a file is File(path): readText(), lineSequence(), writeText(s), listFiles(), walk()"
KOTLINNAME.parseInt, KOTLINNAME.parseFloat, KOTLINNAME.Number = "write s.toInt() (digits and a sign only)", "write " ..
  "s.toDouble(), or s.toRational() for an exact number", "write s.toRational() (exact), s.toInt() or s.toDouble()"
KOTLINNAME.sprintf, KOTLINNAME.printf = "write \"%-20s %5d\".format(a, b)", "write print(\"%-20s %5d\\n\".format(a, b)); a command is run { printf … }"
KOTLINNAME.console, KOTLINNAME.JSON = "write println(…), or eprintln(…) for standard error", "text to a value is s.parseJson(), a value to text x.toJson()"
KOTLINNAME.Object, KOTLINNAME.Promise = "a map has m.keys, m.values and m.entries", "jobs run side by side: val " ..
  "j = run { … }.start(), then j.wait() or waitAny(jobs)"
KOTLINNAME.Math = "abs, min, max, pow and ln are in the prelude: max(a, b); the rest is in math: math.sqrt(x), math.PI"
KOTLINNAME.log = "write ln(x), math.log10(x) or math.log2(x); ln(x) / ln(b) for base b"
KOTLINNAME.Thread = "sleep(seconds) pauses the script: sleep(0.25) for 250 ms"
for n in ("launch runBlocking coroutineScope supervisorScope GlobalScope Dispatchers delay withTimeoutOrNull awaitAny " ..
  "Channel Flow flow actor produce"):gmatch("%S+") do KOTLINNAME[n] = "async tasks in dsh are async { }, t.await(), " ..
  "awaitAll(…), scope(limit = n) { }, withTimeout(s) { } and sleep(s); no threads, channels or flows" end
KOTLINNAME.with = "dialectsh script has no receiver scopes: with(x) { … } is x.let { … } with the value named it (it.size, not size)"
KOTLINNAME.withTimeoutOrNull = "write try { withTimeout(s) { … } } catch (e: Timeout) { null }"
KOTLINNAME.System = "System.out.println(x) is println(x); env[\"NAME\"] reads the environment, exit(n) ends the " ..
  "script, now() gives the time (seconds since 1970, exact)"
KOTLINNAME.String = "for String.format write \"%d\".format(x); for String.valueOf, x.toString()"
KOTLINNAME.StringBuilder = "build a list and joinToString(\"\"), or add to a var string with +="
KOTLINNAME.Int = "a type name stands only after ':' and 'is'; integers are 64-bit (the largest is 9223372036854775807), " ..
  "and numbers are exact (1 / 3 is a fraction)"
KOTLINNAME.Long = KOTLINNAME.Int
for n in ("Exception RuntimeException IllegalStateException IllegalArgumentException Error Throwable"):gmatch("%S+") do KOTLINNAME[n] =
  "write throw \"message\" (any value can be thrown; catch (e) gets it as e.message)" end
for n in ("readText readLines writeText appendText readBytes"):gmatch("%S+") do KOTLINNAME[n] =
  "a file's methods are on a File: File(path)." .. n .. "(…)" end
for n in ("useLines forEachLine bufferedReader"):gmatch("%S+") do KOTLINNAME[n] =
  "a file's lines are File(path).lineSequence(), a lazy Sequence (filter, map, count…) that closes itself" end
KOTLINNAME.trap = "onExit { } runs at the end of the script, also after a signal"
KOTLINNAME.set = "a failing command already stops the script (sh's set -e); .ok() or .allow() for one that may fail"
KOTLINNAME.compareBy = "sortedBy { [first key, second key] } sorts by several keys"
KOTLINNAME.compareByDescending = "sortedBy { [first key, second key] }; a descending text key: sort twice, the " ..
  "other key first (sorts are stable): sortedBy { it.name }.sortedByDescending { it.dept }; a descending number: " ..
  "sortedBy { [it.dept, -it.n] }"
-- Python's names
for n, h in pairs{len = "write xs.size for a list or map, s.length for a string", range = "write 0 until n (or a..b)", str = "write x.toString() or \"$x\"",
  int = "write s.toInt()", float = "write s.toDouble()", None = "write null", True = "write true",
  False = "write false", sorted = "write xs.sorted()", enumerate = "write for ((i, x) in xs.withIndex())",
  open = KOTLINNAME.File, input = KOTLINNAME.readLine, isinstance = "write x is Int (or String, List, Map …)",
  dict = "a map is written [a: 1] (or [:])", list = "a list is written [1, 2] (or [])",
  time = "now() is the time in seconds since 1970 (exact, with milliseconds); t.utcText(), t.localText(fmt); sleep(s) pauses",
  datetime = "a time is seconds since 1970: now(), s.toEpoch() for ISO 8601 text, t.utcText(\"%Y-%m-%d\")",
  os = "env[\"NAME\"] reads the environment, glob(\"**/*.txt\") or File(d).walk() lists files, File(p) reads and " ..
  "writes one, run { … } runs commands", subprocess = "run { cmd args }: .text(), .ok(), .status(), .result() (stdout, stderr, status)",
  shutil = "files are copied and moved by File: File(a).copyTo(b), copyRecursively(b), moveTo(b), deleteRecursively()"} do KOTLINNAME[n] = KOTLINNAME[n] or h end
KOTLINNAME.ceil, KOTLINNAME.floor = "write math.ceil(x) (exact for an exact number); x.roundToInt(\"ceiling\") " ..
  "gives an Int", "write math.floor(x) (exact for an exact number); a.floorDiv(b) divides rounding down"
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
KOTLINNAME.argparse, KOTLINNAME.ArgParser, KOTLINNAME.getopts = "options are declared in a block: val o = cli(args) " ..
  "{ -v, --verbose: count \"help\" }", "options are declared in a block: val o = cli(args) { -v, --verbose: count " ..
  "\"help\" }", "options are declared in a block: val o = cli(args) { -v, --verbose: count \"help\" }"
KOTLINNAME.__file__ = "script.file is the script's path (script.dir its directory)"
KOTLINNAME.TODO = "write throw \"not done yet\""
for n in ("URLEncoder encodeURIComponent URLDecoder decodeURIComponent"):gmatch("%S+") do KOTLINNAME[n] = "urlEncode(s) " ..
  "encodes one URL component (as encodeURIComponent), urlDecode(s) decodes it" end
KOTLINNAME.getpass = "readSecret(\"Password: \") reads a line from the terminal without echo"
return KOTLINNAME
