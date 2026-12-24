-- SPDX-License-Identifier: MIT
-- rt/hints/just.lua: what just 1.59.0 has and dialectsh-just does not, and what to write instead (lib/rt/hints.lua: the
-- key is the feature as the message names it). In a replacement the words in capitals are the reader's own, and what
-- stands between backquotes is just's own form. t/hints/just.tab has a case for each. MIT
local function xdg(name, home) return "use: env('" .. name .. "', env('HOME') / '" .. home .. "')" end
local function case(sed)
  return "for a fixed TEXT, write the result out; else in a recipe, for words without capitals inside, use: $(printf %s {{quote(TEXT)}} | "
    .. sed .. ")"
end
local TIMES = "without it: no time beside the commands"
local COMMENT = "without it: the comment of a recipe is not shown before it runs"
local LIST = "without it: --list has its usual form"
local ONE = "without it: a second name is a recipe to run too, not an error"
local CEILING = "without it: the justfile is looked for up to the root; to name it, use: -f FILE"
local WINDOWS = "it matters only on Windows: leave it out"
local MORE = "leave it out; the message for the first thing that needs it says what to do"
local ONEFILE = "for a recipe of another file, use: dialectsh-just -f FILE RECIPE"
local SAMEDIR = "for a recipe of another file, use: dialectsh-just -f FILE -d . RECIPE"
local LINES = "write one line, with \\n in \"...\" for a new line"
local DOTENV = "name the file .env and use: set dotenv-load"
local WHICH = "in the justfile, use: `command -v NAME || true`"
local WORKDIR = "use: dialectsh-just -f justfile -d DIR RECIPE"
return {
  ref = "just 1.59.0", ours = "dialectsh-just", program = "just",
  import = SAMEDIR, ["mod (modules)"] = ONEFILE, ["modules (`a::b` paths)"] = ONEFILE,
  unexport = "in the recipe, use: env -u NAME CMD",
  ["user-defined functions"] = "write the expression out where it is used",
  ["eager assignments"] = "leave it out: write NAME := VALUE",
  ["the `||` operator"] = "use: if A == '' { B } else { A }",
  ["the `&&` operator in expressions"] = "use: if A == '' { '' } else { B }",
  ["the `!` operator"] = "use: if A == '' { 'true' } else { '' }",
  ["`if` without `else`"] = "add: else { '' }",
  ["comparisons outside `if`"] = "use: if A == B { 'true' } else { '' }",
  ["assert()"] = "use: if A == B { '' } else { error(MESSAGE) }",
  ["regular expression conditions (`=~`, `!~`)"] =
    "in a recipe, use: if printf %s {{quote(TEXT)}} | grep -qE 'PATTERN'; then CMD; fi",
  ["indented strings and backticks (''' \"\"\" ```)"] = LINES,
  ["format strings (f\"...\")"] = "use: 'TEXT' + NAME",
  ["shell-expanded strings (x\"...\")"] = "use: env('NAME')",
  ["setting `working-directory`"] = WORKDIR,
  ["setting `no-cd`"] = "write [no-cd] above each recipe",
  ["setting `dotenv-path`"] = DOTENV, ["setting `dotenv-filename`"] = DOTENV,
  ["setting `unstable`"] = MORE, ["setting `minimum-version`"] = "without it: the version is not checked", ["setting `lists`"] = MORE,
  ["attribute `working-directory`"] = "begin each line with: cd DIR &&",
  ["attribute `script`"] = "leave it out, and begin the recipe with the line: #!/bin/sh -eu",
  ["attribute `parallel`"] = "without it: the dependencies run one after the other",
  ["attribute `metadata`"] = "without it: the recipe runs, and no command shows the metadata",
  ["function `home_directory`"] = "use: env('HOME')",
  ["function `cache_directory`"] = xdg("XDG_CACHE_HOME", ".cache"),
  ["function `config_directory`"] = xdg("XDG_CONFIG_HOME", ".config"),
  ["function `config_local_directory`"] = xdg("XDG_CONFIG_HOME", ".config"),
  ["function `data_directory`"] = xdg("XDG_DATA_HOME", ".local/share"),
  ["function `data_local_directory`"] = xdg("XDG_DATA_HOME", ".local/share"),
  ["function `executable_directory`"] = xdg("XDG_BIN_HOME", ".local/bin"),
  ["function `runtime_directory`"] = "use: env('XDG_RUNTIME_DIR')",
  ["function `canonicalize`"] = "in the justfile, use: `realpath PATH`",
  ["function `datetime`"] = "in the justfile, use: `date +FORMAT`",
  ["function `datetime_utc`"] = "in the justfile, use: `date -u +FORMAT`",
  ["function `sha256_file`"] = "in the justfile, use: `h=$(sha256sum FILE) && echo ${h%% *}`",
  ["function `uuid`"] = "in the justfile, use: `cat /proc/sys/kernel/random/uuid`",
  ["function `read`"] = "in the justfile, use: `cat FILE`",
  ["function `shell`"] = "in the justfile, use: `CMD`",
  ["function `which`"] = WHICH, ["function `require`"] = "in the justfile, use: `command -v NAME`",
  ["function `recipe_name`"] = "write the name out",
  ["function `replace_regex`"] = "in a recipe, use: $(printf %s {{quote(TEXT)}} | sed -E 's/PATTERN/NEW/g')",
  ["function `source_file`"] = "use: justfile()", ["function `module_file`"] = "use: justfile()",
  ["function `source_directory`"] = "use: justfile_directory()",
  ["function `module_directory`"] = "use: justfile_directory()",
  ["function `kebabcase`"] = case("tr 'A-Z _' 'a-z--'"), ["function `snakecase`"] = case("tr 'A-Z -' 'a-z__'"),
  ["function `shoutykebabcase`"] = case("tr 'a-z _' 'A-Z--'"),
  ["function `shoutysnakecase`"] = case("tr 'a-z -' 'A-Z__'"),
  ["option `--dump`"] = "for one recipe, use: --show RECIPE",
  ["option `--usage`"] = "use: --show RECIPE",
  ["option `--variables`"] = "for the names with their values, use: --evaluate",
  ["option `--choose`"] = "use: --list, then give the name of a recipe",
  ["option `--color`"] = "without it: the output has no colours",
  ["option `--command-color`"] = "without it: the output has no colours",
  ["option `--highlight`"] = "without it: the commands are not shown in bold",
  ["option `--no-highlight`"] = "it is what happens anyway: leave it out",
  ["option `--shell`"] = "in the justfile, use: set shell := ['SHELL', '-c']",
  ["option `--shell-arg`"] = "in the justfile, use: set shell := ['SHELL', 'OPTION']",
  ["option `--dotenv-path`"] = DOTENV, ["option `-E` (--dotenv-path)"] = DOTENV,
  ["option `--dotenv-filename`"] = DOTENV, ["option `-F` (--dotenv-filename)"] = DOTENV,
  ["option `--justfile-name`"] = "use: -f FILE",
  ["option `--global-justfile`"] = "use: -f FILE", ["option `-g` (--global-justfile)"] = "use: -f FILE",
  ["option `--jobs`"] = "without it: one recipe runs at a time", ["option `-j` (--jobs)"] = "without it: one recipe runs at a time",
  ["option `--default-list`"] = "use: --list", ["option `--group`"] = "for the recipes of every group, use: --list",
  ["option `-v` given more than once"] = "use: -v",
  like = {
    {"^option `%-%-timestamp", TIMES},
    {"^option `%-%-time`$", "without it: the time of a recipe is not shown; in a recipe, use: time CMD"},
    {"^option `%-%-explain`$", COMMENT},
    {"^option `%-%-list%-", LIST}, {"^option `%-%-alias%-style`$", LIST}, {"^option `%-%-no%-aliases`$", LIST},
    {"^option `%-%-one`$", ONE}, {"^option `%-%-ceiling`$", CEILING},
    {"^option `%-%-no%-cache`$", "without a recipe with [cache], leave it out"}, {"^option `%-%-cygpath`$", WINDOWS}, {"^option `", false}, {"^function `", false}, {"^setting `", false},
    {"^attribute `", false}, {"^`JUST_COLOR=", "without it: the output has no colours"},
    {"^environment variable `JUST_DOTENV_[FP]", DOTENV},
    {"^environment variable `JUST_JUSTFILE_NAME", "use: -f FILE"}, {"^environment variable `JUST_DEFAULT_LIST", "use: --list"},
    {"^environment variable `JUST_TIMESTAMP", TIMES},
    {"^environment variable `JUST_EXPLAIN", COMMENT}, {"^environment variable `JUST_LIST", LIST},
    {"^environment variable `JUST_ONE", ONE}, {"^environment variable `JUST_CEILING", CEILING}, {"^environment variable `", false},
    {"^`JUST_EVALUATE_FORMAT=", false}, {"^exporting `", false}, {"^non%-literal `set windows%-shell", WINDOWS},
    {"^non%-literal `set ", "write the program and its arguments as plain strings"}
  },
  none = "a NUL byte in the justfile|attributes on a setting|starred dependency arguments|mapped dependencies (*(...))|list literals ([...])|"
    .. "non-comparison `if` conditions|the `++` operator|more than one [default] recipe|Markdown justfiles|module overrides"
}
