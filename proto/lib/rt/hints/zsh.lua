-- SPDX-License-Identifier: MIT
-- rt/hints/zsh.lua: what zsh has and dialectsh-zsh, which runs scripts only, does not, and what to write instead
-- (lib/rt/hints.lua: the key is the feature as the message names it). In a replacement the words in capitals are the
-- reader's names. t/hints/zsh.tab has a case for each. MIT
local INTERACTIVE = "in a start-up file, use: if [[ -o interactive ]]; then CMD; fi"
local PRIVATE = "use: local NAME"
local LIMIT = "use: ulimit -n N"
local TPUT = "use: tput NAME"
local MAPFILE = "use: $(<F)"
local MATCH = "use: [[ TEXT =~ PATTERN ]]"
return {
  ref = "zsh", ours = "dialectsh-zsh (scripts only)", program = "zsh",
  zmv = "nearest: for f in PATTERN; do mv -n -- $f NEW; done (a name that is taken is passed over, not an error for all)",
  zargs = "use: print -rN -- ARGUMENTS | xargs -0 CMD",
  zcalc = "use: print $(( EXPRESSION ))",
  zselect = "to wait N seconds, use: sleep N",
  sched = "use: { sleep N; CMD } &",
  noglob = "use: CMD 'PATTERN'",
  echoti = TPUT, echotc = TPUT, ["$terminfo"] = TPUT, ["$termcap"] = TPUT,
  ["zmodload zsh/terminfo"] = TPUT, ["zmodload zsh/termcap"] = TPUT,
  ["zmodload zsh/zselect"] = "to wait N seconds, use: sleep N",
  ["zmodload zsh/sched"] = "use: { sleep N; CMD } &",
  ["zmodload zsh/langinfo"] = "for the character set, use: locale charmap",
  ["zmodload zsh/mapfile"] = MAPFILE,
  ["zmodload zsh/pcre"] = MATCH,
  ["zmodload zsh/param/private"] = PRIVATE,
  ["zmodload zsh/rlimits"] = LIMIT,
  ["zmodload zsh/zprof"] = "without it: no profile of the functions",
  [":c modifier"] = "use: ${commands[NAME]}",
  zcompile = "without it: zsh reads the script itself each time",
  like = {{"^zle", INTERACTIVE}, {"^bindkey", INTERACTIVE}, {"^comp", INTERACTIVE}, {"^bashcompinit", INTERACTIVE},
    {"^zstyle", INTERACTIVE}, {"^vared", INTERACTIVE}, {"^fc$", INTERACTIVE}, {"^history", INTERACTIVE}, {"^r$", INTERACTIVE},
    {"^promptinit", INTERACTIVE}, {"^prompt$", INTERACTIVE}, {"^add%-z", INTERACTIVE}, {"^ttyctl", INTERACTIVE},
    {"^print %-[sSz]", INTERACTIVE}, {"^setopt zle", INTERACTIVE}, {"^setopt correct", INTERACTIVE},
    {"^zmodload zsh/zle", INTERACTIVE}, {"^zmodload zsh/comp", INTERACTIVE}, {"^zmodload zsh/zleparameter", INTERACTIVE},
    {"^setopt %l+$", false}, {"^unsetopt %l+$", false}, {"^glob flags ", false}, {"^a negated pattern ", false},
    {"^glob qualifier [/F.@=p*%%rwxAIERWXsStfe+dlUugGamcLMTNDnYoOP:]", false}, {"^read ", false},
    {"^parameter flag %([#%%@AabcCDeEfFgiklLnoOPQqRstuUvVwWXz0~jmrSBIMNZ_p]%)$", false},
    {"^subscript flag %([bnewspfrRiIkK]", false}, {"^%[%[ .*completion system", false},
    {"%(deferred justification width%)$", false}, {"^print %-", false}, {"^emulate ", false}, {"^zsystem ", false},
    {"^zformat ", false}, {"^add%-zsh%-hook ", false}, {"^typeset %-T ", false}, {"^set .* without a name$", false},
    {"^functions .* listing$", false}, {"^zstyle %-", false}, {"^prompt ", false}, {"^glob modifier ", false},
    {"^search offsets ", false}, {"^padding ", false}, {"^parameter flag %(g%)", false}, {"^arithmetic output base", false},
    {"^%$%l+$", false},
    -- a mistake in the script, or a limit: the message is complete
    {"nesting$", true}, {"^unterminated ", true}, {"^incomplete ", true}, {"width$", true}, {"^expected ", true},
    {"^pattern %(", true}, {"^large pattern ", true}, {"^glob qualifier %[$", true}, {"without a number$", true},
    {"^%$%(%(", true}},
  none = "zmodload zsh/attr|zmodload zsh/cap|zmodload zsh/clone|zmodload zsh/curses|zmodload zsh/db/gdbm|"
    .. "zmodload zsh/deltochar|zmodload zsh/example|zmodload zsh/nearcolor|zmodload zsh/net/socket|zmodload zsh/net/tcp|"
    .. "zmodload zsh/newuser|zmodload zsh/system|zmodload zsh/watch|zmodload zsh/zftp|zmodload zsh/zpty|"
    .. "zregexparse|zpty|zsocket|ztcp|zcurses|disable|enable|zed|getln|pushln|unhash|emulate csh|:x modifier|"
    .. "$history|$historywords|$jobtexts|$jobstates|$widgets|$keymaps|zsystem flock"
}
