-- SPDX-License-Identifier: MIT
-- rt/hints/make.lua: what GNU make 4.4 has and dialectsh-make does not, and what to write instead (lib/rt/hints.lua).
-- In a replacement the words in capitals are the reader's own. t/hints/make.tab has a case for each. MIT
local OLD = "no replacement: nothing here takes a file for old, and a FILE created by hand changes what is built"
return {
  ref = "GNU make", ours = "dialectsh-make", program = "make",
  ["the option --print-data-base"] = "for the value of a variable, use: --eval='show: ; @echo $(NAME)' show",
  ["the option --old-file"] = OLD, ["the option --assume-old"] = OLD, ["the option -o"] = OLD,
  ["the function 'guile'"] = "use: $(shell COMMAND)",
  ["load"] = "for a function of its own, use: $(shell COMMAND)",
  [":::="] = "use: TARGET: NAME := VALUE",
  assignment = "use: NAME=VALUE",
  RECIPEPREFIX = "with the character itself, use: .RECIPEPREFIX := CHARACTER"
}
