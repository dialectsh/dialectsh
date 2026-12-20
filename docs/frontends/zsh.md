# zsh

**Status: experimental, early.** `dialectsh-zsh` runs non-interactive zsh scripts, plus the non-interactive parts of
zsh dotfiles and plugins. It is not an interactive zsh, and most of zsh's own tests still fail (see Measured).
`dialectsh --install-links DIR` leaves the `zsh` name out; to have it, name it: `dialectsh --install-links DIR zsh`.

```console
$ dialectsh-zsh script.zsh args
$ dialectsh-zsh -c 'files=(a.txt b.log c.txt); print -l ${(o)files:#*.log}'
a.txt
c.txt
$ dialectsh-zsh --version | head -n 1
dialectsh 0.1.1 (zsh 5.9 compatible script mode, non-interactive)
```

A link named `zsh` runs the same mode.

## What works

zsh's script language:

- arrays and associative arrays, including `[[ -v items[(i)name] ]]` to test for a matching element
  and `${keys:^values}` to interleave two arrays;
- parameter flags (`(o)`, `(k)`, `(kv)`, `(U)`, `(s:…:)`, `(j:…:)`, …) and modifiers (`:t`, `:r`, …);
- `for k v in …` and the short forms of `for`, `if` and `while`;
- globbing with qualifiers, including `*.log(P:--file:)` to insert an argument before each matching path;
- the glob flags `(#i)`, `(#b)` (`$match`), `(#m)` (`$MATCH`), `(#s)` and `(#e)` in patterns: `[[ ]]`, `case`,
  `${x#…}`, `${x/…/…}` (the replacement sees each match);
- `print`, `typeset`, `autoload`, `functions -c`, and `emulate sh` and `emulate ksh`;
- the defaults of `zsh -f`.

## Measured

Both measured on 2026-12-11 against zsh 5.9 (Debian 5.9-8+b25), with the 0.1 release build, in a Debian 13.8
container:

- **Differential cases written by this project:** 77 cases, each run as `zsh -f` and as dialectsh-zsh. 76 are
  identical in stdout and exit status; one (`brace_glued`, a brace expansion glued to other text) differs. stderr
  is also identical in 72 of the 77.
- **zsh's own test files** (`Test/*.ztst` from zsh 5.9, 2,110 tests), run one test at a time through an adapter
  that runs each file's `%prep` first. Compared with zsh: 913 tests (43.3%) give identical stdout and status, 424
  are refused with a "not supported in zsh script mode" message, and 773 give a different result (one of them a
  timeout). Scored against the expected results in the test files, zsh passes 1,471 under this adapter and
  dialectsh-zsh 749.

The 773 different results have not been sorted by cause. The upstream files include interactive, module and
order-dependent tests that the adapter cannot run as zsh's own runner does, and a test that both shells fail
the same way counts as identical. So these are agreement scores under the adapter, not a bound on zsh
compatibility, and it is not known how many of the differences come from the adapter.

The commands, from the harness directory: `ZSH_REF=/usr/bin/zsh ZSH_DSH=dialectsh-zsh sh t/zsh/diff.sh -v` for
the cases, and `ZTST_DIR=zsh-5.9/Test ZSH_REF=/usr/bin/zsh ZSH_DSH=dialectsh-zsh python3 -u -I t/zsh/ztst.py` for
the expected-result scores; the identical, refused and different counts come from a variant of that adapter that
also compares each test's output with zsh's. The harnesses are not in this repository; they are in
the compatibility repository, [dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests).

## Refused

Direct use of the commands and features listed here is refused: the script stops with status 1 and runs nothing
after it. The message has the form
`NAME:LINE: WHAT: not supported in zsh script mode (WAY OUT)`:

```console
$ dialectsh-zsh -c 'bindkey -e'
zsh:1: bindkey: not supported in zsh script mode (dialectsh runs zsh scripts, not interactive zsh: put interactive setup under if [[ -o interactive ]]; then ... fi)
```

- Interactive zsh: `-i`, `-m`, zle, `bindkey`, `vared`, completion (`compinit`, `compdef`, …), `zstyle`, prompts
  (`print -P`, `(%)`), history (`fc`, `history`), `sched`, `add-zsh-hook`.
- Module commands such as `zpty`, `zsocket`, `ztcp`, `zselect` and `zcurses`, and the builtins `zcompile`, `zformat`,
  `zcalc`, `zargs` and `zmv`.
- Glob flags other than `(#i)`, `(#b)`, `(#m)`, `(#s)`, `(#e)` and their off forms, the last four in filename
  generation, the `:x` and `:c` modifiers, `typeset -T/-L/-R/-Z`, global and suffix
  aliases, `noglob` reached through an expansion, `emulate csh`, and options that change how a script behaves and are not implemented
  (`ksh_glob`, `rc_expand_param`, …).

Loading an unsupported module with `zmodload` prints a diagnostic and returns status 1. This failure can be
tested, and execution can continue: `zmodload zsh/zpty; print after` prints `after` and ends with status 0.
Calling `zpty` directly stops the script with status 1.

zsh's function library (`colors`, `zargs`, `zmv`, …) is not shipped.

## Known differences

Unsupported behaviour outside the refusal list may fail differently or give a different result.
The project cases include a known difference in `brace_glued`, a brace expansion glued to other text.

When reading the upstream results, several groups of failures have common causes.

- Each test starts fresh. A parameter or file set by an earlier test can be missing even after the
  file's setup code runs. Some tests also expect a zsh source tree with a built shell in `Src/zsh`.
- The glob tests create files with a single redirection to several brace-expanded paths. This can
  fail with an ambiguous redirect before the qualifier being tested runs.
- Parameter expansion still lacks some pattern search and match-position flags, and reverse
  subscripts on strings do not implement general substring searches.
- Function listings, autoload search options and POSIX trap mode differ from zsh. A function
  that runs successfully can still print differently when listed.
- Interactive editing, completion and loadable modules depend on facilities outside script mode.
