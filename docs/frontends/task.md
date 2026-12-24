# task

**Status: experimental.** `dialectsh-task` runs Taskfiles (`Taskfile.yml`, version 3) written in a subset of
go-task 3.

```console
$ dialectsh-task [options] [task...] [VAR=value] [-- args]
$ cat Taskfile.yml
version: '3'
vars:
  NAME: world
tasks:
  default:
    deps: [greet]
    cmds:
      - echo "done"
  greet:
    cmds:
      - echo "hello, {{.NAME}}"
$ dialectsh-task
task: [greet] echo "hello, world"
hello, world
task: [default] echo "done"
done
```

A link named `task` runs the same mode, and so does `dialectsh --dialect task`. Recipes, `sh:` variables,
`status:` checks and preconditions run through dialectsh's in-process bash with `set -e` set first.
The interpreter is independent of `PATH`.
Exec hooks see commands inside the recipe, including shell builtins.

## What works

- Tasks with `cmds`, `deps`, `desc`, `summary`, `aliases`, `internal`, `label`, `dir`, `silent`, `ignore_error`,
  `platforms`, `run`, `requires` and `prefix`.
  A task creates its missing `dir` and parents before evaluating a local `sh:` variable there or
  running its first precondition. Otherwise it creates them after the up-to-date check if the task
  will run. This also applies with `--dry` and to a directory inherited from an include.
  The in-process shell needs a real working directory,
  so a failed check can leave the directory in place. `--status` alone creates no task directory.
- Global and task `vars` and `env`, including `sh:` variables, plus `vars` on includes and task calls.
  Strings nested in lists and `map:` variable definitions are templates, rendered for each call's scope.
- `dotenv` and `includes`.
- Wildcard task names and the special variables.
- Go templates with the common functions.
- Up-to-date checks by `status:`, or by `sources:` and `generates:` with a checksum or a timestamp.
  The rendered `label` names the saved state. It defaults to the task name when absent or rendered empty.
  Use distinct labels such as `build-{{.MODE}}` for variants that share sources and generate separate outputs.
  A pattern ending in `**`, such as `src/**`, includes files directly in that directory and in its subdirectories.
  Source and generated-file wildcards match leading dots in file and directory names, excluding `.` and `..`.
  Source wildcards omit Task's saved-state directory (`.task` or `--temp-dir`); explicit paths there still count.
- `defer:`, `for:` loops and `timeout:` on a command or a dependency.
  For a map, `for: {var: APPS}` binds `KEY` to each key and `ITEM` to its value.
  An `as:` name replaces `ITEM`. These bindings also apply in `--summary`, which lists
  scalar commands including unquoted `false` and numbers.
- Boolean fields accept YAML spellings such as `silent: no` and `ignore_error: yes`. The architecture
  `386` can appear unquoted in a `platforms:` list.
- go-task's exit codes and common task failure messages.

Background jobs started with `&` can run alongside later commands in the same task. When the command
list ends, even on success, dialectsh stops any remaining jobs before running deferred commands.
Each precondition, status check and deferred shell command stops its own remaining jobs before
the next step. A template error in a deferred command or deferred child task is reported after
the remaining defers run in reverse order. A timeout or cancellation retains its original status and cleanup deadline.
On timeout or cancellation, dialectsh sends TERM to the recipe shell and its jobs, including nested
jobs that remain in the recipe's process groups after their parent exits. It allows up to two seconds
for traps, sends KILL to any survivors and waits for the groups to empty. A descendant that leaves
those groups by starting a new session can keep running without delaying cleanup. Deferred commands then
share a five-second cleanup deadline across the task and its callers. An expired caller timeout
doesn't skip a child's cleanup. A timeout first reached during a defer also starts this cleanup
period for the remaining defers. If a deferred child reaches its own shorter timeout, remaining
defers continue within the existing cleanup deadline. A timeout still exits with status 208.

## Variables and the recipe environment

Task-local `sh:` variables run in the task's literal `dir`, relative to the task's base directory.
During `--status`, if the directory is missing, local `sh:` commands in both `vars` and `env` run
in the task's base directory. If the include base is also missing, they run in `ROOT_DIR`.
The timestamp and checksum checks still use the declared directory.
When `dir` is a template, local `vars` run in the base directory before expansion. The task
creates that base as needed, even on `--dry`. Local `env` runs after expansion.

Global `env` supplies template values before global `vars` and command-line assignments are applied.
For each task call, dialectsh renders the exported `env` values again with that call's variables in scope.
This second pass skips global entries overridden by the task, including their `sh:` commands.
For example, with `vars: {MODE: release}` and `env: {BUILD_MODE: '{{.MODE}}'}`, the recipe sees
`$BUILD_MODE` as `release`. A template reading `{{.BUILD_MODE}}` sees the earlier value, which is empty
if `MODE` was unset in the inherited environment.

Call variables override included Taskfile defaults. The task's own `vars` take precedence over call
variables. For recipe exports, the inherited environment wins, followed by task `env`, task `dotenv`,
global `env` and global `dotenv`. The first file in a `dotenv` list that defines a name wins.
In unquoted and double-quoted dotenv values, `$TAG` and `${TAG}` refer to earlier assignments
in the same file. Names use uppercase letters, digits and underscores. An unset name expands
to an empty string. Single quotes and a backslash before the dollar sign keep references literal.

## Measured

14 case directories with 193 checks, written by this project, each run under go-task v3.55.0 (the official Linux
amd64 release) and dialectsh-task. stdout, stderr, the exit status and the files left behind are compared; a few
checks compare sorted output or the status only, where go-task runs dependencies at the same time. All 193 are
identical, measured with the 0.1.2 release build against the recorded results of go-task.

The command, from the harness directory: `TASK_REF=/path/to/task sh t/task/diff.sh -v`. The harness is not in this
repository; it is in the compatibility repository, [dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests).

## Refused

Before any recipe or `sh:` variable runs, dialectsh checks the root Taskfile and its includes.
`tasks`, `env` and `vars` must be mappings (except `requires.vars`, a list). Fields such as `cmds`, `deps`,
`sources`, `generates` and `preconditions` must be lists. A command mapping needs `cmd`, `task` or
`defer`. A mapping missing all three is a schema error even if it contains an unknown key, as in
`- echo version: 1`. A wrong shape names the offending key and exits with status 102.
An explicit YAML null cannot stand in for a list or mapping (`cmds: null`, `deps: null`, `env: null`,
`vars: null`, `sources: null`, `tasks: null` and the like): go-task 3.55.0 reads these as empty, dialectsh is stricter and
exits with status 102. A task written as `a: null` and a null `for:` behave as in go-task: the task has no commands, and
a command with `for: null` runs once. The only key accepted under
`requires` is `vars`. Each entry is a variable name or a mapping with just `name`.
Dependency mappings accept `task`, `vars`, `silent` and `timeout`; precondition mappings accept `sh` and `msg`.
Loop mappings accept `var`, `split` and `as` (`matrix` is unsupported). Source and generated-file mappings
accept only `exclude`. A variable defined with `map:` must contain a mapping, including an empty one.
Unknown keys such as `var`, `silnt`, `message` or `enums`, `requires: enum` and `for:` in dependencies exit with
status 1 before variable evaluation.

```console
$ dialectsh-task -t Tw.yml w
task: unsupported: watch: (task w): go-task has it, dialectsh-task does not; in a task with sources:, use: while sleep 1; do dialectsh-task NAME; done
```

Also refused:

- remote Taskfiles, and templates in an include's `taskfile` or `dir`;
- `prompt:` without `--yes` or `--dry`;
- `output:` other than `interleaved`;
- `for: matrix`, `for:` in deps, `requires: enum`;
- `--json`, `--init`, `--global`, `--interactive`, `--completion`;
- unknown keys.

## Known differences

- Deps and `-p` tasks run one after another, in order. go-task runs them at the same time, so the output order may
  differ.
- The checksum format is dialectsh's own. `.task/checksum` files written by go-task are not recognised, so the
  first run after switching runs the task again.
- The shell is dialectsh's bash, not go-task's built-in shell, so `$0`, `BASH_VERSION` and some error wordings
  differ.
- Template values are strings, lists and maps. A function given a value of the wrong type may convert it where Go
  would fail.
