# zsh

**Status: experimental, early.** `dialectsh-zsh` runs non-interactive zsh scripts, plus the non-interactive parts of
zsh dotfiles and plugins. It does not provide an interactive zsh session.
`dialectsh --install-links DIR` omits `zsh`. Request it explicitly with `dialectsh --install-links DIR zsh`.

```console
$ dialectsh-zsh script.zsh args
$ dialectsh-zsh -c 'files=(a.txt b.log c.txt); print -l ${(o)files:#*.log}'
a.txt
c.txt
$ dialectsh-zsh --version | head -n 1
dialectsh 0.1.6 (zsh 5.9 compatible script mode, non-interactive)
```

A link named `zsh` runs the same mode.

## What works

- Indexed and associative arrays, parameter flags and modifiers, reverse subscripts, and
  assignments such as `${cache[$key]:=default}`.
- Scalar and array pairs with `typeset -T`, explicit widths with `-L`, `-R` and `-Z`, and integer
  bases. For example, `typeset -T SEARCH dirs` ties the colon-separated value to the array.
- Short loops, `foreach`, anonymous functions, global and suffix aliases, and `emulate -L`.
- Extended patterns with exclusions and counted repetitions, KSH_GLOB, glob qualifiers and
  brace expansion. Conditional matches can populate `$MATCH` and `$match`, or `$BASH_REMATCH`.
- Script prompts with `print -P` and `(%)`, including source locations, colors, bold, underline
  and standout, date formats and selected conditions. The clock provides microsecond precision, so nine-digit fractional
  timestamps have three trailing zeroes.
- `autoload`, function copying, `whence`, `which` and `where`. The built-in implementations of
  `is-at-least`, `add-zsh-hook` and `colors` require autoloading. The hook helper supports `chpwd`.
- Local options and traps, directory stacks, `cdpath`, and `=command` path lookup.
- Bare redirections with `NULLCMD` and `READNULLCMD`. File substitution with `=(...)` produces
  seekable input via a descriptor path. Scripts that need a persistent filename must create one.
- Context-based `zstyle` definitions and lookups, including evaluated values, and
  `zformat` message templates and aligned columns.
- Arithmetic functions registered with `functions -M`, function tracing and
  `DEBUG` trap command skipping. Time formatting with `strftime` accepts explicit nanoseconds.

## Measured

The project differential suite compares the development build with zsh 5.9 on
openSUSE. The command, from the harness directory: `sh t/zsh/diff.sh -v`, with normal signal dispositions. The harness is
not in this repository; it is in the compatibility repository, linked below. Of 262 cases,
261 matched on stdout and status, and 257 matched on stderr. In `w7_dirs`, native zsh finds
the system function file for `autoload +X is-at-least`. The built-in implementation can run
without that file, but the explicit load still reports the missing file.

The [compatibility harness](https://github.com/dialectsh/dialectsh-tests) runs each upstream
case with its file's setup in a fresh directory. With the 0.1.2 release build, 1,314 of the 2,110 `zsh-ztst` cases
match, where the stored reference zsh passes 1,387, and 89 of the 93 `zsh-cases`,
the part of the project cases above that is published there. Many of the other upstream cases also
fail for the reference: they depend on state from earlier cases, an upstream build tree, or interactive facilities.

Of 711 files from oh-my-zsh, zsh-users, pure and zsh-defer, 608 behave as in zsh when sourced, 98 are refused with a
message because they need interactive zsh, and 5 differ.

## Refused

Direct use of these features stops the script with status 1. The message has the form
`NAME:LINE: WHAT: zsh has it, dialectsh-zsh (scripts only) does not; WAY OUT`.

```console
$ dialectsh-zsh -c 'bindkey -e'
zsh:1: bindkey: zsh has it, dialectsh-zsh (scripts only) does not; in a start-up file, use: if [[ -o interactive ]]; then CMD; fi
```

- Interactive mode, job control, ZLE, `bindkey`, `vared`, completion, history and `sched`.
- Module commands including `zpty`, `zsocket`, `ztcp`, `zselect` and `zcurses`.
- A word whose brace expansion makes more than 100,000,000 words, except a `for` over one literal range.
- `emulate csh`, deferred justification widths, selected glob flags and options such as KSH_TYPESET.

Loading an unsupported module with `zmodload` prints a diagnostic and returns status 1. This failure can be
tested, and execution can continue. For example, `zmodload zsh/zpty; print after` prints `after` and ends with status 0.
Calling `zpty` directly stops the script with status 1.

`zmodload zsh/stat` gives `zstat`. The rest of zsh's function library (`zargs`, `zmv`, …) is not shipped.

## Remaining compatibility gaps

The file prefixes below refer to upstream zsh tests.

| Files | Remaining cause |
|---|---|
| A01, A02, A03, D08 | Rare grammar, quoting and alias combinations require changes to when the parser recognizes errors and expands tokens. |
| A04, A05, E01 | MULTIOS and coprocess redirections need coordinated descriptor ownership, streaming and child cleanup. |
| A04, E01 | NO_CLOBBER append and CLOBBER_EMPTY need file-open semantics that avoid a race between checking and opening a file. |
| A06, B02, D06 | Array slices in declarations, unusual key escaping and hash iteration depend on declaration context or native hash order. |
| B04, B12 | The interactive buffer and resource-limit module are outside script mode. In B12, missing module support now causes setup to return before the test runs. |
| B07, E01, E03 | Alternate emulations and reserved word handling affect both parsing and execution. |
| D07 | Multibyte identifiers and invalid byte sequences require coordinated lexer, locale and matcher behavior. |
| C02, C04 | Exact function listings need more source information. Autoload diagnostics vary by emulation. |
| C05, E02 | Debug events for logical lists and tracing redefined functions require additional execution context. |
| D01, D02, D04 | Custom directory displays, pattern disabling and uncommon flag combinations need further prompt and expansion work. |
| D03 | Nested file substitution still has parsing and temporary path lifetime differences. |
| V, X, Y, Z | Loadable modules, line editing and completion require facilities beyond non-interactive scripts. |
