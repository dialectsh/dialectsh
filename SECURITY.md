# Security

dialectsh 0.1 is an experimental prototype. It makes **no security claims** and is not a sandbox. To run code you do
not trust, put the whole process in a container, a virtual machine or bubblewrap, or run it as a separate user.

Policy hooks (`DSH_POLICY`) log and refuse commands that dialectsh itself starts, files it opens and HTTP requests it
makes. They catch mistakes; they do not contain code that tries to get around them. They do not see what an external
program does, and they are not a dry run: a redirection has already opened its file.

`--untrusted`, which a policy without `R.cooperative = true` also turns on, is a restricted mode for scripts you
trust: a reduced dialectsh script language, no Lua or Python, and some refused operations and limits in every
language. It still runs any external program.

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
