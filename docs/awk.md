<!-- SPDX-License-Identifier: MIT -->
# Awk script compatibility

The bundled `awk` is One True Awk with changes of this project, among them many GNU awk extensions. A script in any
shell frontend gets it as `awk`; `dialectsh --applet awk` runs it by itself. This page lists what works beyond POSIX
awk, and what is known to differ from GNU awk.

## Common scripts

* `switch (expression)` evaluates the selector once. Cases accept literals
  and regular expressions. Execution falls through until a `break`, another
  control transfer or the end of the switch.
* Use `@load "filefuncs"` to enable `stat`, `statvfs`, `chdir` and `fts`.
  Other built-in modules include `readfile`, `readdir`, `fnmatch`, `ordchr`,
  `time` and `intdiv`. Loading a module enables its functions for the current
  invocation. The applet cannot load arbitrary shared libraries.
* With `@load "readfile"`, use `readfile(path)` to read a text file as a
  string or set `PROCINFO["readfile"] = 1` for one record per file.
  With `@load "readdir"`, directory arguments yield records containing
  the inode number, filename and type separated by slashes.

* A bare variable can stand alone as a statement. Statements after a nested
  block run after the whole block. The applet also accepts the `%F` fixed-point
  conversion and a beginning anchor after a nullable regex prefix.
* `match(text, pattern, groups)` clears the array, puts the whole match at
  index 0 and saves participating groups at indices 1 and up. Read
  `groups[i,"start"]` and `groups[i,"length"]` for character positions and sizes.
* Use `\y` for a word boundary, `\B` for a non-boundary, and `\<` and `\>`
  for word start and end. Comparisons, `match`, `sub` and `gsub` use the project's
  POSIX regex engine for these assertions. Repeated substitutions retain the
  previous character when testing the next boundary.
* `split(text, fields, separator, gaps)` saves the separator after field i
  in `gaps[i]`. With a space separator, leading whitespace goes in `gaps[0]`.

* `gensub(pattern, replacement, which [, text])` returns the changed string and leaves
  the input alone. Use a positive occurrence number or `"g"` for all matches.
  In a quoted replacement, `"\\2-\\1"` reverses two captured groups and `"&"` inserts the
  whole match. Captures use the project's POSIX regex engine. Escape handling can
  differ from the awk DFA used by `sub` and `gsub`.
* `FIELDWIDTHS` counts characters, supports `skip:width` and a final `*`, and takes
  effect for the next record. Assigning `FS` or `FPAT` selects that mode again.
  `PROCINFO["FS"]` reports the mode. Invalid widths fail at assignment, even if the script never reads a field.
* `getline` evaluates its target even at EOF. Redirection open failures set `ERRNO`
  and `PROCINFO["errno"]`. `PROCINFO["strftime"]` supplies the usual date format.
* `isarray` and single-argument `typeof` inspect the current value. An unused
  function parameter is `untyped`. Using it as a scalar without assigning a value
  makes it `unassigned`. Missing fields and the initial record are also `unassigned`.
* Arithmetic on a string leaves its comparison type intact. For example, after
  `s = "00"; n = s + 0`, the test `s == 0` is false. A nonempty string such as
  `"0"` enables `IGNORECASE`, while numeric zero disables it.
* Numeric conversions retain subnormal values. Signed zero
  survives arithmetic and `printf`. Ordinary printing uses decimal digits for
  integral values, including zero, within the precision of a double.
  Using a number as a key before assigning or returning it preserves its numeric type.
* In `sub` and `gsub`, four consecutive backslashes in the replacement value
  produce two literal backslashes before processing the rest of the replacement.
* Octal and hexadecimal literals work in source. Fields still convert as decimal.
  Use `strtonum` for explicitly nondecimal input.
* Set `IGNORECASE=1` for locale-aware case folding in comparisons, `index`, regexes and
  sorting. A single literal `FS` and array subscripts remain case sensitive.
* `asort(a)` replaces the array with its sorted values. `asorti(a, keys)` saves
  the sorted keys in a separate array. Both return the count. The optional third
  argument accepts the same built-in orders as `PROCINFO["sorted_in"]`, including
  `@ind_str_asc` and `@val_num_desc`. An ordered loop snapshots keys on entry.
  You can also supply a function name. The function receives two key/value
  pairs and returns a negative number, zero or a positive number for less than,
  equal or greater than. Sorting uses copies of the original entries.
* By default arrays of canonical nonnegative integer keys up to 2147483647
  iterate in ascending order, even after deletions. Use an explicit numeric
  loop for portable scripts.
* With `fn = "toupper"`, `@fn(text)` calls `toupper(text)`. A parameter can
  hold the function name too. The read-only `FUNCTAB` lists builtins and user functions.
  Indirect `sub` and `gsub` take two arguments and update the current record.
* `PROCINFO["identifiers"]` describes the names visible before `BEGIN`. Sort
  `SYMTAB` or `FUNCTAB` into a separate array to retain the original table.
* A previously unused variable passed to two array parameters refers to the same
  array. A scalar parameter still has its own value. Using the same argument
  as a scalar and an array raises a type error.
* Use `print line |& cmd` and `cmd |& getline reply` to talk to a single child.
  Call `close(cmd, "to")` to send EOF before reading its remaining output.
  `close(cmd)` closes both ends and returns the command status.
* For command pipes, `PROCINFO[cmd, "READ_TIMEOUT"]` specifies milliseconds.
  A timeout sets `ERRNO` and returns -1. With `PROCINFO[cmd, "RETRY"]` present,
  it returns -2 and preserves an incomplete line for the next read.
* `ENVIRON` is the environment of the commands awk starts. After `ENVIRON["LANG"] = "C"` or `delete ENVIRON["LANG"]`,
  `system()`, both kinds of pipes and `|&` start their commands with the change. The shell that runs awk and other awks
  of a pipeline keep theirs. With `--posix`, or `POSIXLY_CORRECT` in the environment, commands get the environment
  awk was started with. A policy and `--untrusted` treat a name set this way like one the shell exported.
* In the C locale, `_"text"`, `dcgettext` and `dcngettext` use the supplied
  messages. Directory bindings made by `bindtextdomain` belong to one invocation.
  The applet does not load translation catalogs.
* Store a pattern as `r = @/[[:digit:]]+/` to pass it to another function.
  `typeof(r)` returns `"regexp"`. A single-character pattern such as `@/./`
  keeps its regexp meaning in `FS`, `RS` and as a literal argument to `split`.
* `patsplit(text, fields, pattern, gaps)` uses the FPAT scanner and saves the
  text before the first match in `gaps[0]`. Omit the fourth argument to discard
  separators and the third to use FPAT.
* `RT` holds the matched record separator for ordinary text input, including
  regex and paragraph separators. An unterminated last record has an empty RT.
* A direct function call in a later `print` argument can print its own complete
  line first. Calls inside larger expressions still use streaming output.

## Formatting programs

Use `awk -oformatted.awk -f input.awk` or `awk --pretty-print=formatted.awk -f input.awk`
to check syntax and format a program without running its actions. The default
destination is `awkprof.out`. Use `-o-` for standard output. The formatter
indents blocks and separates statements while preserving expression spelling,
comments and include directives. Layout differs from GNU awk's pretty printer.

## Known differences from GNU awk

| Area | What differs or is missing |
| --- | --- |
| Diagnostics, lint and invalid programs | GNU source locations, warning policy, type checks and error timing differ. Some cases also exercise missing features. |
| Indirect calls | Some argument validation and error reporting differ from direct calls. |
| Dynamic libraries and profiling | The applet has no dynamic module loader or execution counters. |
| Sorting and array iteration | Mixed keys retain native hash order. Ties may iterate differently. |
| IGNORECASE | Case mapping uses single characters. Multi-character folds are unsupported. |
| Regexes and substitutions | The field and record scanners still use the native DFA. Escapes, collating elements and replacement backslashes differ between engines. |
| I/O | No socket or pseudo-terminal coprocesses. Read timeouts apply to command pipes. Complex getline expressions can differ in precedence. |
| PROCINFO, SYMTAB, FUNCTAB and type introspection | GNU internal storage categories and the second argument to typeof are unsupported. |
| ENVIRON | A number reaches a command as its text (GNU awk passes an empty string), formatted with the `CONVFMT` in force when the command starts. Setting `ENVIRON["TZ"]` changes the time zone of commands, not of awk's own `strftime` and `mktime`. |
| Binary data | The underlying strings end at NUL. Printing a NUL with %c works, storing embedded NULs remains unsupported. |
| Numeric extremes, MPFR, random sequences and unusual formats | A number too large for a double reads as 0. The applet uses double precision, its own random sequence and a different format parser. |
