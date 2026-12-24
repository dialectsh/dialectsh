-- SPDX-License-Identifier: MIT
-- rt/hints/task.lua: what go-task 3.55.0 has and dialectsh-task does not, and what to write instead (lib/rt/hints.lua).
-- A key that no table lists may be a typing error: then only "does not have this" is said. In a replacement the words
-- in capitals are the reader's own. t/hints/task.tab has a case for each. MIT
local AGAIN = "nearest: take watch out, then: while sleep 1; do dialectsh-task NAME; done (a task without sources: runs each second)"
local ITEMS = "write the combinations as a list, use: for: [ITEM1, ITEM2]"
local WRITE = "write the path out"
local OUTPUT = "without it: the lines of tasks that run at the same time are mixed"
local SHELL = "in vars, use: NAME: {sh: CMD}, and {{.NAME}}"
local function sh(cmd) return "in vars, use: NAME: {sh: " .. cmd .. "}, and {{.NAME}}" end
local M = {
  ref = "go-task", ours = "dialectsh-task", program = "task",
  ["for: matrix"] = ITEMS, ["for: in deps"] = "write one entry of deps for each item",
  ["requires: enum"] = "in preconditions, use: sh: 'case {{.NAME}} in VALUE1|VALUE2) ;; *) exit 1 ;; esac'",
  ["the option --watch"] = AGAIN, ["the option -w (--watch)"] = AGAIN,
  ["the option --json"] = "nearest: --list-all (text, no JSON)", ["the option -j (--json)"] = "nearest: --list-all (text, no JSON)",
  ["the option --no-status"] = "it matters only with --json, which is not here either: leave it out",
  ["the option --global"] = "use: --taskfile ~/Taskfile.yml",
  ["the option -g (--global)"] = "use: --taskfile ~/Taskfile.yml",
  ["the option --interactive"] = "give the values, use: dialectsh-task TASK NAME=VALUE",
  ["templates in an include's dir"] = WRITE,
  ["the template function trimall"] = "use: trimAll", ["the template function biggest"] = "use: max",
  ["the template function toYaml"] = "use: toJson (JSON is YAML too)",
  ["the template function b64enc"] = sh("\"printf %s 'TEXT' | base64 -w0\""),
  ["the template function b64dec"] = sh("\"printf %s 'TEXT' | base64 -d\""),
  ["the template function sha1sum"] = sh("\"printf %s 'TEXT' | sha1sum | cut -c1-40\""),
  ["the template function uuid"] = sh("cat /proc/sys/kernel/random/uuid"),
  ["the template function uuidv4"] = sh("cat /proc/sys/kernel/random/uuid"),
  like = {
    {"^watch: ", AGAIN}, {"^prompt: ", "once the user has agreed, use: --yes"},
    {"^%-%-output ", OUTPUT}, {"^output: ", OUTPUT},
    {"^the option %-%-output%-group%-error", "without it: the output of a command that succeeds is shown too"},
    {"^the option %-%-output%-group", "without it: no line before and after the output of a task"},
    {"^shopt: ", "begin the command with: shopt -s OPTION;"},
    {"^remote Taskfiles", "save it as a file, and write its path"},
    {"^templates in an include's taskfile", WRITE},
    {"^set: ", "begin the command with: set -o OPTION;"},
    {"^the task key 'failfast'", "without it: the other dependencies run to their end when one fails"},
    {"^the task key 'if'", "in the command, use: if COND; then CMD; fi"},
    {"^the command key 'if'", "in the command, use: if COND; then CMD; fi"},
    {"^the dependency key 'for'", "write one entry of deps for each item"},
    {"^the template function ", SHELL}, {"^the option %-", false}, {"^{{", false}
  },
  none = "defer: inside a deferred command"
}
-- mustNAME fails where NAME gives an empty value
for w in ("append compact first has initial last prepend push rest reverse toJson toPrettyJson toRawJson uniq without"):gmatch("%S+") do
  M["the template function must" .. w:sub(1, 1):upper() .. w:sub(2)] = "use: " .. w
end
return M
