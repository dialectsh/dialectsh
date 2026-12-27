# Security

dialectsh 0.1 is an experimental prototype. It makes **no security claims** and is not a sandbox. To run code you do
not trust, put the whole process in a container, a virtual machine or bubblewrap, or run it as a separate user.

Policy hooks (`DSH_POLICY`) log and refuse commands that dialectsh itself starts, files it opens and HTTP requests it
makes. They catch mistakes; they do not contain code that tries to get around them. They do not see what an external
program does, and they are not a dry run: a redirection has already opened its file.

- The host's `bash` is such an outside program. In `dialectsh-bash` and `dialectsh-zsh` the command `bash` is
  dialectsh's own, but in `dialectsh-sh`, dialectsh script's `run { }`, Python's `subprocess`, nu, make, just and ninja
  it is the host's (under a policy `sh` is dialectsh's in all of them). By path, `/bin/bash` and `/bin/sh` are the
  host's everywhere, also in `dialectsh-bash`, and so is the interpreter of a just recipe that starts with `#!`. Use a
  rule on `cmd == "external"`.
- Between the question about a `#!` script of an outside interpreter and its start, another process can exchange the
  file. `R.strictinterp = true` in the policy refuses such scripts.
- An external program runs as the same user and can look into the dialectsh process through `/proc/PID/fd`. It can read
  the text of the policy, so put no secrets there, and where the host refuses `unshare` it can change the count behind
  `R.limits.strands`.
- Python's sockets are refused under a policy, `http:` requests included.

`--untrusted`, which a policy without `R.cooperative = true` also turns on, is a restricted mode for scripts you
trust: a reduced dialectsh script language, no Lua or Python, and some refused operations and limits in every
language. It still runs any external program.

Extract archives into a new directory that only you can write to. `cpio`, `unzip` and Python's `zipfile` and `tarfile`
do not protect against another user or process that changes the directory at the same time: it can lead them to write
outside. `tar -x` does; see
[Extracting into a directory that others can change](docs/behaviour.md#extracting-into-a-directory-that-others-can-change).

Gaps in either are ordinary bugs: please open a public issue. See
[Hooks and policy](docs/architecture.md#hooks-and-policy) for what both do.

## Reporting a vulnerability

Please report these privately, through GitHub's
["Report a vulnerability"](https://github.com/dialectsh/dialectsh/security/advisories/new) or to jan@kotek.net:

- a script value that is run as code: a value in `run { }`, `sh { }`, `sql { }` or `jq { }` that becomes more than
  one argument or parameter;
- memory corruption caused by an input file or network data;
- a way for a third party to change what is built or released.

Include the version (`dialectsh --version`), whether it is a development or a release build, and the smallest script
or command that shows the problem.

One person maintains this. Replies are best effort, and fixes go into the next release.
