-- SPDX-License-Identifier: MIT
-- rt/bash_help.lua: builtin help.
local R, vp = R, vp
local X = R.need("bash")
local BB = X.BB
local concat = table.concat
local sub, find, match = string.sub, string.find, string.match
local say = X.say
local out = R.need("bash_options").out
local sortedkeys = R.need("bash_complete").sortedkeys

-- help: the synopsis of each builtin and keyword (bash's interface); `help -s NAME` is what completion functions
-- read options from. A pattern matches the topics that start with it, or as a glob; none: status 1
local HELPSYN = [==[
!: ! PIPELINE
(( ... )): (( expression ))
.: . [-p path] filename [arguments]
:: :
[: [ arg... ]
[[ ... ]]: [[ expression ]]
alias: alias [-p] [name[=value] ... ]
bg: bg [job_spec ...]
bind: bind [arguments] (settings ignored)
break: break [n]
builtin: builtin [shell-builtin [arg ...]]
caller: caller [expr]
case: case WORD in [PATTERN [| PATTERN]...) COMMANDS ;;]... esac
cd: cd [-L|[-P [-e]]] [-@] [dir]
command: command [-pVv] command [arg ...]
compgen: compgen [-V varname] [-abcdefgjksuv] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [-X filterpat] [-P prefix] [-S suffix] [word]
complete: complete [-abcdefgjksuv] [-pr] [-DEI] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [-X filterpat] [-P prefix] [-S suffix] [name ...]
compopt: compopt [-o|+o option] [-DEI] [name ...]
continue: continue [n]
coproc: coproc [NAME] command [redirections]
declare: declare [-aAfFgiIlnrtux] [name[=value] ...] or declare -p [-aAfFilnrtux] [name ...]
dirs: dirs [-clpv] [+N] [-N]
disown: disown [-h] [-ar] [jobspec ... | pid ...]
echo: echo [-neE] [arg ...]
enable: enable [-a] [-nps] [name ...]
eval: eval [arg ...]
exec: exec [-cl] [-a name] [command [argument ...]] [redirection ...]
exit: exit [n]
export: export [-fn] [name[=value] ...] or export -p [-f]
false: false
fc: fc [-e ename] [-lnr] [first] [last] or fc -s [pat=rep] [command]
fg: fg [job_spec]
for: for NAME [in WORDS ... ] ; do COMMANDS; done
function: function name { COMMANDS ; } or name () { COMMANDS ; }
getopts: getopts optstring name [arg ...]
hash: hash [-lr] [-p pathname] [-dt] [name ...]
help: help [-dms] [pattern ...]
history: history [-c] [-d offset] [n] or history -a|-r|-w [filename] or history -s arg [arg...]
if: if COMMANDS; then COMMANDS; [ elif COMMANDS; then COMMANDS; ]... [ else COMMANDS; ] fi
jobs: jobs [-lnprs] [jobspec ...] or jobs -x command [args]
kill: kill [-s sigspec | -n signum | -sigspec] pid | jobspec ... or kill -l [sigspec]
let: let arg [arg ...]
local: local [option] name[=value] ...
logout: logout [n]
mapfile: mapfile [-d delim] [-n count] [-O origin] [-s count] [-t] [-u fd] [-C callback] [-c quantum] [array]
popd: popd [-n] [+N | -N]
printf: printf [-v var] format [arguments]
pushd: pushd [-n] [+N | -N | dir]
pwd: pwd [-LP]
read: read [-rs] [-a array] [-d delim] [-n nchars] [-N nchars] [-p prompt] [-t timeout] [-u fd] [name ...]
readarray: readarray [-d delim] [-n count] [-O origin] [-s count] [-t] [-u fd] [-C callback] [-c quantum] [array]
readonly: readonly [-aAf] [name[=value] ...] or readonly -p
return: return [n]
select: select NAME [in WORDS ... ;] do COMMANDS; done
set: set [-abefhkmnptuvxBCEHPT] [-o option-name] [--] [-] [arg ...]
shift: shift [n]
shopt: shopt [-pqsu] [-o] [optname ...]
source: source [-p path] filename [arguments]
suspend: suspend (unsupported)
test: test [expr]
time: time [-p] pipeline
times: times
trap: trap [-Plp] [[action] signal_spec ...]
true: true
type: type [-afptP] name [name ...]
typeset: typeset [-aAfFgiIlnrtux] name[=value] ... or typeset -p [-aAfFilnrtux] [name ...]
ulimit: ulimit [-SHabcdefiklmnpqrstuvxPRT] [limit]
umask: umask [-p] [-S] [mode]
unalias: unalias [-a] name [name ...]
unset: unset [-f] [-v] [-n] [name ...]
until: until COMMANDS; do COMMANDS-2; done
wait: wait [-fn] [-p var] [id ...]
while: while COMMANDS; do COMMANDS-2; done
{ ... }: { COMMANDS ; }
]==]
-- a line on what each one does, in dialectsh's words (bash's own texts are not reproduced)
local HELPDESC = [==[
!: Runs the pipeline and inverts its status.
(( ... )): Evaluates an arithmetic expression; status 0 when it is not zero.
.: Runs a file's commands in this shell.
:: Does nothing and succeeds.
[: The test command, ended by ].
[[ ... ]]: Tests a condition, with patterns and regular expressions, without word splitting.
alias: Defines or lists aliases.
bg: Continues stopped jobs in the background.
bind: Leaves key bindings unchanged. Interactive shells refuse -x and key macros.
break: Leaves the innermost loop, or the n-th one.
builtin: Runs a builtin, skipping functions of that name.
caller: Tells where the current function or sourced file was called from.
case: Runs the commands of the first pattern the word matches.
cd: Changes the working directory.
command: Runs a command, skipping functions; with -v or -V, tells what a name is.
compgen: Prints the completions of a word.
complete: Defines how a command's arguments are completed.
compopt: Changes completion options, also while completing.
continue: Goes on with the next turn of the innermost loop, or the n-th one.
coproc: Runs a command in the background with pipes to and from it.
declare: Sets variables and their attributes, or shows them.
dirs: Shows the directory stack.
disown: Removes jobs from the job table.
echo: Prints its arguments.
enable: Turns builtins on or off. Loadable builtins are not supported.
eval: Runs its arguments as shell code.
exec: Replaces the shell with a command, or changes this shell's redirections.
exit: Leaves the shell with a status.
export: Marks variables for the environment of commands.
false: Fails.
fc: Lists, edits or reruns commands from the history.
fg: Brings a job to the foreground.
for: Runs commands once for each word, or as an arithmetic loop.
function: Defines a function.
getopts: Reads the next option from the positional parameters.
hash: Remembers or forgets where commands are.
help: Shows the builtins and keywords.
history: Shows or changes the command history. Options -p and -n are not supported.
if: Runs commands depending on the status of others.
jobs: Lists the jobs.
kill: Sends a signal to processes or jobs; -l lists signals.
let: Evaluates arithmetic expressions.
local: Makes variables local to a function.
logout: Leaves a login shell.
mapfile: Reads lines into an array.
popd: Takes a directory off the stack and goes there.
printf: Prints its arguments by a format.
pushd: Puts a directory on the stack and goes there.
pwd: Prints the working directory.
read: Reads a line into variables. Line editing options -e, -E and -i are ignored.
readarray: Reads lines into an array (the same as mapfile).
readonly: Makes variables read-only, or lists them.
return: Leaves a function or sourced file with a status.
select: Shows a numbered menu of words and runs commands with the one picked.
set: Sets shell options and the positional parameters, or lists the variables.
shift: Drops the first n positional parameters.
shopt: Sets, clears or shows shell options.
source: Runs a file's commands in this shell.
suspend: Suspending this shell is not supported.
test: Checks files, strings and numbers; status 0 when true.
time: Runs a pipeline and reports how long it took.
times: Shows the CPU times of the shell and its children.
trap: Runs commands when the shell gets signals or reaches events.
true: Succeeds.
type: Tells how a name would run.
typeset: Sets variables and their attributes (the same as declare).
ulimit: Shows or sets resource limits.
umask: Shows or sets the file creation mask.
unalias: Removes aliases.
unset: Removes variables or functions.
until: Runs commands while a test fails.
wait: Waits for jobs or processes and returns their status.
while: Runs commands while a test succeeds.
{ ... }: Runs a list of commands as one group.
]==]
local HELPOPTS = {
  cd = {
    L = "Resolve the path using logical directory names.",
    P = "Resolve symbolic links in the path.",
    e = "Fail if the physical directory cannot be determined.",
    ["@"] = "Enter a directory of extended attributes where supported."
  },
  kill = {
    s = "Choose the signal by name.",
    n = "Choose the signal by number.",
    l = "List signal names or translate a signal number.",
    L = "List signals in a table."
  },
  read = {
    a = "Put the words into an indexed array.",
    d = "End the line at this character, not a newline.",
    e = "Ignored. Line editing is unavailable.",
    E = "Ignored. Line editing is unavailable.",
    i = "Accept initial text but ignore it.",
    n = "Stop after this many characters, or at the delimiter.",
    N = "Read exactly this many characters; the delimiter is not special.",
    p = "Show this prompt first, on a terminal.",
    r = "Keep backslashes as they are.",
    s = "Do not echo what is typed.",
    t = "Give up after this many seconds.",
    u = "Read from this file descriptor."
  },
  printf = {v = "Put the output into a variable, not on standard output."},
  hash = {
    d = "Forget where each NAME is.",
    l = "List the remembered names as commands that remember them again.",
    p = "Remember this file as NAME (-p FILE NAME).",
    r = "Forget every remembered name.",
    t = "Print where each NAME is remembered."
  },
  pushd = {
    n = "Change the stack only; stay in the current directory.",
    ["+N"] = "Rotate the stack so that entry N, counted from the left of dirs, is on top.",
    N = "Rotate the stack so that entry N, counted from the right of dirs, is on top."
  },
  popd = {
    n = "Change the stack only; stay in the current directory.",
    ["+N"] = "Remove entry N, counted from the left of dirs.",
    N = "Remove entry N, counted from the right of dirs."
  },
  dirs = {
    c = "Empty the stack.",
    l = "Print directories in full, without ~ for the home directory.",
    p = "Print one directory per line.",
    v = "Print one directory per line, numbered.",
    ["+N"] = "Print only entry N, counted from the left.",
    N = "Print only entry N, counted from the right."
  },
  help = {
    d = "Give each topic's one-line description.",
    m = "Show each topic as a manual page.",
    s = "Give each topic's synopsis only."
  },
}
local function helpopts(t)
  local h, text = HELPOPTS[t[1]], {}
  if h then
    for _, c in ipairs(sortedkeys(h)) do
      text[#text + 1] = "    " .. (sub(c, 1, 1) == "+" and "" or "-") .. c .. "  " .. h[c] .. "\n"
    end
  end
  return concat(text)
end
local helptopics
BB.help = function(S, a)
  if not helptopics then
    helptopics = {}
    local d = {}
    for l in string.gmatch(HELPDESC, "[^\n]+") do
      local t, s = match(l, "^(.-): (.*)$")
      d[t] = s
    end
    for l in string.gmatch(HELPSYN, "[^\n]+") do
      local t, s = match(l, "^(.-): (.*)$")
      helptopics[#helptopics + 1] = {t, s, d[t] or ""}
    end
  end
  local i, o = 2, {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in string.gmatch(sub(a[i], 2), ".") do
      if not find("dms", c, 1, true) then
        say(S, "help: -" .. c .. ": invalid option")
        vp.write(2, "help: usage: help [-dms] [pattern ...]\n")
        return 2
      end
      o[c] = true
    end
    i = i + 1
  end
  if a[i] == "--" then
    i = i + 1
  end
  if not a[i] then
    out(
      "dialectsh bash, version " .. X.VERSION .. "\nThese shell commands are defined internally.\n" ..
      "dialectsh bash dialect: the builtin commands and keywords. `help NAME' shows one; `help -d PATTERN' says in a\
line what each one that matches does.\n\n")
    for _, t in ipairs(helptopics) do
      out(t[2] .. "\n")
    end
    -- Bash checks writes for named topics only.
    S.wfail = nil
    return 0
  end
  local any = false
  local function isglob(p)
    return find(p, "[*?]") or find(p, "%[.-%]")
  end
  -- (a first pattern with glob characters: one heading naming all the patterns, before what they match, bash)
  local hd = isglob(a[i]) and "Shell commands matching keyword" .. (#a > i and "s" or "") .. " `" .. concat(a, ", ", i) .. "'\n\n"
  for k = i, #a do
    local p = a[k]
    local hits = {}
    local glob = isglob(p)
    -- (a topic of exactly that name is the one shown; else those it begins or, as a pattern, matches, bash)
    for _, t in ipairs(helptopics) do
      if t[1] == p then
        hits[1] = t
      end
    end
    if #hits == 0 then
      for _, t in ipairs(helptopics) do
        if sub(t[1], 1, #p) == p or (glob and X.match(S, t[1], p)) then
          hits[#hits + 1] = t
        end
      end
    end
    if hd and #hits > 0 then
      out(hd)
      hd = nil
    end
    for _, t in ipairs(hits) do
      any = true
      if o.d then
        out(t[1] .. " - " .. t[3] .. "\n")
      elseif o.s then
        out(t[1] .. ": " .. t[2] .. "\n")
      elseif o.m then
        out("NAME\n    " .. t[1] .. " - " .. t[3] .. "\n\nSYNOPSIS\n    " .. t[2] .. "\n\n")
      else
        out(t[1] .. ": " .. t[2] .. "\n    " .. t[3] .. "\n" .. helpopts(t) .. "    (the bash manual has the details)\n\n")
      end
    end
  end
  if not any then
    local p = a[#a]
    say(S, "help: no topic matches `" .. p .. "'; `help' lists them all")
    return 1
  end
  return 0
end
