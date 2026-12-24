-- SPDX-License-Identifier: MIT
-- rt/hints/jq.lua: what jq 1.8.2 has and dialectsh's jq does not, and what to write instead (lib/rt/hints.lua: the key
-- is the feature as the message names it). t/hints/jq.tab has a case for each. MIT
-- (jq takes such an escape for a letter)
local ESCAPE = "neither jq has this escape"
return {
  ref = "jq", ours = "dialectsh's jq", program = "jq",
  ["--debug-dump-disasm"] = "without it: the filter runs, its bytecode is not shown",
  ["--debug-trace"] = "without it: the filter runs, its steps are not shown",
  ["--debug-trace=all"] = "without it: the filter runs, its steps are not shown",
  ["--build-configuration"] = "without it: --version gives the version alone",
  ["--stream-errors error events"] = "nearest: --stream (a mistake in the input ends jq with status 5, it is no event)",
  like = {
    {"^regex group syntax %(%?P", "for a named group, use: (?<NAME>PATTERN)", "neither jq accepts it"},
    {"^regex escape \\.*horizontal space", "for a space or a tab, use: [ \\t]", ESCAPE},
    {"^regex escape \\.*vertical space", "for the end of a line, use: [\\r\\n]", ESCAPE},
    {"^regex escape \\C", "nearest: . (one character, which may have several bytes)", ESCAPE},
    {"^regex escape \\.* without braces", "use: \\p{NAME}", ESCAPE},
    {"^recursion or nesting deeper", true}, {"^builtin ", false}, {"^strptime conversion ", false}, {"^regex flag l ", false},
    {"^modul", false}, {"^%$__prog_args", false}
  },
  none = "format as object key|--run-tests|regex absent operator (?~...) of Oniguruma"
}
