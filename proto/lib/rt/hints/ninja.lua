-- SPDX-License-Identifier: MIT
-- rt/hints/ninja.lua: what ninja 1.13 has and dialectsh-ninja does not, and what to write instead (lib/rt/hints.lua).
-- What a table does not list, ninja does not know either: then the message is ninja's own (unknown, lib/rt/ninja.lua).
-- In a replacement the words in capitals are the reader's own. t/hints/ninja.tab has a case for each. MIT
return {
  ref = "ninja", ours = "dialectsh-ninja", program = "ninja",
  ["-l (load average limit)"] = "nearest: -j N (a number of commands, not the load)",
  ["-d nostatcache"] = "without it: ninja may ask for the time of a file once and use it again",
  ["the tool 'browse'"] = "use: -t query TARGET",
  ["the tool 'inputs'"] = "for the direct inputs, use: -t query TARGET",
  ["the tool 'multi-inputs'"] = "for the direct inputs, use: -t query TARGET",
  ["the tool 'rules'"] = "use: grep ^rule build.ninja",
  ["the tool 'compdb-targets'"] = "for every target, use: -t compdb",
  none = "the tool 'deps'|the tool 'missingdeps'|-w dupbuild=warn|-w phonycycle=warn|-w depfilemulti=err|"
    .. "-w depfilemulti=warn|dyndep|deps = msvc"
}
