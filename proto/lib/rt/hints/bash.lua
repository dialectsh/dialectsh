-- SPDX-License-Identifier: MIT
-- rt/hints/bash.lua: what GNU bash has and dialectsh-bash does not, and what to write instead (lib/rt/hints.lua). The key
-- is the feature as the message names it. t/hints/bash.tab has a case for each. MIT
return {
  ref = "GNU bash", ours = "dialectsh-bash", program = "bash",
  ["enable: -f"] = "the command is there without a loadable builtin: leave it out",
  ["history: -p"] = "for the last command, use: fc -ln -1",
  ["history: -n"] = "with HISTFILE set, nearest: history -a && history -c && history -r (reads the whole file again)",
  ["--debugger"] = "without it: the script runs without the debugger", ["--debug"] = "without it: the script runs without the debugger",
  none = "enable: -f NAME|bind: -x|bind: a key macro|suspend|--dump-strings|--dump-po-strings|--pretty-print|-D"
}
