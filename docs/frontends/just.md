# just

**Status: experimental.** `dialectsh-just` runs justfiles written in a subset of just 1.59.

```console
$ dialectsh-just [options] [recipe [args]]
$ cat justfile
default: greet

name := "world"

greet who=name:
    @echo "hello, {{who}}"
$ dialectsh-just greet ada
hello, ada
```

A link named `just` runs the same mode, and so does `dialectsh --dialect just`. Recipe lines use bare `sh` by default,
resolved through `PATH`. When the first match is the system sh or a link to dialectsh, dialectsh's sh runs
in-process. A non-system `sh` earlier on `PATH` runs externally.
An absolute interpreter path in `set shell` or a recipe shebang runs that
program directly, regardless of `PATH`.

## What works

- Assignments, `export` and overrides.
- Single- and double-quoted strings (with escapes in double quotes), single backticks, `{{…}}` interpolation, `+`,
  `/`, and `if … else` with `==` or `!=`.
- Recipe parameters (with defaults, variadic and exported), dependencies with arguments, the `@` and `-` prefixes,
  and shebang recipes.
- Aliases.
- The common attributes: `private`, `group`, `doc`, `confirm`, `no-cd`, `default`, `positional-arguments`, and the
  OS attributes.
- The main settings (`dotenv-load`, `export`, `positional-arguments`, `quiet`, `shell`, …) and `.env` files.
  `set dotenv-load` searches upward from the working directory, skipping directories named `.env`.
  If the first regular `.env` file cannot be opened or read, just exits with status 1.
  Both LF and CRLF end assignments. Line breaks inside quoted values keep their original bytes.
  `set windows-shell` is accepted and has no effect on Linux.
- Most built-in functions, including `uppercase`, `lowercase` and `capitalize`.
- The main options: `--list`, `--show`, `--summary`, `--evaluate`, `--dry-run`, `--set`, …
- just's error messages, with source excerpts.

## Measured

Measured against just 1.59.0, with the development build of 0.1.2, on an openSUSE Tumbleweed host:

- 883 feature cases, written by this project, each run under just and dialectsh-just: 879 are identical. The other
  4 are one justfile whose backtick reads an unset variable under `set -u` (see Known differences).
- 92 cases that use features outside the subset: all 92 are refused with a message.

The command, from the harness directory: `sh t/just/run.sh build features unsupported`. The harness is not in this
repository; it is in the compatibility repository, [dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests).

## Refused

```console
$ dialectsh-just -f imp.just
error: unsupported: import: just 1.59.0 has it, dialectsh-just does not; for a recipe of another file, use: dialectsh-just -f FILE -d . RECIPE
 ——▶ imp.just:1:1
  │
1 │ import "x.just"
  │ ^^^^^^
```

Also refused:

- `mod`, user-defined functions, `unexport`, `set lists`;
- indented strings and backticks (`'''`, `"""`, ` ``` `), f-strings and x-strings, list literals;
- `&&`, `||`, `!` and `++` in expressions, regex matches (`=~`, `!~`), `if` without `else`, `assert`;
- the attributes `script`, `extension`, `working-directory`, `parallel`, `metadata` and `arg`;
- word case conversions such as `kebabcase` and `snakecase`, and `which`/`require`;
- non-boolean settings other than `shell` and `windows-shell`;
- the options `--dump --fmt --choose --init --edit --variables --usage --timestamp --jobs --color`, among others.

## Known differences

A backtick that reads an unset variable under `set -u` shows the shell's message and exit status, which differ from just's: `parameter not set` and status 2 here, where the host's bash as `sh` says `unbound variable` and exits 127. Other known differences are listed under Known issues in the [changelog](../../CHANGELOG.md#known-issues).
