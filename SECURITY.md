# Security

## Reporting a vulnerability

Please report security problems privately, not in a public issue:

1. Use GitHub's private vulnerability reporting on
   [dialectsh/dialectsh](https://github.com/dialectsh/dialectsh/security/advisories/new) ("Report a
   vulnerability" on the Security tab).
2. If you cannot use that, send an email to jan@kotek.net.

Replies are best effort: dialectsh is a one-person project.

Include the dialectsh version (`dialectsh --version`), whether it is a development or a release build, the Linux
distribution, and the smallest script or command that shows the problem. 0.1 is an experimental release, and
fixes go into the next release.

## The security model of 0.1

dialectsh 0.1 makes **no security claims**. It is not a sandbox, and it is not meant to run code you do not trust.

> **dialectsh applies no OS-level confinement: no seccomp, Landlock, namespaces or privilege drop. A policy is
> enforced only by dialectsh's own code inside the process it is meant to restrict.**

- **The in-process work shares one address space.** Subshells, pipeline stages and most bundled utilities are
  threads in one process. A bug in the runtime, in a bundled library (SQLite, PCRE2, zlib, zstd, curl, mbedTLS) or in a
  bundled utility can do anything the process can do.
- **Policy hooks are not a boundary.** A policy file (`DSH_POLICY`) can log or refuse the commands and file opens
  that reach dialectsh's hooks, and replace a shell command's argv. dialectsh's own child processes inherit the
  policy; what an external program does inside itself is outside the hooks, which see only its start. The hooks are for audit logs, dry runs and cooperative control of well-behaved scripts. See
  [Hooks and policy](docs/architecture.md#hooks-and-policy).
- **A policy fails closed.** Under any policy, an audit-only one included, a call that a bundled utility does not
  support is refused rather than handed to the host's program of that name, which would run outside the hooks. A
  policy opts in to the host's program with `R.hostfallback = true`; the hook then sees it as an external command.
  Even then, bundled `ln`, `link` and `cp -l` (and `cp -al`) refuse hard links and bundled `mkfifo` refuses FIFO creation.
  See [Hooks and policy](docs/architecture.md#hooks-and-policy).
- **The untrusted levels are not for hostile code.** `--untrusted` runs dialectsh script with a reduced language
  (level 2) or, at level 3, in a separate Lua state, with limits on threads and library file writes, and on memory (at level 2 the script's own Lua state is not capped; level 3 caps it at a fixed 256 MiB, apart from `R.limits.memory`).
  The write budget (`R.limits.write`) counts only library writes (File API, codecs and SQLite). Commands in
  `run { }` and their redirections are outside that budget; use `ulimit -f` or another OS limit for command writes.
  At both levels `.capture()` is refused, because the files it writes would grow outside the limits: read the output with `for (line in run { … })` or wait for it with `.result()`.
  These modes are experimental aids for cooperative scripts and are not built to withstand a hostile one. See the same section of [the architecture page](docs/architecture.md#hooks-and-policy).
- **For code you do not trust**, put the whole dialectsh process under an operating-system mechanism: a container,
  a separate user, seccomp or Landlock.

## What to report

These are worth a private report even though 0.1 is not a sandbox:

- a value from a dialectsh script that is run as command text, or any other way a value inside a block (`run { }`,
  `sh { }`, `sql { }`, `jq { }`, …) changes the block's code instead of being one argument or parameter;
- a policy hook that is skipped for a command or file open that goes through dialectsh's own hooks (a nested
  `sh -c`, `env`, `xargs`, `find -exec`, a make or ninja recipe);
- a limit of an untrusted level that a script escapes without crashing the process, other than the gaps listed
  under Known issues in [CHANGELOG.md](CHANGELOG.md);
- memory corruption reachable from a script, an input file or network data (the bundled HTTP client, the file
  parsers);
- a problem in the build or the release that would let a third party change what is built.

Ordinary crashes, wrong output and missing features are bugs, not vulnerabilities: please file them as issues.
