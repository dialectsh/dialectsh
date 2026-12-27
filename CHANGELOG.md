# Changelog

## Versions and tags

Releases are tagged `vMAJOR.MINOR.PATCH`; the first one is `v0.1.0`. `dialectsh --version` prints the whole version
(`dialectsh 0.1.4`; 0.1.0 itself printed the short form, `dialectsh 0.1`).

Before 1.0 there is no compatibility promise between minor versions: 0.2 will change names, interfaces and the
script language. In this repository 0.2 will land as a new commit on top of 0.1. History is never rewritten and
never force-pushed, so the `v0.1.0` tag and every commit under it stay as they are, and existing clones can pull.

## Unreleased

- **Python: a program that signals its parent as soon as it starts** (`kill -USR1 $PPID` in a script that `subprocess`
  started) could be ended by that signal itself, though the parent has a handler for it: one in 1,000 starts on a busy
  machine, in containers that refuse `unshare`. An older fault, seen far more often in 0.1.6; shell scripts with a trap
  were not affected.
- Tests: `launch.sh` no longer needs an `env` that ends by the signal of its command (Ubuntu 26.04's does not), and a
  suite has 900 seconds instead of 300.

## 0.1.6 - 2026-12-27

Fixes from our own reviews of 0.1.5. The ones that matter most:

- **Lost files:** rare calls of `mv`, `cp`, `ln` and `install` with backups, `ln -sf` on a link's own target, archives that
  replace files, and some calls in Python.
- **Signals:** a script with a trap now tells a signal for its process group (Ctrl-C, `timeout`, a service manager) from one
  for the script alone, as bash does: the first ends the running utility, the second lets it finish. While such a script
  runs utilities there is a small helper process with the name `signal-witness`. In a container whose first process is no
  init, use `docker run --init`.
- **Failed `exec` and launches** leave nothing behind and give the right status.

All changes:

Lost files and wrong data:

- **Lost file: a backup over the source.** `mv -b a~ a` moved `a` over `a~` and then back: the content of `a~` was gone,
  with status 0. The same with `-S`, in a target directory, with `cp -b`, `cp -lb`, `cp -sb`, `install -b` and
  `ln -b`. These are refused now, as by GNU (whose `ln -b a~ a` still loses the file).
- **Lost file: `ln -sf l f`** with `l` a link to `f` replaced `f` by a link to itself. It is refused now, as by GNU; `ln -fL l f`,
  which left a stray link beside `f`, too.
- **Lost file: a numbered backup in a directory that may not be listed** (`mv --backup=numbered` and `cp`, `ln`, `install`)
  took the place of `NAME.~1~`. It takes the next free number now.
- **Lost files: numbered backups made at the same time.** Several `mv --backup=numbered` (`cp`, `ln`, `install`) onto one
  name chose the same number, and all but two of the files were gone, status 0. Each gets a number of its own now. Under
  a policy, `cp` does not have that guarantee. A number too large to count further is refused.
- **`mv` of a tree to another file system removed a part of the source** when one of its directories could not be read. It
  removes nothing then. An empty directory that may be read but not searched stayed, without a word; it is moved now.
- **Lost file: `mv` to another file system** onto a FIFO or device wrote into it and removed the source, or waited for a
  reader for ever. The copy is now made beside the target and takes its place in one step, also for a link or a read-only
  file, where `mv` failed. When the target cannot be replaced, the source stays.
- **`tar -x --recursive-unlink` could delete files outside the target directory** (in 0.1.5, the first version in which
  the option does something): where a symbolic link stood in a directory without write permission, a directory member of
  the same name emptied the directory the link leads to. Two archives, one after the other, were enough. With
  `--same-owner` the group of that directory was changed, status 0. Without either the member was left out without a word;
  it is an error now.
- **Lost data, and a security fix: Python's `truncate()`.** It read the part to keep, emptied the file and wrote the part
  back. A full disk, `ulimit -f` or a signal in between lost the rest; more than 16 MiB to keep was refused. And a
  descriptor opened for reading only (`os.fdopen(os.open(path, os.O_RDONLY), "wb")`) emptied, cut or extended the file, also
  one that a policy keeps from being written. The file now changes its size in place, through its own descriptor; a
  read-only one gets `OSError` 22, as in CPython. `os.ftruncate` is new, and `os.truncate` takes a descriptor.
- **Lost data: Python's `dbm.dumb`** emptied both of its files at each `sync()` and `close()` before it wrote them again.
  Now changed values go to free places in `.dat`, and a new `.dir` is written beside the old one and renamed over it. A
  write that fails, or a program that is killed meanwhile, leaves the last state that was written. Only in a directory
  where the program may not make files is `.dir` still written in place, and a kill at that moment can damage it. Of two
  that write one database, the last wins, as before; a lock keeps them apart, but not from CPython or older versions.
  `.bak` is the index before, as in CPython. Saving now waits for the disk, so a program that writes very many small
  databases is slower: 10,000 took 29 seconds instead of 1.9.
- **`tar -x --recursive-unlink` emptied directories that it could not remove** (0.1.5 too), and volumes mounted in them.
  When the directory cannot go or something is mounted below it, nothing in it is deleted; else it stops at the first
  entry that cannot go, as GNU tar does.
- **`tar -x` could write outside while another process swapped a directory with a link.** It now holds the directory each
  member goes to. `cpio`, `unzip` and Python do not:
  [Extracting into a directory that others can change](docs/behaviour.md#extracting-into-a-directory-that-others-can-change).
- **`tar -x --overwrite` could write into a file outside** (0.1.5 too) when another process that may link to that file put
  a hard link to it in the place of the one just removed.
- **Lost file: `File("l").moveTo("a", overwrite = true)`** with `l` a link to `a` replaced `a` by a link to itself. It is an
  error now, as is a move onto another name (a hard link) of the same file, which did nothing.
- **Missing files without a word:** `cp -r`, `chmod -R`, `du`, `find`, `rm -r` and others took a directory whose listing
  failed (a broken disk, a network file system) for an empty or complete one, with status 0. They tell it now and fail;
  `find -depth` and `du` still name the directory, and `ls -R` has status 1 for one below its operand, as GNU.
- **`cpio -i` and `-p` lost files of a tree with many hard links** ("Too many open files"): one descriptor stayed open for
  every file whose data or other names were still to come, which for empty files, or names not in the archive, was to the end.
- **`cpio -o` wrote files as one another's hard links** where their inode numbers differ only above 32 bits (large XFS and
  network file systems): all got the content of the first. `--renumber-inodes` keeps hard links.
- **A link, FIFO or device that cannot be made no longer costs the file that is there** (`tar -x`, `cpio -iu`): a link with
  a target that is too long, say. The new one is made under another name first.
- **`tar -x` keeps the file that is there when a hard link's target is a directory**; it was removed for a link that
  cannot be made. With `-k`, a hard link that is not made because a file is there is an error, as with GNU tar.
- **`xzcat` and `tar -J` never compared a SHA-256 check** (`xz --check=sha256`): a damaged file gave wrong data without a
  word, status 0. It is now an error. A check of a type nobody knows gives a message and status 2, and so does `tar`; zero
  bytes between or after streams that are not a multiple of four are damage. All as `xz -dc` has it.
- **`tar` gave members wrong names, with status 0,** where a PAX header for all members sets the path, or a second header
  replaces the first: for an archive from a pipe, for a compressed one of more than 1 MiB, and with options such as
  `--exclude` or `--numeric-owner`. Whatever the archive comes from, and with every option, the names, link targets,
  sizes and times are now those of GNU tar, also for `-r` and `-u`. As before, a single block of zeros between members
  does not end the archive (GNU tar stops there), a header with an unknown magic is an error (GNU tar takes it), and an
  owner that only a PAX header has is not used.
- `tar` refuses sizes above 2^62 in a header, and tells sizes, times and record lengths that are no numbers, with status 2.
- **`tar -x` wrote files that the listing does not show, or left files out, with status 0,** after a sparse member that has
  more data than its map says: the rest was read as members. It is passed over now, as by GNU tar.
- **`tar` gave a member the name meant for something else:** a PAX record or long name before a volume label or an old
  list of long names (type `V` or `N`) went to the next file when extracting, and a PAX record `RHT.path` or `RHT.size`
  counted as `path` or `size` (only `RHT.security.selinux` has that prefix). Labels and lists are always listed, as empty
  files. `tar -t` showed a file that Solaris stored with an access control list by the short name in its header, and `-r`
  could refuse such an archive.
- **A long name or link target of more than 1 MiB** was dropped, and the member got the cut name in its header, with status
  0. It is an error now, status 2. So is a member without a name, which `tar -x` left out without a word.
- **Lost files: `tar -r --remove-files` to an archive whose PAX header gives all members one name** stored each file under
  that name and removed it. `-r` and `-u` refuse such an archive now, also one with a link target for all members. GNU tar
  does as we did.
- **`tar` left out the directories of a GNU incremental archive** (type `D`, `tar -g`) from a pipe, with `-z`, `-j`, `-J`
  and `--zstd`: empty ones were missing, private ones got mode 0755. Files that the archive does not name are not deleted.
- **A member of a type `tar` does not know was left out without a word.** It is a regular file now, with GNU tar's message.
- **`xargs -n1 env CMD` lost work:** started as the only command of `-c`, by `exec` or after `ulimit`, and in Docker in
  every pipeline and `$( )`, it ran `CMD` for the first line only, with status 0. `env`, `nohup` and `stdbuf` replaced
  the `xargs` or `time` that had started them, not themselves. `time` also tells its times when a signal ended the
  command.
- **`exec` of a utility that starts commands:** `exec xargs -n1 CMD` ran `CMD` for the first line only and ended with
  status 0, `exec time -p CMD` told no times, and `exec sdiff -o` ended with its editor. The first command the utility
  started replaced it. The shell now becomes the utility, as in bash, and `nice` and `stdbuf` become their command.
- **The output of a trap in the file of a command:** when a signal came during `grep x f >out`, the text of its trap went
  into `out`; also with `sed`, `env`, `xargs`, `time`, `command` and `( ... ) >out`. The trap now runs after the command, as in
  bash. So does that of a signal the command itself sends (`kill -USR1 $$ >out`). A signal that a script with a trap sends
  itself, or gets alone, no longer cuts short what `jq`, `diff`, `fold` and others read from a pipe, nor `x=$(<fifo)`.
- **Lost output under a low descriptor limit:** when `ulimit -n` was 512 or less as the shell started, `exec 128>>file`
  inside a redirected `{ }`, function or loop, or in a word of its redirections, could take the number under which the
  shell kept its own standard output (half the limit, or one of the next few). What the script wrote afterwards went into
  that file, with status 0. The shell's copy now moves to another number; when none is free, the redirection is refused
  with "Too many open files". The same holds for the input before the last stage under `lastpipe`, for `${ command; }` and
  for a script that `dialectsh-bash` reads from a pipe. The start of an `&` job could close a file that the script had
  open under such a number. With a limit of exactly 64, `exec 3< <(command)` works, as in bash.
- **Lost data: a cut result taken for a whole one.** `sort < <(producer) >out && mv out final`, `producer | jq . >out` and
  the like, when a signal for the group (Ctrl-C, `timeout`, `kill -- -PGID`, a service manager) ended the producer: the
  utility took that for the end of its input, ended with status 0, and `mv` put the cut file in place, with a trap on TERM,
  HUP or INT, and after INT without one too. The utility now has the status 128 + the signal's number, as in bash.
- **Half a script was run:** when reading a script from standard input failed (a broken disk or connection), the shells ran what had
  come, with a last command that could be cut in the middle (`rm -r /srv/old/tmp` as `rm -r /srv/old`). They
  say "script file read error" now and end with 128, as bash; so do the Nu, Python and dialectsh script frontends.
- **A list cut short was taken for the whole:** when reading failed, `zip -@`, `rg -f -`, `rg -C1 TEXT -` and `diff -X FILE`
  used the names, patterns or text they had, `file` called its input empty, all without a word. They tell it
  and fail now. After such an error `jq` still prints the values that are whole (it left some out), and neither `jq` nor
  `numfmt` a number or line that was cut.
- **Python: `shutil.copytree` stopped at the first file it could not copy.** It now copies the others and raises one `Error`
  with all failures, as CPython; so does `shutil.move` of a directory to another file system.

Copying files, backups and attributes:

- **Backups of `cp`, `mv`, `ln` and `install`:** a call that fails leaves an older backup as it was (GNU's loses it in
  `cp -b` and `ln -b`). A suffix that ends in `/` and `-b` with `-n` are refused, as by GNU. `ln -b FILE DIR` no longer
  moves a directory `DIR/FILE` aside. `cp -b` onto a link moves the link aside; it wrote through it. `cp -b` where the
  file and its backup are one file (hard links) changed both. `--backup=numbered` takes several files of the same name,
  and `mv -b` and `cp -rb` put a directory in the place of a file or directory. An older backup that cannot be removed in
  the end is named. `-t` with `-T` is refused, as by GNU: `mv -b -T -t DIR FILE` moved `DIR` aside.
- `mv DIR/` to another file system made separate files of the hard links in it and named wrong paths in its messages.
  `-a` after `-H` or `-L` copies the links themselves, as GNU cp. `ln -f` and `ln -b` replace nothing where they cannot
  look at the target.
- `cp -P FIFO FILE` put a FIFO in the place of `FILE` instead of reading it, `cp -sf` and `cp -lf` of a link that leads
  nowhere replaced the target, and `ln -f FILE/ DIR` linked `FILE`. `cp -rL` or `-rH` of a FIFO, socket or device does not
  replace a file, and `cp -rl` follows links, both as GNU cp.
- **Attributes that got lost silently:** `sed -i` and `dos2unix` dropped the file's ACL and its SELinux label, and as the
  group bits of a mode are the ACL's mask, the file's group could then read or write it. `cp -a` left the SELinux label
  out, and Python's `shutil.copystat`, `copy2`, `copytree` and `move` all extended attributes and ACLs.
- **An ACL that a copy cannot have:** `cp -p` and `cp -a` to a file system without ACLs said nothing and gave the file's
  group the rights of the ACL's mask. As in coreutils it is told now, with status 1 (`mv` tells it and goes on), and the
  copy has no rights for the group. The same for a mode that the file system refuses to set. `shutil.copy2` and
  `copystat` leave these rights out too, without a message.
- An ACL is copied, or told as lost, also when the list of a file's attributes cannot be read. `cp -a` and
  `cp --preserve=xattr` copy the `user.*` attributes of a file or directory that its owner may not write; so does
  `shutil.copy2` when it has an ACL too.
- A new file that `cp -p`, `cp -a` or `mv` between file systems makes is private until it has its content, owner and ACL;
  for a moment it had the rights of the finished file. (A file that is there already keeps its rights while
  `cp` writes it, as with coreutils; `mv` replaces it.) `cp --parents` copies the ACLs of the directories,
  `cp -a` and `cp -p` those of FIFOs and devices.
- As root, `cp -a` and `mv` kept no file capability when the copy got another owner.
- **Replacing a file in a container on an SELinux host:** `writeText`, `writeLines`, `writeBytes`, `useWriter` and
  `copyTo(overwrite = true)` of dialectsh script failed for a file that was there, with "cannot copy the extended
  attribute security.selinux", on every file system mounted with `context=`: the root and `/dev/shm` of every container
  there. The label belongs to the mount, so nothing is lost and the write works. An ACL, a capability, another attribute
  or another label that cannot be carried over is an error as before.
- `cp --preserve=all` failed on such a file system: the label is the mount's there. `cp --preserve=context` no longer
  fails when the copy has the same label already.
- Under a policy, `shutil.copystat` asks to read the source, as its attributes are read; refused, it copies the times and
  the mode, without the group's rights when the source has an ACL, and says nothing of the attributes.
- `grep -r` with a match has status 2 also when a file or directory could not be read, as GNU grep (it was 0).

Archives:

- **`cpio -i` without `-u`** replaces a file that is older than the one in the archive, as GNU cpio; it failed. A newer one
  stays, with a message and status 0 (it was 1).
- `cpio -i` tells when the owner of a file cannot be set (status 1) and leaves out its set-user-ID bit; the file is kept.
  It said nothing.
- `tar -x` replaces a symbolic link in the way of a member wherever it leads, and makes a hard link to a symbolic link that
  leads out of the directory. Both were refused. Nothing is written or linked outside: the directories a name goes
  through are checked as before.
- A mode, a time or an owner that `tar -x` or `cpio -i` cannot set is always told.
- `tar -x` tells a file that is continued from another volume (type `M`), status 2, as GNU tar; it left it out silently.
- `tar -xv` and `cpio -iv` into a pipe that is closed early (`| head`) set the modes and times of the directories they
  made, and `cpio -iuv` leaves no `.cpio-` files behind.
- `xzcat` tells a wrong first byte of the compressed data, which no check covers, as `xz` does.
- `tar -x` and `cpio -i` took seconds for one name with a thousand `./` in it.
- `tar -u` and PAX headers with very many records took time in the square of the files and of the header's size, and so did
  reading all members of a zip archive with Python's `zipfile`.
- `tar -x` and `tar -t` of a small compressed archive, or of a plain one that needs a repair first, ended with signal XFSZ
  under a file size limit (`ulimit -f`) that every file in the archive respects.
- `tar` refused archives with long names outside ASCII (150 letters or so of Cyrillic in the ustar format): "bad header".
- `tar -J` from a pipe, or of a large file, works without an `xz` on the machine.
- `tar --to-command` goes on when the command does not read all of a member; it ended with signal PIPE.
- An error while `tar` reads an archive is told with the archive's name and status 2, wherever it happens; it was 1 between
  two members. For a `.Z` or lzop archive from a pipe it names an option that it has (`-I gzip`, `-I lzop`).
- `tar --zstd` of a file of one to three bytes said nothing, with status 0.

Signals, `exec` and launches:

The three [known issues of 0.1.5](#known-issues-when-a-signal-ends-a-script) are fixed:

- TERM or HUP to the whole process group of a script: a `( )` or a stage of a pipeline no longer starts its next command,
  also when the shell has a trap on EXIT. The entry on a signal to the group, below, names what is left.
- A Ctrl-C typed while a command starts is no longer lost, but for some microseconds.

- INT that a program sends to the group (`kill -INT -- -PGID`; the original `ninja`): a `( )` or a stage of a pipeline does
  not go on with its next command. For that, INT sent to the pid of a `dialectsh-bash` or `dialectsh-zsh` script alone, which
  has no trap on it, also ends a command that runs inside the shell, and the script with it. In bash the script goes on.

Also:

- **Ctrl-C, `timeout` or a service manager and a script with a trap:** `join` and `numfmt` waiting for input could be ended
  by KILL only, and `jq`, `diff`, `fold` and others ended with an error about their input. Each utility now ends with
  status 128 + the signal's number and the trap runs, as in bash. For that a utility written in Lua runs in a thread of its
  own while such a trap is set, which takes about 0.1 ms more for each.
- **A signal to the group, or to the shell alone:** a script with a trap now tells one from the other, whoever sends it.
  One to the group (`kill -- -PGID`, `systemctl --user stop`) ends the utility with status 128 + its number and the trap
  runs. One to the shell alone (`kill PID`) waits for the utility, as in bash: **a TERM or INT to the pid alone no
  longer breaks off a utility that waits for input**, as it did in 0.1.5 for some of them; send it to the group for
  that. While a script with such a trap runs utilities, a `( )`, a pipeline or a `$( )`, a process with the name
  `signal-witness` is in its process group. It does nothing but receive the group's signals, and goes when no such
  command has run for a second (at most five), and with the shell. It is no child of the script: `wait`, `pgrep -P $$`
  and programs that count children do not find it, `pgrep -g` and `ps -e` do. It takes about 0.3 ms once and 0.01 to
  0.05 ms for each command, by the machine (release build). Without a trap there is none.
- **The same in a container:** where the script itself is the first process, `docker stop` signals the script alone, so its
  utility works to its end, and then the trap runs. There the process `signal-witness` is a child of the script after all:
  `wait`, `wait -n`, `jobs` and a trap on CHLD know nothing of it, but `pgrep -P $$` finds it. **Where the first process is
  another program that is no init** (`tail -f /dev/null`, as CI runners have it) there is none, as nobody would wait for its
  end, and every signal counts as the group's: one to the script's pid alone ends the utility with status 143, and the trap
  runs. `docker run --init` gives the full behaviour. A supervisor that takes the orphans of others and waits for its own
  children only (`PR_SET_CHILD_SUBREAPER`, some CI agents) keeps one zombie for each script with a trap.
- **`trap - TERM; kill -TERM 0` in a trap of a `( )`**, the usual way to pass a signal on, did not end the `( )`, which went
  on for ever: a signal for the script's own group now is one for each `( )` and each stage of a pipeline in it.
  A `( )` with a trap whose last program the group's signal ends no longer misses that trap on a loaded machine.
- A builtin is loaded before the files of its redirections are made: `trap 'echo done >final' EXIT` in a script that is
  killed at that moment left an empty `final` for up to 1 ms.
- **Ctrl-\ or `kill -QUIT -- -PGID` in `dialectsh-bash` and `dialectsh-zsh` without a trap on QUIT:** a utility took the end
  of its producer for the end of its input: `jq . < <(cat log; sleep 9) >out && mv out final` kept the cut file, and `tac f`
  did not end at all. The utility now ends with status 131 and the script goes on, as in bash. QUIT sent to the pid of the
  script alone does the same, while bash ignores that one. PIPE to the group with a trap on it now ends the utilities in
  `dialectsh-sh`, too.
- **A program that catches the group's signal and ends with a status of its own**, as the last command of a `( )`, a
  `$( )` or a pipeline's stage, keeps it: `x=$(python3 save.py)` has the status 0 of a program that saved its work, as in
  bash; also behind `env`, `nice`, `nohup`, `stdbuf`, `timeout`, `exec` and `sh -c`.
- **A signal just before the first utility of a script with a trap** has its trap run before that utility starts, not only
  after it: `trap 'exit' TERM` ends the script at once.
- Known limit, in `dialectsh-zsh` and with `shopt -s lastpipe`: in `producer | { ...; cat; }` with a trap, a signal to the
  group ends the first utility of the last stage with status 128 + its number, also when it starts only after the trap has
  run; bash and zsh run it. So a cut input is never taken for a whole one.
- **`dialectsh-zsh`, and bash with `lastpipe`: a script with a trap on EXIT went on for ever** when TERM, HUP or ALRM ended
  it in a pipeline whose last command runs inside the shell (`sleep 9 | cat`). It now ends.
- **HUP and then TERM to a script with traps on HUP and EXIT:** the trap that waits runs before the one on EXIT.
- **Signals during a launch:** a signal to the whole process group (`timeout`, Ctrl-C, a service manager) that the
  script traps could end the script with `cannot create strand: Broken pipe` when it came while a job, or in Docker a
  subshell, a pipeline or a `$( )`, was just starting. As in bash the job now died of the signal (status 128 + its
  number), the trap runs and the script goes on.
- **A signal that came at the end of a builtin in `dialectsh-bash`** could be lost: in `while :; do :; done` one in 30 or so,
  a trapped one as well as TERM for a script with a trap on EXIT, which then went on for ever.
- **A signal to the group of a job** (`kill -- -$!`, `timeout`, a service manager) could let the job run one more command:
  in `{ step1; step2; } &` the signal ended `step1`, and now and then `step2` ran before it reached the job's shell. The
  same in subshells, pipelines and `$( )` of the job. The job now ends there, as in bash. Known limits, as before: one
  that has set a trap of its own, or has such a one in it, may still run its next command while the shell's trap on EXIT
  runs. Less often than before, but still, these may too: a stage of many short commands or one that starts many `&` jobs,
  in `zsh` or with `lastpipe`, and any of them when the shell has the signal alone first and its group a moment later
  (`timeout`). In rare cases it may otherwise too. And when the signal ends the shell itself, a trap that a `( )` of it has
  set does not run, where bash runs it in the process that the `( )` is there; a job (`( ) &`) runs its trap.
- **The trap on EXIT of a recipe** (`make`, `ninja`, `just`) runs to its end when a signal ends the build: Ctrl-C at a
  terminal mostly cut it short, as `make` passed the signal on to a recipe that had it already. Where the build
  ends the recipe (`make` and `ninja`, and any of them after TERM or HUP) a trap that takes longer than 2 seconds is ended
  then; after a Ctrl-C under `just` it runs until it is over or until a second Ctrl-C. In Docker the trap is still often
  cut short, and now and then with another program as the recipe's shell.
- **Ctrl-C while a command starts:** on a very busy machine a Ctrl-C typed in the milliseconds in which a subshell, a
  pipeline or a `run { }` started a command could be lost for that command, and the script waited for it.
- **Ctrl-C could end an interactive `dialectsh-bash` or `dialectsh-sh`:** when it came just as a subshell or a pipeline at
  the prompt started a command (`while :; do make; done | cat`), between two lines, or while `PROMPT_COMMAND`, a prompt or
  a start-up file (`~/.bashrc`, `ENV`) ran, the shell itself ended with status 130. It now shows its prompt again; the
  rest of a start-up file is left out, as in bash. After a Ctrl-C in `$( )` the prompt could be without its output. Only
  in the first milliseconds, before the start-up file begins, does a Ctrl-C still end the shell, as it does bash.
- **After `trap - INT` a Ctrl-C ended `dialectsh-sh -i`** instead of the line it was typed for. And `dialectsh-bash -i`
  that reads its commands from a pipe goes on after an INT, as bash does; it ended. (`dialectsh-sh -i` with a pipe
  still ends.)
- **Ctrl-C in a loop that starts jobs:** in `while :; do CMD & wait; done` a Ctrl-C that came while a job was being
  started did nothing, nor did the shell's trap on INT run.
- A trap that is still waiting when the shell ends runs before the `EXIT` trap, not after it.
- A `CHLD` trap also runs for the jobs that end while such a utility runs in the foreground, and no longer for a job that
  ended before the trap was set.
- **`exec` and `ulimit`:** an `exec` that fails (`shopt -s execfail`, an interactive shell) no longer leaves the values
  of `ulimit` as limits of the shell itself. A program or utility whose limits cannot be set is not started; the failure
  was ignored.
- `exec` of a script whose interpreter does not exist no longer ends an interactive shell, or one with `execfail`.
- `SIGPIPE` from another process in the first milliseconds of a start ended dialectsh with a crash report.
- A command substitution whose output cannot be read ends with an error; it tried again for ever and used more and more
  memory. A command whose standard input or output cannot be put in place does not run; it could wait for ever.

In the languages, awk and sed:

- **bash, keys written `$'...'`:** `declare -A m=([$'a b']=1)` stored the key with two bytes 1 around it, so `${m[a b]}`
  found nothing. A byte 1 or 2 that is really in a key was lost in `(( ))`. Every byte from 1 to 255 now stays, in keys
  and values, through `eval "$(declare -p m)"` and in the subscripts of `(( ))`, `let` and `[[ -v ]]`.
- **bash, a quoted key inside an indexed array's subscript:** `v[m['a']]=x`, `v[m[\a]]` and `$((v[m['a']]))` looked for
  the key with its quotes, or its backslash, and wrote or read element 0. A key with a bracket or a quote, as in
  `(( m["x]$i"]++ ))`, is no longer an error, nor is `;` after a backslash in a key in `for ((;;))`. In
  `${s:m['$(cmd)']}` the command is part of the key, as in bash, and does not run.
- **zsh, the bytes 1 to 5 in data** were taken for marks of the pattern translator: `[[ ]]`, `case`, `${x//y/z}`,
  `${a:#p}`, subscript searches, `zstyle` and file name patterns gave wrong matches or none.
- **Python: `__file__` of the program is absolute**, as in CPython: the working directory at the start and the path as
  typed. `Path(__file__).parent.parent` of a script started by a relative path was `.`, silently the wrong directory, and
  every name made from it was wrong after `os.chdir`. Tracebacks and warnings show the same path. A program from standard
  input has `__file__` `<stdin>`, and a script starts also when the working directory was deleted.
- **Python, `html`:** `html.unescape` and `HTMLParser` knew 33 of the 2125 names of the HTML standard and left the others
  as they were, without an error (`J&uuml;rgen`). `html.entities` is new, with its four dictionaries.
- **Python's `mimetypes`** knew some twenty types and answered `(None, None)` for the others (`.docx`, `.webp`, `.tar.gz`).
  It now knows every suffix that CPython 3.13 knows, with the same type, and 36 more, reads `/etc/mime.types` as CPython
  does, and has `guess_extension`, `guess_all_extensions`, `guess_file_type`, `add_type`, `init` and `MimeTypes`.
  `http.server` sends its files with these types.
- **awk passes changes of `ENVIRON` on** to the commands it starts (`system()`, `print | cmd`, `cmd | getline`, `|&`), as
  GNU awk does: assigned and deleted elements, also through a function, `split`, `sub` or `getline`. With `--posix` or
  `POSIXLY_CORRECT` it does not, as there. The shell of such a command no longer takes `IFS` from the environment,
  and it knows its `PPID`.
- `system()` in awk says why when its command could not be started (no memory, too many processes); it only gave 127.
- **awk, `"\u00000041"`:** an escape with all of its 8 digits wrote the last digit once more. A range up to a number past
  the last character, `[a-\u7fffffff]`, took 8 GB, also in a pattern read from data; it now ends at U+10FFFF.
- **awk, `NR = "10"` and `ARGC = "2"`:** a string given to `NR`, `FNR` or `ARGC` was not counted from: the next record had
  the old number plus one, and a file past `ARGC` was still read.
- awk crashed when a program set `RS` to a number and then split a record, at an error after it had set `FILENAME` to
  one, and for a `NONFATAL` output after `SUBSEP`. The character classes of one expression, which can come from data,
  hold at most 32 times all characters, equal ones counted once: a line of many `[\u2-\uffff]` could take all memory.
- **sed:** `s/a/b/x` is refused, as in GNU sed; the `x` was accepted and made the pattern an extended one.
- **bash, `declare -n` with a wrong name** (`declare -n 'r[1]x=U'`) ended the script with an internal error. It is told,
  with status 1, and the script goes on, as in bash. `local -n r=1bad` leaves no empty local behind, and
  `local r=1bad` for a reference without a target no longer ends the script.
- **Time and memory that grew with the square of the input:** arithmetic in bash and zsh (a sum of 100000 terms took more
  than 4 GB, now about 150 MB), many strings on one line of a dialectsh script, many closures in nu, Python's `del d[k]`,
  `set.discard`, `OrderedDict.popitem(last=False)`, `move_to_end` and `unicodedata.normalize`, and jq's captures in text
  outside ASCII.
- Python ignores SIGXFSZ, as CPython does: a write past `ulimit -f` raises `OSError` 27 and no longer ends the program.
  The programs it starts get the default action.
- Python: `python - -- x` keeps the `--` for the program, and `python -- -` reads it from standard input.
- Python: `dialectsh-python - ARGUMENT... <<EOF` runs standard input with these arguments; it took the first one for the
  program's file.
- `dialectsh-python '-cprint(1)'`: the rest of the word is the program, as in CPython; it was read as letters of options.
- Python: `unicodedata.decomposition` knows the Hangul syllables.
- bash: the token named by an error in `$((1/0,$))` is the one bash names.
- In a directory that was removed, `sh -c` keeps the `PWD` it was given; it was empty.

The command line, policies and documentation:

- **`dialectsh -h` and `dialectsh-python -h`** print the help, as `--help` does, also as `-hc`. They took `-h` for a shell's
  `hashall`, said nothing and waited for a program on standard input. In sh and bash `-h` stays that option.
- `dialectsh-task` without a Taskfile names the file to create; it recommended `task --init`, which it refuses.
- `dialectsh --install-links` asks a policy about each link it makes or replaces, as a write of its name.
- `tar -x --recursive-unlink` asks a policy whether it may read `/proc/self/mountinfo` (an `open` event with mode `<`), where
  it finds the volumes mounted in a directory; refused, it stops only when it comes to one.
- `make -jN` under a policy or `--untrusted` no longer says that it cannot make a FIFO for its own job server.
- The documentation says that an undeclared `look` event is allowed and how to refuse it, and that an address rule in
  `R.net` judges each address of a name on its own (`localhost` is often `127.0.0.1` and `::1`).

## 0.1.5 - 2026-12-24

Fixes from several reviews of the published 0.1.4. The ones that matter most:

- **Lost files:** `tar --remove-files` could delete a file it had stored under another file's name, when a file with a
  long name could not be read. `rm --one-file-system` deleted files on other file systems as well. `mv` to
  another file system, `mv -uf`, `zip`, `bunzip2`, `bzip2` and `zstd --rm` could also lose data.
- **Wrong data with status 0:** `xzcat` and `tar -xJ` on programs packed with `xz --x86`, `shuf -r -o`, Python's `bz2`,
  `lzma` and `gzip` on damaged files.
- **Security:** some rules of a policy and of `--untrusted` let through what they should refuse, a script could read and
  close the session's policy, and in `dialectsh-bash` with `assoc_expand_once` a command inside an array key was run.
- **Time and memory:** many inputs that took minutes now take time in proportion to their length, and running out of memory
  is an error instead of a wrong result in more places.

All changes:

- **Security: rules that failed open.** Four rules of a policy or of `--untrusted` let through what they should refuse:
  - **Hard links, FIFOs and device files**, which the bundled utilities refuse to make under a policy and `--untrusted`, were
    made by the host's program when the call had an option that ours lacks: `ln -d a b`, `cp --debug -l a b`, `mkfifo -Z p`,
    `tar --totals -xf a.tar`. This held for `--untrusted` and for a policy with `R.hostfallback = true`. Such a call of `ln`
    without `-s`, `cp` with `-l`, `-r`, `-a` or `-d`, `mv`, `mkfifo`, `tar -x` and `cpio -i` or `-p` now fails with status 2 and
    a message. If you need it, run the program by its path (`/usr/bin/tar`), where the policy allows that.
  - **Address rules of `R.net` behind a proxy.** Under `R.cooperative = true`, `allow = {"10.0.0.0/8"}` and
    `deny = {"0.0.0.0/0"}` had no effect on a request for a name through `http_proxy`. As the address is not known there,
    such a request is refused now; an `allow` entry for the name admits it. A policy with only an address in `deny`
    refuses every name through a proxy: write an `allow` list, or judge the request in a `net` hook.
  - **Path rules of `R.net`.** A denied `/adm` was reached as `//adm` or `/x//adm`, and as `/adm;x` on servers that cut
    what follows a `;`. No path rule judges such a path any more, nor one with a `%` that encodes nothing or a control
    character: the request is refused, by `allow` entries with a path too.
  - **Rules for this machine.** `deny = {"127.0.0.0/8", "::1"}` did not stop `http://0.0.0.0/` and `http://[::]/`, which lead
    there. They are now judged as `127.0.0.1` and `::1` too. An entry written as `::ffff:10.0.0.1` never matched and does now;
    one in `64:ff9b::/96` or for a range around it never matched either, nor did an address in another form (`127.1`,
    `2130706433`, `0x7f000001`): these are errors when the policy is loaded, and the message says what to write.
- **Security: the runtime's own descriptors.** A script could read the session's policy as `cat <&512` or
  `/proc/self/fd/512`, and under a low `ulimit -n` at a small number (32 for 64), where it could also close it: every
  shell it started then failed. Where the host refuses `unshare`, the page that counts the strands was there too, and
  writing to it got round `R.limits.strands`. Both are now closed to a script, by number and by path, also in `awk`
  (`getline < "/dev/fd/512"`) and in a `File` of dialectsh script, and move out of the way when a script opens their number.
  An external program that a script starts can still read the policy through `/proc/PID/fd`, and change the count
  where `unshare` is refused.
- **Security: options read as another option's value.** Before a call that our utility lacks goes to the host's program,
  its options are checked for those that start a command or reach another machine. The check could be misled by a word
  that is not an option to the program: `tar --exclude --force-local -cf HOST:FILE .`, `zip -n -- --test
  --unzip-command=X a.zip f`, `tar cfV a.tar -- --to-command=X`. It now reads the words as `tar`, `cpio` and `zip` do,
  and refuses where it cannot tell.
- **Lost files: `bunzip2` and a damaged second part.** A `.bz2` file can hold several streams, one after another. When a
  later one was damaged or cut short, `bunzip2` took it for garbage, wrote what came before it, removed the archive and
  gave status 0. It is now an error, status 2, and the archive stays. `bzip2 -t` reports it too.
- **Lost files: `os.path.expandvars` in Python dropped the text after the last variable.** `$HOME/cache` became the
  value of `$HOME`, and a text without a variable became empty, without an error. A script that removes or writes to
  the result worked on the wrong directory. The text now stays. `os.environ` also shows values that are not valid
  UTF-8 as CPython does; printing one was an internal error.
- **Lost files: `mv` of a directory to another file system.** When a part could not be copied, the parts that could were
  removed from the source, so the tree was split between two places. The source is now removed only after all of it is
  copied, so an error or an interruption during the copy leaves it whole; what was changed or added meanwhile stays.
  `mv .` to another file system emptied the directory; it is refused now, before anything is removed.
- **Lost files: `mv -uf`** overwrote a newer file: `-f` switched `-u` off. `mv` now has the long name `--update` too.
- **Lost files: `zip` and an archive that holds more than it says.** When the end record of an archive counted fewer
  entries than there are, `zip` wrote the archive anew without the others, and `unzip` showed only the counted ones,
  both with status 0. `unzip` now deals with all of them and gives status 3, and `zip` leaves such an archive alone.
- **Lost data: `zip` and a self-extractor.** When `zip` changed an archive with a program in front of it, it wrote the
  archive without the program, with status 0. The program stays now, and so does the file's mode.
  When the archive's name was a symbolic link, the link was replaced and the archive behind it stayed as it was. The
  archive is changed now, as with Info-ZIP. Unlike Info-ZIP, which replaces a link that leads to nothing, `zip` still
  refuses it with status 11. An archive that another program changed or made while `zip` ran is not overwritten any
  more: status 15. The same holds when the archive was deleted meanwhile, or lies behind a link in a directory without
  write permission. When its directory is renamed meanwhile, the archive goes into the renamed one.
- **Lost files: `bzip2` and `zstd --rm`** removed the input by its name when they were done, also when another file had
  taken that name meanwhile. That file stays now, with a message and status 1, as with `gzip`. An input that was written
  to meanwhile stays as well, also with `gzip` (status 2): what was added is not in the compressed file.
- **Lost files: `tar --remove-files` and an unreadable file.** When a file or directory with a name of more than 100
  characters could not be read, `tar` stored the next file under that name, and `--remove-files` then deleted the next
  file. Its content was left only in the archive, under the wrong name; without `--remove-files` the archive was just as
  wrong. The status was 2, but the message named only the unreadable file. This held for `-c`, `-r` and `-u`, also with a
  name that `--transform` made that long. Nothing of an unreadable file goes into the archive now.
- **Wrong data: `xzcat` and `tar -xJ` with the filter for x86 programs** (`xz --x86`) gave back some programs with wrong
  bytes and status 0 when the file held no CRC64 or CRC32, and called an intact file corrupt when it did.
- **Wrong result: a glob that ran out of memory** was a glob without a match, with status 0: `many/*/*` stayed as it is
  or was empty, and `**` could give only a part of the names. It is an error now in every shell (`not enough memory`),
  and the command does not run.
- **`tar -r` and `-u` to an archive that is cut off after a long name** gave that name to the first file they added. Such
  an archive is refused now, with status 2, and stays as it is. GNU tar takes it.
- **`cpio -o` and a file that gets shorter while it is read** filled the rest with parts of what it had read before. It
  writes zeros now and says so. `cpio -i` as root waited forever where a FIFO stood in the place of a directory.
- **Wrong data: Python's `bz2`, `lzma` and `gzip`.** A damaged bzip2 or XZ stream after a good one is an error now. It was
  ignored, as CPython does, and its data was lost without a word. After an XZ stream, any other bytes but zero bytes as
  padding are an error too. A `GzipFile` that had read something and then went to a place counted from the end
  (`seek(-12, 2)`) read other bytes than those there.
- **Lost lines: `patch -e`** joined a line it added to the file's last line when that had no newline. With `-b` it kept no
  copy of the old file; `-b`, `-E` and a file that is not there yet work as in GNU patch now.
- **A file time without a year crashed the session.** A file can have a time so far away that its year is no number
  the C library knows; an archive can set it. `ls -l`, `stat`, `find -ls` and `tar -tv` crashed on it, and the shell
  with them. They show the bare number of seconds now, as GNU's do. `diff`, `pr`, `zip`, bash's `printf '%(...)T'` and
  `history`, nu's `ls` and Python's `time` and `datetime` answer as their references do instead of with a Lua error,
  and `find -mtime`, `-mmin` and `-newer` compare such times without an overflow, and `-mmin` takes any number.
  `stat -c %X %Y %Z` showed times before 1970 as huge numbers.
- **Relative times in `date -d` and `touch -d`**: digits after the ninth of a number were dropped, so
  `date -d "1970-01-01 UTC 1735000000 seconds"` gave a day in 1975. A result that does not fit is an error now.
- **Python**: `os.stat().st_mtime_ns` and `shutil.copystat` keep a time to the nanosecond, `os.utime` that of the last
  access too, also of a link itself (`follow_symlinks=False`), which failed under a policy;
  `email.utils.formatdate` refuses a year after 9999, as CPython does.
- **Python: more text that got lost or changed.** `http.cookies` cut a quoted value at an escaped quote, took a part of
  a malformed header for a cookie, and let a line break into an attribute, which could add a header line of its own;
  it now reads and refuses what CPython does. `email.header.decode_header` unfolds lines. `urljoin` and `urldefrag`
  follow CPython for parameters (`;p`) and bases without a path. `html.parser` no longer lets a quote in `<?...>` or
  `<!...>` swallow the text after it, and ends tags and attributes where CPython does. `textwrap` treats no-break and
  other Unicode blanks as blanks and shortens a last line that is too long. `logging.Formatter` accepts `style="$"`.
- **Python: signals.** `signal.signal` knew only INT, ALRM and TERM; it now takes HUP, USR1, USR2, PIPE, CHLD, QUIT and
  all others a program can handle. Ctrl-C raises `KeyboardInterrupt` also when the program does not import `signal`:
  before, it ended without its `except`, `finally` and `atexit` code. A signal whose handler returns no longer makes a
  waiting read, write or `select` fail with `InterruptedError`. Programs started by `subprocess` have SIGPIPE's
  default again, so that `yes | head -1` ends quietly there.
- **Python: threads that wait for each other.** `socket.sendall`, `os.write`, `os.read`, writing to a child's `stdin`,
  `Popen.wait`, `select` and HTTPS requests stopped every thread of the program: sending more than a socket holds to
  another thread hung for ever. The other threads now run meanwhile, and `sendall` keeps to the socket's timeout.
  `socket.connect` was such a call too; it now also obeys `settimeout`, `create_connection` its `timeout`, and a signal
  ends the wait. `connect_ex` and `create_connection(all_errors=True)` are new. What one call writes to a file, a pipe
  or a child stays in one piece when several threads write to it, a `print` with its line end and `writelines` too, and
  so does a line that is read. A write to standard output or error that a daemon thread has begun is finished when the
  program ends.
- **Python: the descriptor of a child's pipe** (`p.stdout.fileno()`) can be given to `os.read`, `os.write` and `select`.
- **Many HTTPS requests at the same time failed** with "SSL - Memory allocation failed" or "The handshake negotiation
  failed", from about 8 on, in a dialectsh script (`mapAsync`) and in Python's threads. There is no limit now.
- **Python: `signal.setitimer` without a handler** ends the program by SIGALRM, no longer with status 0, and
  `signal.signal` in a thread other than the main one is a `ValueError`.
- **Python: `UserString`, `UserList` and `UserDict` are complete.** They have every operator and method of CPython's, and
  one that a subclass overrides, such as `__setitem__`, is used by the others (`update`, `setdefault`, the constructor).
  They, `ChainMap` and `deque` belong to the classes of `collections.abc`, whose `MutableMapping` now also gives
  `popitem`, `clear` and comparison to a class of your own.
- **Lost files: `rm --one-file-system` did nothing.** The option was accepted and ignored: `rm -rf --one-file-system DIR`
  deleted what lies in file systems mounted below `DIR` as well. Such a directory is left alone now, with GNU's message
  and status 1. `rm --preserve-root=all` was ignored in the same way; it now refuses an operand that is a mount point.
- **Lost data: `shuf -r -o FILE`** wrote only the last lines to the file, and all before them to standard output:
  4096 of 5000. All go to the file now, and a file that cannot be written is an error. `shuf -e -n 2 a b c` gave more than
  two lines, `--random-source=/dev/urandom` and a large range with `-n` ran out of memory.
- **Failed writes that are told only when the file is closed**, by a quota or a network file system, went unnoticed in
  `split` and `unzip`, with status 0.
- **`diff3 -E` and `-A`** doubled a line of the first file that begins with `|` or `=` in the result. Lines that consist
  of one dot no longer end the text in an ed script (`-e`, `-E`, `-A`).
- **`tac -r`** needs time in proportion to the input, no longer to its square, and finds the separators GNU's finds:
  with `^` and `$`, back-references, and those that overlap. In a UTF-8 locale it no longer cuts characters.
- **`split -n r/N -t %`** and `-t [` were Lua errors, as was `%` in a `[class]` of a name for `unzip` and `zip`; such a class
  is now read as Info-ZIP reads it.
- **`cpio -pd DIR`** also makes the directories above `DIR`, and gives them the mode of a new directory, not 700.
- **`iconv -c -o FILE`** wrote no file, and said nothing, when it had left out a character. It writes the rest, with
  status 1. In the C locale, `-c` to `ASCII//TRANSLIT` no longer stops at invalid input. `-c` leaves out whole
  characters: from `WCHAR_T` it failed, from UTF-16, ISO-2022-JP, UTF-7 and other encodings it could leave parts of
  them behind. (Where the C library is not glibc, that can still happen in encodings with shift sequences.) It is also
  much faster when much is left out.
- **`grep '[:0-9:]'`** and `[::]` are sets of characters, as in GNU grep, and `[^:a:]` is refused like `[:a:]`.
- **`find -mount`** leaves the mount point itself out, as GNU find's does; `-xdev` with `-depth` names it.
- **`bzip2`** decompresses a file of many small streams in linear time, says when memory is missing instead of failing with a
  Lua error, and `-t` reads through a symbolic link.
- **Long lines.** A line with a hundred thousand blanks or digits took minutes in `patch`, `column -t`, `diff -b`,
  `shuf`, `file`, in an ignore file of `rg`, in `rg -o`, in nu's `into` conversions and in Python's `configparser`,
  `email`, `urllib.parse`, `os.path`, `Decimal`, `Fraction` and `complex`. The time grows with the length alone now.
- **`patch`**: a patch whose last line has no newline is read as GNU patch reads it: a context diff is applied instead
  of refused, and `patch unexpectedly ends in middle of line` is said. So is one that lost the blanks of an empty line or
  its last `\ No newline at end of file`. A line marked `!` in only one half is refused. A file name that ends in `/` is
  `can't find file to patch`, no Lua error. An ed script that ends in the middle of its text is refused.
  `\ No newline at end of file` in the middle of a hunk is an error, as in GNU.
- **`unzip`**: one damaged extra field made the whole archive unreadable; it is ignored now. A damaged entry in the
  archive's directory is told with Info-ZIP's words and status 3, and the entries before it are listed and extracted;
  `zip` does not change such an archive. Control characters in the target of a link and in the archive's comment are
  shown as `^X`, as those in names are, so they cannot drive the terminal.
- **`tar`** takes linear time for an archive in which every member has another `../` prefix, and when it stores many
  hard links.
- **`tar --selinux` works.** Creating an archive read memory past the end of the label and usually crashed, and unpacking
  set no label ("Permission denied"). It now writes the records GNU tar writes and sets the label of each file, that of a
  directory at the end; one the system refuses is a warning. As with GNU, it means the format `posix`, and another
  `--format` with it is an error.
- **`tar` with options in the old form, without a dash**, takes those the bundled `tar` lacks as well: `tar df ARCHIVE`
  goes to the system's `tar` as `tar -df ARCHIVE` did, and the values of the letters are the next words, in their order
  (`tar xfC ARCHIVE DIRECTORY`). An error in tar's options is status 2, as with GNU.
- **`ls` and links that lead nowhere.** `ls -L` and `ls -H` of such a link are an error and status 2, as with GNU. In a
  listing with `-L`, a broken link is named and status 1 wherever more than its name is asked for, and so is every
  entry of a directory that can be read but not searched (it was shown with `?` and status 0). `ls -RL` stops at a
  link that leads back up ("not listing already-listed directory"); it went on until it crashed. An unreadable
  directory met below the one asked for is status 1, no longer 2. `--group-directories-first` sorts links to
  directories among the directories, and `ls` names an operand such as a link to itself instead of refusing it. Of the
  options that sort (`-t -S -v -X -U --sort`) the last one counts, and `-g`, `-n` and `-o` show a link itself, as `-l` does.
- **`date +FORMAT` has GNU's conversions**: `%q` (the quarter), and all flags, widths and colons with every letter
  (`%5q`, `%-5d`, `%+6Y`, `%_3N`, `%12:z`). A conversion that GNU does not know is printed as it stands.
- **`bzcat`** read four bytes past a buffer for a damaged block. The value was not used.
- **Python, compressed files**: zero bytes after a gzip or XZ stream are padding; `gzip`, `lzma` and `tarfile` refused
  such files. Damage inside gzip data raises `zlib.error`, as in CPython; `tarfile` still says `ReadError`. `bz2.open` reads
  a file of thousands of streams. `shutil` knows `.tar.xz`. `gunzip()` in dialectsh script takes the zero bytes too.
- **Python, `tarfile`** refuses a header with a field that is no number, an extended or global header with nothing
  after it, and an archive cut in the last block of a member, as CPython does. They were accepted without a word.
- **Python, XML**: documents that are not well-formed were accepted: a bare `&` or `<`, wrong names, `]]>` in text, control
  characters, a misplaced or wrong declaration, reserved prefixes. They raise `ParseError` with expat's message and place.
  All defaults of an `<!ATTLIST>` are applied, not only the first, and an entity may refer to other entities. Entities
  and defaults may add more than 8 MB to a large document, and expat's `ExternalEntityRefHandler` is called for entities.
- **Python, addresses**: `email.utils.parseaddr` and `getaddresses` are strict, as in CPython 3.13: an address that can be
  read in two ways, or text that is not one address, gives an empty result instead of a wrong address. An address with
  its name in parentheses after it is found.
- **Python, URLs**: `port`, `hostname`, `username` and `password` of a malformed URL are what CPython says, and a wrong
  port is a `ValueError`.
- **Python, long source**: thousands of `elif`, `and`, `or`, `+` or decorators no longer fail to compile.
- **Python, long texts**: `html.parser`, `xml`, `textwrap`, `email.header`, `json` and others took minutes for some
  texts of a few hundred kilobytes. The time grows with the length alone now, also when `html.parser` and `xml` get the
  text in pieces, and for a folded header line in `email`.
- **`mv -u DIR DEST/`** did nothing, with status 0, when `DEST/DIR` was there and newer.
- **`tar -x`: the contents of a file read as members.** When a file could not be written because a directory had its
  name, `tar` went on inside the file's data and unpacked an archive it found there.
- **`tar -x` and `cpio -i`, `-p`: directories without write permission** could not be filled by an ordinary user. They
  get their mode, and their time, when everything is unpacked.
- **`tar -x` changed the mode of a file outside the archive** through a hard link to a symbolic link.
- `tar -x --recursive-unlink` was accepted and ignored. It works now, but keeps a directory that the same run has unpacked
  files into, with status 2 when a file wants its name; GNU tar deletes those files. `--keep-newer-files` gave status 2 for a file it kept.
- `tar -x --transform` crashed on a link without a target; it is an error for that link now, as without `--transform`.
- `tar --format=v7` and `--format=ustar`: a name or link target that the format cannot hold gives status 2, also with
  `--ignore-failed-read`, which hid it; v7 takes names of 100 characters, not just 99.
- Under `R.limits.memory` or `--untrusted`, a glob over many files that failed for lack of memory left the list of names
  in memory, outside the limit's count, each time.
- `cpio -i` leaves no hidden `.cpio-` file after a failed write, and `cpio -o` says why it leaves out a file of 4 GiB or
  more.
- `cp -r d ./d DEST` skips a directory given twice, with a warning.
- `cp -r` gave a copied directory write permission for its owner that the source did not have.
- `grep -o` in a UTF-8 locale left out matches on lines with other bytes that are not UTF-8.
- `csplit`, `nl -bp` and `tac -r` did not see a match after a NUL byte in a line.
- `uniq -f` took a carriage return for a blank, and so kept lines it should take as repeated.
- `ls --zero` and `ls --show-control-chars` wrote a newline in a name as `?`.
- `rm -f --interactive=never` complained about a missing file.
- The rules of `R.net` are described in docs/architecture.md.
- `cp --update`, also with `=none`, `=older` and `=all`, `tar --get`, `--preserve-permissions`, `--gunzip` and `--ungzip`
  are understood by the bundled utilities. They needed the host's.
- **A repeated string is made much faster.** `"x".repeat(n)` in dialectsh script and every other place that repeats a
  short text copied it piece by piece: up to 80 times slower than now on Alpine (musl), 20 times on glibc. A script that
  ran into its memory limit that way could take a minute to say so.
- **A killed job could hang its shell.** Where `unshare` is refused (Docker's default) and a part of a script runs as
  a process, the end of one that got a `KILL` was now and then lost, and what waited for it waited forever.
- **A command that did its work could be reported as failed** when other commands of the same script held all the memory
  that `R.limits.memory` or `--untrusted` allows: a part of a `run { }` pipeline then ended with status 125, 126 or 2
  instead of its command's, sometimes without a message. It keeps the memory it needs for its end now.
- **A higher memory limit could refuse what a lower one ran.** Under `R.limits.memory` every `( )` and `$( )` of
  `dialectsh-bash` loaded the whole parser, though most never use it. With 1.53 to 1.65 MB there was no room for it, which
  nobody was told, and the subshell ran; with up to 1.92 MB it was refused. The parser is now loaded by what needs it.
- **A clean-up could be lost without a word** under a memory limit: `trap 'rm -r "$tmp"' EXIT` in a `( )` or `$( )` of
  `dialectsh-sh` or `dialectsh-bash` was dropped, with status 0, when there was no memory left to read it. Now `trap` itself
  fails when it does not fit, and what the action needs to start is kept free until it runs. An action that still finds
  no memory is reported and the shell fails. So are `PS4` and `ENV` of `dialectsh-sh`, which were shown as written or left
  out, and its arithmetic, which called the expression invalid.
- **"Out of memory" with garbage left to collect.** Under a memory limit a deep call could fail for a few KB while hundreds
  of KB could be freed. Garbage is collected first now, as for every other allocation.
- **`cat f | time -p CMD`** was a syntax error in `dialectsh-bash` and `dialectsh-zsh`. In bash `time` after a `|` is the
  program of that name, in zsh it times the rest of the pipeline.
- **`time ( CMD )`** told no times when the last command in the parentheses was a program or a utility.
- **Dates in nu tables** (`5 minutes ago`) are rounded to the nearest second, as nu does; the fraction was cut off, so
  a date 5 minutes ahead could show as `in 4 minutes`.
- The tests of a launch without memory reach their faults in a build with `_FORTIFY_SOURCE` too (the default of
  Ubuntu's gcc, and `DSH_HARDEN=1`), and two more tests no longer depend on the speed of the machine.
- **bash, zsh: a key from data ended the script.** `unset "m[$k]"`, `test -v`, `read`, `printf -v`, `declare`, `let`,
  namerefs and `${!r}` with a key of an associative array that holds a quote, a backquote, `$(`, `]` or a backslash
  ended the whole script with a syntax error, and in some places ran the key's text where bash does not. They take the
  key as bash does now, also under `assoc_expand_once` and in another array's subscript (`v[m[$k]]`), and as zsh does in
  zsh. Where bash itself expands such an operand once more, a `$(command)` in the key runs as it does there: write
  `unset 'm[$k]'`, in single quotes.
- **bash:** `unset -n` of an element, or of what is no name, does nothing and gives 0. A word without `[key]=` in a list
  of them for an associative array is refused before its expansions are done. **zsh:** `integer "m[$k]=1"`, `typeset`
  of a key with a `=` in it and `typeset "m[$k]+=1"` as one quoted word are errors. `let` and `declare` refuse
  `v[m[$k]]` under `assoc_expand_once`, as bash does.
- **Security, bash: code in a key ran under `assoc_expand_once`.** `command declare m["$k"]=v` (also after `builtin`,
  or with `declare` from a variable), and `declare a["$k"]=v` and `wait -p a["$k"]` of an indexed array, expanded the key a
  second time, so `$(...)` in it was run. The key is taken as it is now, and an indexed array's is arithmetic.
- **bash:** `wait -p r` with a reference `r` to an element (`declare -n r="a[$k]"`) makes `r` a variable with the job's id, as
  in bash; it expanded the key twice. A subscript that is none (`wait -p "a[@]"`) no longer replaces the job's status.
- **bash:** under `assoc_expand_once`, `test -v A[$k]` with a key such as `x[1]` is false, as in bash.
- **bash:** `$(( ))` or `$( )` in a subscript inside a variable's text (`e='v[$((m[$k]))]'; $((e))`) expands the key once;
  it was expanded twice, and a `$(command)` in it ran. `let 'v[e]=8'`, where `e` names an element that cannot be, is an
  error and writes nothing. After "expression recursion level exceeded" the rest of the script evaluates variables as
  before; it could take a wrong element or end with "function nesting too deep". `unset -v v[m[$k]]` with a quote or bracket too
  many in the key tells that it is no name.
- **zsh:** `${(q)x}`, `${(q-)x}`, `${x:q}` and `printf %q` quote `~` and `=` only where the shell would expand them, which
  depends on `extendedglob` and `magicequalsubst`: `notes.txt~` stays as it is without them. `alias` and `hash -d` list
  such values in quotes.
- **sh, bash, zsh: long lists.** `a && b || c ...` with about 1500 commands ended in "C stack overflow", and long ones
  took time that grew with the square of the length; so did long `elif` chains, `[[ a && b ... ]]` and the patterns of
  one `case` arm. The time now grows with the length, and there is no limit but memory.
- **sh, bash, zsh: nested `$((` that is no arithmetic**, as `$((echo $((echo a) ) ) )`, took twice as long with each
  level: 20 of them 10 seconds. Fixed, as were many `(` in sh, many `$'...'` in one word and many glob groups in zsh.
- **Quadratic time in parsers:** `{` without a partner in bash and zsh, blank lines in just, long runs of blanks or
  backslashes in make and every other parser. Lua's pattern functions, which all of them use, no longer try a run of
  characters again from each of its characters.
- **bash, zsh:** a word with braces for 2^63 words or more was left as it is; it is refused like other ones too large.
- **Regular expressions (PCRE2):** a pattern with `\K` in a lookaround can match with its start behind its end. jq's
  `sub`, `gsub`, `scan`, `match` and `test` looped until no memory was left. This is an error now in jq, in dialectsh
  script, and in `grep -P` and `rg -P`, which stopped without a word.
- **TOML:** the reader accepted a table defined twice (`a.b = 1` and then `[a]`, `[[a]]` and then `[a]`), a dotted key
  that adds to a table with its own header, raw control characters, a lone carriage return, text that is not UTF-8,
  and more than two quotes at the end of `'''` text. These are errors now. Digits of a time after the nanosecond are
  cut off, as TOML says, where they were an error. A dotted key counts for the limit of 512 levels.
- **YAML:** in a quoted or plain text over several lines, a line that begins with `[`, `{` or a quote changed how
  comments of later lines were read, and a `#` inside quotes was taken for a comment. Quoted text over several lines may
  now have a comment after it, and the lines of a block scalar may begin with a tab. Two anchors on one node, or an
  anchor on an alias, are an error; many of them took quadratic time.
- **nu:** `to json`, `to nuon`, `==` and `sort` of a value nested tens of thousands of levels deep ended the script with
  "stack overflow", past any `try`, and so did closures that call each other without end. It is an error that `catch`
  sees.
- **awk:** nested intervals like `((a{100}){100}){10}` took seconds or more. What intervals write out is limited to
  65536 characters, with a message, where `[...]` and an escape count as one and operators do not count; patterns such
  as `(a{0,255}){0,255}`, which ran out of memory after some seconds, are refused at once. A single count is limited to
  255 as before.
- **Messages for what is not supported say what to do instead.** They name what was refused, say that the original program
  has it, and give a replacement with the files of your call: `use:` for what does the same, `nearest:` and `without it:`
  with what is different, or the original program's path when it may run:
  `mkfifo: --mode: GNU mkfifo has this option, the built-in mkfifo does not; use: -m 600`. This holds for the bundled
  utilities and for bash, zsh, jq, make, just, ninja, task, nu and Python, there also for a module or a function that is
  missing, for third-party packages and for `pip`. A script that compares the old texts ("not supported by the built-in")
  must be changed. `docs/behaviour.md` says how to read the messages.
- **A bash started by a script with a wrong option** (`bash -Z`, `bash --debugger -c CMD`) ended with status 0 though it ran
  nothing; the status is 2 now. `dialectsh-python` refuses the options `-I`, `-S`, `-O`, `-B`, `-W` and others by name.
- `ls -Q -G`, `ls --zero -G` and `ls --group-directories-first -G` called the second option a wrong one. `xargs -s x`,
  `env -S 'echo $'`, `getopt` without its options and wrong values such as `ls --time=foo` get GNU's messages.
- `history -a` in a script with `set -o history` writes the lines that the script read, not only its own.
- `tar Af A B`, `tar df A` and `tar cMf A F`, with letters without a dash that the built-in tar lacks, failed with "Unknown
  option". They go to the system's tar now, as `tar -Af A B` does, or get the same message. `locale -V` was called wrong too.
- **jq, regular expressions:** `match` with the flag `l` could find a match that began in the middle of a character. A
  class such as `[[:alpha:]\p{Digit}]` or `[]\p{Digit}]`, and `\Q` in a class, were read wrongly, without an error.
  `[\w-.]`, `\p{^Digit}` and comments with a `[` in them, which jq takes, were errors.
- **bash, zsh: brace ranges at the ends of 64 bits.** `for i in {0..9223372036854775807}` ran no time, with status 0; it
  counts now. `for i in {-9223372036854775808..-9223372036854775790}` ran once, with a wrong number.
- **make:** in the text of a `define`, a line such as `we define things` or `override define X` was taken for a nested
  one ("missing 'endef'"). As in GNU make only a line that begins with `define` is, and no line that begins with a tab.
- **nu, task: regular expressions.** `(?:a*)+` and `(?:a?){1}` did not match where they should. `(?i)` in the middle of a
  pattern or a group applies from there to the end of the group, not to all of the pattern; in nu it runs on after a
  group that captures, as in Nushell. Long texts no longer end in "nested too deep", and no pattern takes exponential time.
- **nu, task: YAML** whose aliases stand for more than a million values is an error; a few lines could use up all memory.
- **Python:** `io.StringIO` and `io.BytesIO` took time that grew with the square of the number of writes; 50,000 took half
  a minute.
- **Ctrl-C in `x=$(command)` at the prompt** left a pipe open in the shell when it came while the shell was reading.

### Known issues when a signal ends a script

These are in 0.1.4 too. The other [known issues](#known-issues) still hold unless an entry above names them.

- When TERM or HUP ends the whole process group of a script, a `( )` or a stage of a pipeline can sometimes still start
  its next command, mostly when the shell has a trap on EXIT.
- When a program sends INT to the process group of a script (`kill -INT -- -PGID`), the running command ends, but a `( )`
  or a stage of a pipeline goes on with its next command. This happens with Ctrl-C when the original `ninja` runs its
  commands with dialectsh.
- On a very busy machine, a Ctrl-C typed in the milliseconds in which a command starts can be lost. Type it again.

## 0.1.4 - 2026-12-24

Fixes from two reviews of the published 0.1.3, one from outside and one of our own. The ones that matter most:

- **Security:** with no memory left, a program could start without the policy or the `--untrusted` flag of its session,
  and `nohup bash` and similar commands started the host's bash, which knows neither. The policy is no security
  boundary, but it must not disappear.
- **Lost files:** `tar --remove-files`, `tar -r`, `tar -u`, `cp --parents`, `cp --attributes-only` and `patch` could
  delete, overwrite or empty files they should have kept.
- **SQLite and Python:** a failing collation could change the wrong rows.
- **Containers that refuse `unshare`**, as Docker's do by default: lost results, `nohup` without effect, half written
  targets after an interrupted `make -j`.

All changes:

- **Security: `bash` behind `nohup`, `nice`, `stdbuf` and others.** In `dialectsh-bash` and `dialectsh-zsh`,
  `nohup bash`, `nice bash`, `stdbuf bash`, `time`, `watch -x` and `tar -I` could start the host's bash, where
  `env bash` started dialectsh's. What a policy or `--untrusted` refuses then happened. The bundled utilities now
  start dialectsh's bash there. Under `--untrusted`, `stdbuf` runs the bundled utilities, no longer the host's, and a
  call that the bundled utility does not support is refused, as under a policy, when the host's program could start a
  command: `env -a`, `time -v`, `rg --pre`, `awk -n`, `man -H`, `httpd -f`. Others (`find -fprint`, `tar --posix`,
  `rg --json`) are handed over as before, with `PATH` set to the system's directories and only variables that are known to
  be harmless: a `gzip` that a script put on its `PATH` could run behind `tar --posix -z`. A compressor in
  `/usr/local/bin` is not found by such a call.
- **Security: the mode of Python's `os.open`.** A policy was told `"<>"` for every `os.open`, so a rule on reads did not
  see one. It is now told what the flags say: `"<"`, `">"`, `">>"` or `"<>"`.
- **Security: emptying a file opened for appending.** `dd oflag=append`, `sed`'s `w` and Python's `truncate()` on a file
  opened with `"a"` told a policy `">>"`, or nothing, although they empty or cut the file. They tell `">"` now.
- **Python's TCP connections are refused under a policy**, like its other sockets, with `PermissionError`. That includes
  `http.client` and `urllib` for `http:` URLs. No hook could see them before.
- **`nohup` protects its command everywhere.** `nohup cmd </dev/null >log 2>&1` in a script, and `nohup` in a pipeline or
  a subshell, were ended with the shell when the terminal closed. `kill $!` after `nohup server &` now ends the server.
  A hangup that ends dialectsh script, make, just, ninja, task or Python leaves a command that ignores SIGHUP running,
  unless a script's own clean-up ends it (`j.kill()`, a time limit in `onExit` or `finally`).
- `dialectsh-zsh -x`: a traced command in a subshell, a pipeline, a job or a command substitution ended with an
  internal error (`attempt to call a nil value`).
- Where `unshare` is refused (some containers), `nohup`, and `env`, `xargs` and others after `ulimit`, ran a
  simpler version of the utility: `nohup` did not protect its command from the hangup and could lose its output,
  `env -S` was unknown. It is the same utility everywhere now.
- **`R.limits.memory` holds for every process of a session but the first one's main script**: also for a shell or a Lua
  utility behind `nohup`, in a job or as the last command of `bash -c`, which had no limit.
- `nohup` on a terminal is dialectsh's own: output goes to `nohup.out`, with GNU's messages and statuses. It takes `--`
  too.
- `awk` with a `TZ` other than the shell's is the bundled one, with the right time. The host's ran, or none.
- The bundled `awk`, `cut`, `uniq`, `sed` and other C utilities follow `stdbuf -o` and `stdbuf -e`, also when a shell
  that `stdbuf` runs starts them.
- `stdbuf -o` and `-e` with a size below 8 bytes work in a build with musl too; they were ignored.
- In `dialectsh-bash` and `dialectsh-zsh`, `nohup` and `nice` find a command as the shell itself does: a bundled utility
  without a file on `PATH` is "No such file or directory" there, as it was "command not found" without them.
- `toybox env` no longer prints an internal entry of dialectsh.
- Documented: the moment in which a `#!` script of an outside interpreter can be exchanged after the policy was asked,
  and `R.strictinterp`, which closes it; and where the command `bash` is the host's.
- **`tar --remove-files`** no longer deletes files whose archive could not be written: with a compressor (`-z`, `-j`,
  `-J`, `--zstd`, `-I`) that failed, on a full disk for example, they were gone. Files and directories are now removed
  only when the whole archive is written, is on the disk and the compressor has succeeded, and a file that changed
  meanwhile stays. `tar --remove-files -C DIR .` removes DIR too.
- `tar` reports a full disk also when only the end of the archive does not fit. A compressor that fails gives status 2,
  not 141. `tar -cf a.tar .` with the archive in that directory is a warning, status 0. A file that becomes shorter
  while it is read, and files of `/sys`, are padded with zeros and reported; they ended `tar`. A file that changes
  while it is read is reported, status 1. All as GNU tar.
- **`tar -r` and `-u`** refuse every file that is not empty and not an archive, or an archive that is cut short; a
  compressed archive shorter than 512 bytes was overwritten. `tar -S` with `--format` `pax` or `posix` stores a file
  whole and with `ustar` or `v7` is refused: it wrote members that GNU tar reads wrongly.
- **`tar -r` and `-u`** no longer write over members of a good archive, with status 0 and with `--remove-files` the loss
  of the added file: it happened with archives in the `v7` format, with sparse files of more than four parts (`-S`) and
  with members of 8 GB and more whose size is in a PAX header. `-u` knows the members of `v7` archives, long names and
  the fractions of a second of PAX archives, and stores a second name of a file whole when it passes over the first.
  Reading takes the same sizes as GNU tar. A PAX header filled up with zeros is good, and the old Solaris type `X` is
  one too: a size in it was ignored.
- **`tar`** extracts and lists links, FIFOs and devices of `v7` archives as what they are; a symbolic link became a
  hard link, so that writing to it changed the original. It does not store FIFOs and devices with `--format=v7`, as GNU
  tar: status 2.
- `tar --format=posix` stores the fraction of a second of the modification time, so `-u` sees a change within the same
  second. Times before 1970 are stored as GNU tar reads them, and archives of GNU tar with such times can be read.
- `tar -v` and `-t` report names they cannot write (`tar -cvf a.tar DIR >/dev/full`), status 2, as GNU tar; the archive
  or the extraction is completed. `tar -xv` stopped in the middle.
- **`cp --parents a/b DIR`** no longer overwrites a file `DIR/a`; it is an error. The directories it makes get the
  mode of the originals: a private one (0700) was copied as 0755. With `-p` they get the owner and the times too, and a
  directory that was there stays as it is when one below it cannot be made.
- `cp` does not replace a symbolic link that leads to a directory by a file, also with `-d`, `-a` and `-f`; it is an
  error, as with GNU cp.
- **`cp --attributes-only`** keeps the content of a file that is already there; it emptied it. Without
  `-f` it replaces nothing by a symbolic link, a FIFO or a hard link either.
- `cp` and `install` copy files of `/sys` as they are, not filled up with NUL bytes to 4096. `cp -d` keeps hard links.
  `cp --no-preserve=links` and the like no longer make a copy readable for others when the original is not. Several
  `--preserve` and `--no-preserve` options add up, in their order.
- `cp` without `-p` no longer copies the set-user-ID, set-group-ID and sticky bits of a file, and `cp -p` and `mv` drop
  the first two when the copy cannot be given to the owner of the original.
- `uniq INPUT OUTPUT` reports a failed write, status 1, and leaves OUTPUT alone when an option is wrong. `cpio -o`
  reports it when only the end of the archive does not fit.
- `awk`, `bzip2`, `cp`, `cpio`, `dd`, `iconv -o`, `mv`, `sed`, `shuf -o`, `sort -o`, `tar` (also with a compressor),
  `tee`, `truncate`, `uniq`, `uudecode` and `zip` report an output file whose close fails (network file systems tell a
  full disk only then).
- `truncate -c` reports a file it cannot open; only a missing one is passed over. `truncate -s N -` means a file named
  `-`, and a FIFO that nobody reads is an error, not waited for. `mkdir -p` on a symbolic link that leads nowhere is an
  error. `shred -u` keeps a file it could not overwrite.
- **Security: a launch without memory is refused.** When the system had no memory left at the moment a program was
  started, one failed allocation could start it without the session's policy or `--untrusted` flag, or crash the
  session: a command that the policy denies then ran inside a nested dialectsh. Found by an outside review of 0.1.3;
  every version since 0.1.0 has it. Now such a launch fails with `Cannot allocate memory`. In the same way a policy does
  not load when there is no memory for its own start-only names (`R.env.startonly`), and a pipe or a saved descriptor
  fails instead of crashing the session. The new test `proto/t/failalloc.sh` fails each of these allocations in turn.
- **`split -l`** no longer cuts a line in two where a read of its input ends inside it.
- **`patch`** applies a hunk at the matching place nearest to the expected line, before or after it, as GNU patch does; it
  took the first place in some files with repeated blocks. A line added after a last line without a newline is no longer
  joined to it. Input without a patch is refused with status 2, and a damaged hunk is told with its line. The options
  (`-b`, `-o`, `-r`, `-N` and the others) hold for quoted file names too, and git's copies and renames use the files as
  they were before the patch. `-z` counts together with `-B`, `-Y` and `-V numbered`. The whole patch is read before the
  first file changes. A patch with CR LF line ends and a message with a line like `10a` before the patch are read as by
  GNU patch, `-r FILE` keeps the rejects of every file, new files follow the umask, and git's symbolic links are made as
  links. A hunk that belongs to no patch is told and gives status 1. Without `-p` a rename uses the last part of its
  names, like other patches. Names in a patch never lead out of the directory, also when a file is named. A time of 1970
  in a header means a missing file only when the hunk says that this side is empty; context diffs without context
  (`diff -C0`) are read, and `--binary` reads normal diffs with CR LF.
- **Lost output is an error in every utility.** `sum`, `split`, `column`, `csplit` and others returned 0 when their
  standard output could not be written (a full disk). Now every utility written in Lua says `NAME: write error: REASON`
  and fails, also for `--help` and `--version`.
- **An interrupted `dialectsh-make`** (INT, TERM, HUP or QUIT) deletes the targets that its running recipes had begun to
  write, as GNU make does; the next run took them for finished. `.PRECIOUS` and phony targets and files not changed yet
  stay. A target also goes when a signal ends a line of its recipe. An interrupted `dialectsh-ninja` deletes its
  unfinished outputs too and ends with status 130. Ctrl-C ends a parallel make and ninja also when a command ignores it.
  Commands that ignore TERM are killed together after two seconds, also those of a dialectsh script that ends; it took
  two seconds for each.
- `dialectsh-make -t` fails when a touch fails, and what depends on that target is not touched. It sets the time of an
  archive member in the archive, keeps the intermediate files it touched, and leaves the target of a recipe with only `+`
  or `$(MAKE)` lines to that recipe. A `+` that comes from a variable does not make a line run under `-t`.
- `dialectsh-make` and `dialectsh-ninja` go on when a line of theirs cannot be printed, and fail at the end. A lost line
  could stop `dialectsh-ninja` with status 0.
- `nohup dialectsh-make`, and any script or frontend started with HUP, TERM or QUIT ignored, is no longer ended by that
  signal. `dialectsh-ninja` and `dialectsh-just` still are, as ninja and just are; just also by QUIT.
- **The result of a parallel worker or a pipeline stage is whole, or it is an error.** Where a container refuses
  `unshare` (Docker's default does), these run as processes. Under a file size limit (`ulimit -f`) such a process could
  pass on only a part of its result: `par-each` in `dialectsh-nu` then gave fewer rows, with status 0 and no message. Now
  a soft limit does not cut the result, and past a hard limit the process says so and ends with 125, and the command
  that waits for it fails. A result that is damaged or missing is refused in the same way.
  A script that redirects the number such a file has under a low `ulimit -n` no longer sees or loses it; when no other
  number is free the redirection fails with "Too many open files".
- **Where a container refuses `unshare`**, more now goes as it does elsewhere:
  - `dialectsh-make -j` and `dialectsh-ninja` name the signal that ended a line and delete its target. They told
    "Error 143" and left the half written file, and shells of a line that was ended went on and could write the target
    again. `kill()` of a job in dialectsh script ends the shells it started too.
    A line that ignores the signal is killed after two seconds with all its shells run in the foreground; what they put
    in the background stays. A build that is writing a long text when the signal comes ends at once.
  - The shell of a line, of a `run { }` stage or of a command `sh ...` has its process's number as `$$`, which other
    programs can use (a lock file, `/bin/kill`), and its children have the same one as `$PPID`.
  - `tar` reads `lzop` archives and unusual or damaged headers as elsewhere, and a failure gives status 2, not 1.
  - `toybox nohup CMD` on a terminal writes to `nohup.out`; CMD had no output at all.
  - A stage of `run { }` that found no memory for its start is an error with `why` `launch` and status 125.
- **Programs keep the file size limit the shell was given.** When the soft limit was below the hard one, a program
  started while the shell handed its state to a background job could run without the soft limit. dialectsh no longer
  changes the limit of its own process; a small child writes the shell's large internal files.
- A longer script under a small file size limit (`ulimit -f`) no longer ends with SIGXFSZ after its last command: its
  compiled form is not kept when it is larger than the limit.
- No memory for a utility's output stream is an error, `wc: not enough memory`. The output could vanish, with status 0.
- With no memory left at the moment a utility opens a file under a policy, the open is refused. The whole session could
  abort. The same holds for other places that called the Lua runtime without a guard, at start and at the end of a job.
- A job or subshell that runs as a process and cannot read the state it was given says why; it ended with 125 and no
  message. When there is no memory to pass that state on, the message says so, not that a value "cannot cross".
- `bzcat`, `bunzip2` and `tar -j` reject a crafted bzip2 file with "bad data" that crashed them before (a read outside a
  table; the utility died, the shell went on). Found by a review of the published 0.1.3.
- **Brace expansion in `dialectsh-bash` and `dialectsh-zsh`.** All `{1..N}` and `{a,b}` of a script shared 100,000
  words; the loops and commands after that were skipped, and the script could still end with status 0. That limit is
  gone: large ranges and lists are expanded when the command runs, as in bash, and `for i in {1..N}` takes the numbers
  one by one, without a list in memory. A word that makes more than 100,000,000 words stops the script with an error,
  before its first command where that can be seen. In zsh, `{1..$n}` with more than 100,000 numbers was left as text; it
  is expanded now.
- `build.sh` in a directory where another version was built before no longer links that version's leftover objects (the
  link failed when a file had gone).
- `install.sh` refuses a development build, which cannot run when copied, and takes a relative `BINARY` or `DESTDIR` from
  the directory you are in, not from its own.
- Documentation: `command -v` of a missing name gives status 127 in `dialectsh-sh`, `df -P` counts 1024-byte blocks, and
  `ps aux` is refused in dialectsh script. The page about the bundled awk is there now, and no page sends you to a file
  that is not in this repository without saying where it is.
- The tests need no particular processor: `t/check.sh` failed in a container that may not use number 0.
- **`dialectsh-python` (experimental): exceptions have CPython's texts.** About a thousand places raised one without any
  message (`TypeError: ` for `len()`, `None[0]` or `"%d" % "x"`); now `TypeError: len() takes exactly one argument (0
  given)` and so on. Where CPython has no counterpart the text is ours. `f(*3)`, a wrong attribute, a wrong file mode
  and a closed file are worded as in CPython too.
- `OSError(number, text)` makes the subclass that belongs to the number, so `except ConnectionRefusedError` catches a
  refused `socket` connection.
- `strftime` of `time` and `datetime` knows glibc's flags (`%-d`, `%_H`, `%^a`, `%#Z`, `%05j`), field widths, and `%s`,
  `%k`, `%l` and `%P`; a directive that nobody knows is printed as it is written.
- `random.gammavariate`, `betavariate`, `binomialvariate` and `vonmisesvariate` give CPython's numbers after a seed.
- `dialectsh-python -m sqlite3`, `-m calendar` and `-m uuid` work. `-m` with another module of the standard library that
  has a command line in CPython says that it is not supported; [Python](docs/frontends/python.md) lists those that run.
- `dialectsh-python --help` describes Python, no longer the shell; the help of every other frontend name is tested.
- **`awk`: a regular expression or an expression too long for the stack** (hundreds of thousands of characters or
  levels) is a fatal error of that awk, `regular expression too long or nested too deep`. It crashed the whole session, the
  shell included. `bc` and `expr` report `nested too deep` in the same way. A regular expression that takes long to
  build can be interrupted, also by `timeout`.
- **`awk`: overflow, underflow and arguments outside a function's domain** give the values gawk and mawk give: `exp(1000)`
  is `+inf`, `exp(-1000)` is 0, `log(-1)` is `-nan`. They all gave 1. The warning stays, except for underflow, which has
  none. `x^y` is right for whole exponents of any size, `%` for operands beyond 2^63, and `1e500` in the input is
  infinity (it counted as text, with the value 0).
- **`dialectsh-bash`: the shell's own variables in the environment.** `RANDOM`, `SECONDS`, `BASH_VERSINFO`, `LINENO` and
  the others behave as in bash 5.3: `RANDOM` stays random, `SECONDS` counts on from the inherited number,
  `BASH_VERSINFO` is the shell's, and a script does not see an inherited `PS1` or `PS2`. No such value is evaluated as an
  expression any more; a command in it could be run by `$((RANDOM % 10))`.
- **`dialectsh-zsh`**, likewise: `RANDOM` in the environment is a seed, `SECONDS` a start, `UID`, `GID`, `path` and
  `status` are the shell's own, and whole-number variables such as `COLUMNS` take the leading number, as in zsh 5.9.
- **`dialectsh-jq`** deletes many keys or paths in one `del` or `delpaths`, and collects many with `pick` or `setpath` in a
  `reduce`, in time that grows with their number, no longer with its square: 40,000 keys took 13 seconds, now under one.
- `dialectsh-jq`: `isnan`, `isinfinite` and `isnormal` are false for what is not a number, and `normals` skips it, as in
  jq 1.8. They ended with an error.
- **Python (experimental)**
  - `pickle` refuses a memo number (PUT, GET) that is not a decimal number; it took the bytes after it as the number.
    The other text operands of protocol 0 are read as CPython reads them: `I010` is 8, a byte that is no digit is a
    `ValueError`, a truncated or too large `\u` escape a `UnicodeDecodeError`.
  - `ast.literal_eval` reads its text with the real parser: lists, tuples, dictionaries, sets, strings, bytes and
    complex numbers work, and `007` or a number of 5,000 digits is a `SyntaxError`, no longer a float.
  - A fault inside one of our native functions raises `SystemError: internal error: ...`, which `except Exception`
    catches, `finally` and `atexit` see, and a test runner reports. It ended the script with a Lua message that no
    `except` could catch. Limits, refusals of a policy and signals still cannot be caught where they could not before.
  - `s[i]`, slices, `len(s)`, and `s.find(x, i)`, `s.startswith(x, i)`, `pattern.match(s, i)` and
    `JSONDecoder.raw_decode(s, i)` in a loop take the same time in a long text as in a short one. Each step walked
    or copied the whole text, so a loop over 64,000 characters took seconds. So does a loop that uses
    two long texts with the same content in turn.
- **SQLite** (`sql { }`, Python's `sqlite3`, Nu)
  - `VACUUM` works, with about as much memory as the database is large. `ATTACH` and `VACUUM INTO` a file are still
    refused, because they open files on their own.
  - A database in WAL mode can be opened, when no other program or connection has it open: dialectsh takes it for itself
    until the connection closes. Otherwise the message is `database is locked`, with the reason. It was
    `unable to open database file` for every such database. Opening one read-only is still refused, with the reason.
  - Python closes the connections that a script left open when it ends, as CPython does.
  - A policy is asked before SQLite removes a journal or a log (an `open` event with mode `>`). A refusal leaves the
    files as they are, and comes before a transaction begins, never in the middle of a commit.
  - Under a policy, a database that is locked is opened, and the first statement waits as long as the script says
    (`timeout`, `busyTimeout`). Opening it waited five seconds and failed.
  - An error, a limit or a signal in a script's collation fails the statement, and nothing the statement did remains. An
    open transaction stays as it was before the statement. SQLite went on with "equal" as the answer: a sort ran to its
    end first, and a `delete`, `update` or `insert or replace` of one row could hit another row or damage an index.
  - On a connection with a collation, the rows that a half-read statement with `returning` has left are read into memory
    before the next statement that writes. Outside a transaction it commits then.
  - A signal that interrupts a statement in a transaction undoes the transaction. Writes and `commit` are now an error
    until `rollback`; what the script wrote next was committed on its own.
  - A backup no longer hangs when its source has uncommitted changes: it is an error.
  - Python: closing the connection from an adapter or from the iterator of `executemany()` raises `ProgrammingError`; it
    ended the script. `close()` also lets go of the file when a statement made with `connection("select ...")` is left.
  - Untrusted and under a policy, `pragma temp_store` with a value is refused: it lifted the size limit of temporary
    tables.
  - Recovery of a transaction over several databases, left behind by another program, removes its super-journal. It
    reported an I/O error once and left the file.
  - A journal is removed from the directory in which the database was opened, also when a link to that directory leads
    elsewhere by then.

## 0.1.3 - 2026-12-23

A small release of fixes. dialectsh builds for Android again, and `wait` returns the right status in containers.

- dialectsh builds with the Android NDK again: `ls -v` used a function that Android's C library lacks.
- **`wait` and trapped signals in `dialectsh-bash`.** `wait`, `wait PID` and `wait -n` return 128 plus the signal's
  number when the job that sends the shell a trapped signal ends at once (a [known issue](#new-known-issues) of 0.1.2).
  The job's own status stays for the next `wait`. With a trap on CHLD as well they return the number of the signal that
  ended the wait, no longer CHLD's (145); so does `wait` in `dialectsh-sh`. Still open: the notice about another job
  that a signal killed can be missing after `wait -n PID`, and after `wait PID` with a trap on CHLD. The statuses are
  right.
- **`diff` and `sdiff`** write their output in large pieces, like GNU's, not a line at a time, with far fewer system
  calls. Where SIGPIPE is ignored (some CI runners and service managers), `diff a b | head -2` no longer prints
  `diff: standard output: Broken pipe` now and then for an output that fits into the pipe (64 KB by default). For a
  larger one the message comes, as from GNU diff.
- `dialectsh --applet awk`, and awk started by its own name, reports the real process in `PROCINFO["pid"]` and
  `PROCINFO["ppid"]` also where the system refuses `unshare` (Docker's default filter).
- Under a memory limit (untrusted code, or a policy's), a command that could not be started for want of memory no longer
  ends with a bare `exit status 126`: the error says why, with `why` `launch`. Where the system refuses `unshare`, a
  command or a stage of a pipeline that finds no memory to start itself still has `why` `exit` and status 125, with the
  reason on its standard error.
- Tests: `t/check.sh` no longer fails over a `zstd` in `/usr/local/bin`, the size of a directory on ext4, an ignored
  SIGPIPE or a refused `unshare`.

## 0.1.2 - 2026-12-22

The bundled utilities are much closer to the GNU tools, shell scripts start and run faster, and several faults that
lost data or passed a policy hook are fixed. Read the first two groups before you update: some things are removed, and
some output and statuses changed.

### Security and policy

- **Python under a policy.** In 0.1.1, under a policy with `R.cooperative = true`, a Python script could start programs
  (`subprocess`, `os.system`, `os.popen`) without the policy hook being asked. Fixed: every start raises the `exec`
  event, which can refuse it (`PermissionError`), answer a status or rewrite its arguments. A policy without that
  setting refused Python scripts in 0.1.1 and still does.
- Python's `os`, `shutil` and `tempfile` now ask the hook about the files they make, change, rename and remove. In 0.1.1
  they raised no event.
- The bundled utilities ask about more of what they do: the directories and links that `cp -r`, `tar -x`, `unzip`, `cpio`
  and `install` make, `touch`, and `mktemp -d`. In 0.1.1 only the files they opened were asked about.
- `watch` under a policy runs its command in dialectsh's own sh, so the hook sees each command in it, not only
  `/bin/sh -c`. A utility written in Lua (`env`, `timeout`) that is started in the background raises one `exec` event, not
  two.
- **`DSH_UNTRUSTED` counts for a nested `sh` or `bash`.** `DSH_UNTRUSTED=1 sh -c ...` inside a script now gives a
  restricted shell, and a bad value is refused (status 2). In 0.1.1 such a shell ran trusted whatever the value. A policy
  with `R.cooperative = true` no longer drops the `1` that a script sets for a nested dialectsh.
- [SECURITY.md](SECURITY.md) is shorter and says only what holds: the hooks and `--untrusted` catch mistakes and are not
  a sandbox. See [Hooks and policy](docs/architecture.md#hooks-and-policy).

### Removed and changed

- **Removed: untrusted level 3** (`--untrusted=3`, `DSH_UNTRUSTED=3`, `R.dshlevel = 3` in a policy), the script in a Lua
  state of its own with a cap of 256 MiB. Asking for it is an error and nothing runs (status 2; 125 from a policy). Use
  `--untrusted`, and limit memory from outside: `ulimit -v`, a cgroup (`systemd-run -p MemoryMax=...`) or a container.
- **Removed: the library write budget** (`R.limits.write` in a policy; 1 GiB by default for untrusted scripts). A command
  in `run { }` could always write past it. A policy that sets it does not load (status 125). Limit writes from outside:
  `ulimit -f`, a disk quota or a file system of a fixed size.
- **Output, messages and statuses of many utilities changed to GNU's.** Scripts that read the old forms may notice:
  `df -P` counts blocks of 1024 bytes, not 512; `tar -tv` and `diff -c` print GNU's columns and dates; `tar` ends with
  status 2 on an error, not 1.
- The binary started under a name it does not know (a link called `foo`) prints `not found` and ends with status 127. It
  ran dialectsh script. Names such as `dialectsh-0.1` still work.
- `ln -r` without `-s` is an error, `mktemp` refuses an absolute template with `-p`, `--tmpdir` or `-t`, and `touch -t`
  refuses a date with a digit missing, all as GNU's.
- dialectsh script: a stored lambda that ends in a `try` where only one body gives a value is refused by `map`, `filter`
  and the other methods that use its value, as the same lambda written inline is. It gave quiet nulls.

### Data loss fixed

- A utility started by its own name (through a link called `unlink`, for example) read `--help` as an operand:
  `unlink --help` removed a file of that name, and `yes --help` printed it for ever. The bundled utilities now answer
  `--help` and `--version` before they do anything, as GNU's do.
- `cpio -i` wrote members named `../file` outside the directory. It strips the leading `../` and says so.
- `dos2unix -n IN OUT` and `unix2dos -n` converted IN in place and made no OUT.
- `cp FILE FIFO` with no reader waiting returned at once with status 0, and the data was lost. It waits for the reader.
- `cp -R dir/sub/.. target` copied into the parent of `target` and could overwrite files there.
- `ln -f a/x b/x dir` replaced the link it had just made. It now refuses the second one.
- `rm -ri` asked twice about an empty directory, so the second answer in a prepared list went to the wrong question.
- `mkdir -m =rx` ignored the umask, so others could read a directory that GNU `mkdir` keeps private.
- `gzip` and `sed -i` write the new file beside the old one and put it in place only when it is complete. When that
  fails, the old file stays or is put back.

### GNU compatibility of the utilities

- The utilities are compared with Debian 13's GNU tools on 3,098 recorded cases: output, messages, statuses and, for
  most, the files left behind. 104 are known differences, each marked in the case files; the others match.
- `grep`, `sed`, `diff`, `cmp`, `diff3`, `sdiff` and `patch`: GNU's option parsing, messages and statuses, and most
  missing options. `diff` is built in; 0.1.1 needed the system's. It refuses `-l`,
  `--ignore-file-name-case`, and `-B` and `-I` side by side (`-y`, `sdiff`).
  `patch` applies context, normal and git diffs (with renames, copies and modes), uses fuzz and offsets, and writes
  `.rej` files.
- **New built-in utilities:** `bzip2`, `bunzip2`, `b2sum`, `column`, `csplit`, `diff3`, `envsubst`, `fmt`, `getent`,
  `locale`, `pr`, `sdiff`, `stdbuf`, `tput` and `who`. In sh, make and dialectsh script they work without the
  system's programs. bash and zsh mode want the name on `PATH`, as those shells do; a link to dialectsh will do.
- `ls`, `cp`, `sort`, `date`, `stat`, `du`, `df`, `od`, `tail`, `head`, `wc`, `cut`, `split`, `install` and the other
  coreutils: many GNU options that went to the system's program, or failed without one. Among them are backups (`cp -b`,
  `mv -b`, `ln -b`, `install -b`), `tail --follow=name --pid`, `ls --quoting-style`, `stat --printf`, `df --output`,
  `du --exclude`, `sort --sort`, the checksum tools' `--tag`, and more date forms (`date -d '10:30 pm'`).
- `tar`: appending and updating (`-r`, `-u`), `--format`, `--remove-files`, `--exclude-vcs`, `--same-owner` and others;
  archives padded as GNU's; `tar -cj` without a system `bzip2`.
- `tar` extracts sparse files in GNU's PAX formats 0.0 and 0.1, from a file or a pipe; 0.1.1 refused them. It checks the
  map of the file before it writes anything.
- `find -ls`, `-daystart`, `-anewer` and `-cnewer`; `xargs -d`, with GNU's statuses; and the format language
  of `hexdump -e`.
- `awk` has more of gawk: arrays of arrays, two-way pipes (`|&`), indirect calls, `RS='\0'`, `gensub`,
  and pretty-printing with `-o`.
- `seq` counts whole numbers of any size exactly. It repeated one number for ever past 2^64.
- Several [known issues](#known-issues) of 0.1.0 are gone, among them: `cp -T` onto an empty directory, `cpio -p`,
  `tar rf` without a dash, `split` past 676 parts and on a pipe, `stat -c %W`, `sed`'s `F`, and `grep`'s `--` between
  files.

### Shells

- **sh and bash** pass many more cases of the public suites (table below): in sh, `set -A` arrays, `${v:offset:length}`,
  `function`, `let`, `read -n`, `-d` and `-t`, and `printf '\x41'`; in bash, arrays, name references, `globstar`
  and readonly variables.
- **bash prompt.** With a slow `PROMPT_COMMAND` and text typed meanwhile, a prompt of several lines was drawn twice.
  An unchanged prompt is now drawn again only after Ctrl-L, a resize, a signal or a new read.
- `disown` works in sh too. `DIALECTSH_EXIT_JOBS=wait` makes an sh or bash script wait for its `&` jobs when it ends; the
  default stays `leave`, as in other shells. See
  [when a script ends with jobs running](docs/ENVIRONMENT.md#when-a-script-ends-with-jobs-running).
- `bash -r` and `set -r` give bash's restricted shell in part, for compatibility only; it does not confine anything. `DIALECTSH_SH=bash` runs `sh` as
  bash in POSIX mode.
- Scripts on a file system mounted `noexec` run through the interpreter in their `#!` line.
- **At the prompt:** basic vi keys in bash (`set -o vi`, or `.inputrc`), completion of processes for `kill`, of files after
  `NAME=` and `--file=`, and of jobs; Alt-e edits the line in `$EDITOR`; the cursor moves correctly over wide and
  accented text; the history file is trimmed to `DSH_HISTSIZE` entries.
- **zsh:** 608 of 711 files from oh-my-zsh, pure, zsh-defer and the zsh-users plugins behave as in zsh when sourced; 98 of
  the others need interactive zsh and are refused with a message. New are `colors`, `zstat`, `zparseopts -M`, and the
  prompt escapes for bold and underline.
- **make:** `-O` (`--output-sync`), `-W`, `--trace`, `--debug` and `--shuffle`, archive members (`lib.a(x.o)`) and
  `.EXTRA_PREREQS`. `make -j` prints each recipe line before it runs.
- **jq** matches all 629 recorded cases.

### Python (experimental)

- **Tar archives are extracted safely by default,** a deliberate difference from Python 3.13. Without a filter,
  `tarfile` and `shutil.unpack_archive` use the `data` filter and give no warning, as Python 3.14 does. For an archive you
  trust, pass `filter="tar"` or `filter="fully_trusted"`. Links and FIFOs are now extracted, which 0.1.1 refused.
- New modules: `bz2`, `lzma`, `ctypes` (Python-owned buffers only), `pwd` and `resource`; `asyncio.Future`; `os.link`,
  `os.mkfifo`, `os.mknod` and `os.chown`. `tarfile` reads and writes `.tar.bz2` and `.tar.xz`.
- The codecs for Chinese, Japanese and Korean text (Shift JIS, EUC-JP, GBK, GB18030, Big5, EUC-KR and others), loaded on
  first use.
- Exceptions keep their arguments when they are pickled.
- The REPL uses the shell's line editor: history, Ctrl-R and completion. Error output follows CPython's more closely:
  position markers in tracebacks, syntax errors with their source line, qualified exception names.
- Of the tests in 57 modules of CPython 3.13's `Lib/test`, 13,260 pass, 160 fail, 128 end with an error and 1,590 are
  skipped. 19 of the failures come from the safe tar default.
- It takes about 4.9 times as long as CPython 3.13 over 16 small workloads. The
  [Python page](docs/frontends/python.md) has the table.

### dialectsh script

- `trim`, `trimStart` and `trimEnd` take the characters to remove, `split` takes `limit`, and lists and maps have
  `lastOrNull`, `mapKeys` and `putAll`, as in Kotlin.
- Errors in CSV, JSON and SQL name the line of the data or the statement, and more messages say what to write instead
  of a shell habit (`cd`, `source`, `type` in `run { }`).
- A long line in CSV or JSON Lines, a long run of blank lines and long single-line JSON are read in linear time.
- `File.glob` counts characters, not bytes, for `?`, and a glob that starts with an escaped dot finds hidden files.
- `val x = a and b` (and `or`, `shl`, `shr`, `ushr`, `xor`) gets the hint that an argument already got.
- Eighteen tested example scripts are in `proto/examples/scripts/`.

### Speed

Measured against the 0.1.1 release build on one machine, interleaved, medians of five runs on a busy host:

- **Start-up:** `dialectsh-sh -c true` takes 1.8 ms (0.1.1: 6.6 ms), `dialectsh-bash -c true` 3.3 ms (13.4 ms) and
  `dialectsh -c 'println(1)'` 4.0 ms (20.1 ms). dash takes 0.2 ms and bash 0.5 ms there.
- **Loops:** shell loops with arithmetic, function calls and string expansions run 1.7 to 2.2 times faster in sh and 2.0
  to 3.7 times faster in bash. They still take 1.2 to 1.8 times as long as GNU bash in sh, and 1.8 to 2.7 times in bash.
- Command substitutions, subshells and short pipelines cost about what they did in 0.1.1.
- Globs with many matches are checked in time linear in their number.
- See [what it costs and what it saves](docs/architecture.md#what-it-costs-and-what-it-saves) for the figures against dash
  and bash.

### Compatibility suites

Cases that match, 0.1.1 against 0.1.2, both release builds on one openSUSE Tumbleweed host with the
[compatibility repository](https://github.com/dialectsh/dialectsh-tests):

| Suite | Cases | 0.1.1 | 0.1.2 |
| --- | ---: | ---: | ---: |
| POSIX sh (FreeBSD, Oils, mksh) | 2,213 | 1,774 | 2,038 |
| busybox ash | 357 | 276 | 324 |
| bash's own tests | 83 | 47 | 67 |
| zsh's own tests | 2,110 | 779 | 1,314 |
| GNU make's own tests | 136 | 72 | 131 |
| gawk programs | 608 | 279 | 583 |
| jq | 629 | 595 | 629 |
| tar archives from libarchive | 70 | 38 | 69 |
| tar archives from Go | 43 | 27 | 39 |

The zsh reference itself passes 1,387 of its cases in this harness.

### Build and install

- `install.sh` installs a release binary with its `dialectsh-NAME` links. `dialectsh --list-frontends` prints the names.
- **Hardened builds:** `DSH_HARDEN=1 ./build.sh` adds fortified C library calls, zeroed locals, stack protection, CET or
  PAC/BTI and a position-independent executable. It is off by default. Shell loops ran 5 to 7% slower with it, other work
  about the same. See [docs/hardening.md](docs/hardening.md).
- **Sanitizer builds:** `DSH_SANITIZE=address,undefined ./build.sh`, and `t/sancheck.sh` runs the test suites on one.
- For embedding: `DSH_DEFAULT_PATH`, `DSH_SH=bash` and `DSH_EXIT_JOBS` set the first `PATH`, the language of `sh` and the
  end of scripts with running jobs at build time. See [docs/ENVIRONMENT.md](docs/ENVIRONMENT.md#build-settings-for-embedded-shells).
- The build no longer fails on the size of the binary; it reports the sizes. A copied development build says where its
  library is and how to fix it.
- `t/check.sh` runs its suites in parallel (`-j N`).

### Android

Android builds are still not tested on a device. A static x86_64 build that ran on an ordinary Linux kernel showed these
faults, which are fixed:

- `grep`, `md5sum -c` and `date -f` reported a read error at the end of an empty file.
- Character classes, case and widths outside ASCII did not work in static builds (`grep -i`, `[[:alpha:]]`, `${x^^}`,
  `ls -C`).
- `seq 0.3 -0.1 0` ended in `-0.0`.

### New known issues

The [known issues](#known-issues) of 0.1.0 that are not named above still hold. Two are new:

- In `dialectsh-bash`, `wait PID` can return 0 instead of 128 plus the signal's number when the job itself sends the
  shell a trapped signal and ends at once, and the notice about another killed job can be missing. `wait` and `wait -n`
  can do the same. The trap still runs. It is rare on an idle machine, but where the system refuses `unshare`, as in a
  container under Docker's default filter, it can be most runs (20 of 25 in one with 2 CPUs). The
  status is fixed in 0.1.3; the notice only in part.
- dialectsh script on musl (Alpine): `glob("dir/\\.x*")`, with the leading dot escaped, finds nothing. Write
  `glob("dir/.x*")`.

## 0.1.1 - 2026-12-20

- **Applets closer to GNU.** A differential run of the bundled utilities against GNU coreutils, findutils, grep and
  sed (about 1,300 cases) fixed these. `cat -n`, `-b` and `-s`, `xargs -L N` (`-l`, `--max-lines`) and
  `du --max-depth=N` no longer run the host's program, or fail where there is none. `env echo --`, `xargs echo --`
  and other calls that reach the `echo` utility print the `--`, as GNU echo. `tr` with one string and no `-d` or
  `-s` is an error (status 1), not a copy of its input. `ln -v` reports on standard output. `nl` ends a last line
  that has no newline with one. `date -d` and `touch -d` read `01/02/2020` and `01/02/20` month first, as GNU date
  (the first was refused, the second gave the year 1).
- **The Python frontend ships, experimental.** `dialectsh-python` (or `dialectsh --dialect python`) runs a subset of
  Python 3.13 on the shared runtime, with a standard library written in Lua for dialectsh; it was development-only
  before. A release build embeds it, and a script loads only the modules it imports: `dialectsh -c` without Python
  reads no Python file. Threads and asyncio are provisional, it is slower than CPython, and C extensions do not
  load (`orjson`, `ujson`, `psutil` and `charset_normalizer` have replacements of our own). It is refused under
  `--untrusted`, and no `python` compatibility name is made. See [docs/frontends/python.md](docs/frontends/python.md).
  `t/check.sh` runs its smoke and syntax suites, and CI also compares it with CPython 3.13.
- **Python at the prompt.** With no script, command or module, `dialectsh-python` prompts with `>>>` on a
  terminal and `...` for a continuation line. Use `-i` to get the prompt on a pipe too.
- **Python generator cleanup.** When a `for` loop calls a generator function or method directly, leaving
  the loop early closes the generator and runs its `finally` blocks before the next statement. A loop over
  a saved iterator leaves it open. At shutdown, suspended generators close in reverse order of creation.
- **Python libraries.** `codecs` provides incremental encoders and decoders, stream readers and writers,
  and transcoding streams. An installed `charset_normalizer` 3.5.3 now imports and runs its Python code.
  Tests from CPython's `Lib/test` drive fixes in `xml.etree`, `pickle`, `email`, `configparser`, `csv`, `json`,
  `decimal`, `datetime` and `statistics`.
- **Sockets.** The core has server sockets (TCP over IPv4 and IPv6 and Unix stream: bind, listen, accept, socket
  options, shutdown) and datagram sockets (UDP over IPv4 and IPv6 and Unix datagram: send, receive, sendto,
  recvfrom). They are refused under `--untrusted` and under a policy. The Python frontend uses them for `socket`,
  `socketserver` (UDPServer too), `http.server` and logging's network handlers; a blocked socket wait or `sleep`
  is interrupted by Ctrl-C.
- **SQLite callbacks.** A database can call back into the script: functions, aggregates and window functions,
  collations, an authorizer, a progress handler and a trace, and online backup to another database, in dialectsh
  script and in Python's `sqlite3` (`create_function`, `create_aggregate`, `create_window_function`,
  `create_collation`, `set_authorizer`, `set_progress_handler`, `set_trace_callback`, `backup`). A callback cannot
  use its own connection while it runs. SQLite also refuses a callback's attempt to close the cursor
  fetching the current row, which could free memory still in use.
  Under `--untrusted` the built-in authorizer still decides first.
  See [SQLite callbacks and backup](docs/library.md#sqlite-callbacks-and-backup).
- **Extended glob patterns** (`*(a)`, `!(x)`, `@(a|b)`) match in one pass
  without exponential backtracking or stack overflow on a million characters. A pattern past the nesting
  or work limit gives an error with status 2.
- **Deep directory trees.** `rm -r`, `du`, `find`, `chmod -R`, `cp -r` and `ls -R` work at a depth of 10,000 and
  past `PATH_MAX`, holding at most 16 directory descriptors; a directory moved during the walk stops it with
  status 1. `find -L` through deeply nested links no longer crashes. `cp` retries entries that hit the descriptor
  limit.
- **Crashes.** A crash in C code (SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGABRT) prints the builtin or applet and the
  strand it happened in before the shell exits.
- **Stopping jobs.** A process strand that receives a termination signal passes it to its children and
  kills any still running after two seconds. A hang-up leaves the children running.
- **Diagnostics.** dialectsh script errors show `FILE:LINE:COLUMN` and the source line with a caret under
  the error. Syntax errors say "expected X, found Y". Ten diagnostic codes include a suggested fix.
- **Interactive.** `cd` completes and highlights directories, completion handles directory names with blanks, `$HO<Tab>`
  offers environment names, a paste of several commands runs them all, sh and bash complete quoted paths, job
  notices name the job (`[1] PID`, Stopped, Done, Exit), and `$-` contains `m`.
  At the sh and dialectsh prompts, the `history` builtin and `fc -l` list previous commands. Finished jobs
  leave the `jobs` list. The completion menu shows matches in columns and pages through long lists. The
  editor redraws input that takes up more rows than the terminal has.
- **File utilities.** `cp -v`, `mv -v` and `rm -v` report their work in GNU's format. For a missing file
  `X`, `chmod`, `chown` and `chgrp` report `cannot access 'X'`.
- **Command-line errors.** Errors raised with a value other than a string no longer print `main: (null)`.
  When `--help` or `--version` writes to a closed pipe, dialectsh exits quietly with status 141.
- **zsh.** Fifteen fixes for installed zsh functions cover `<a-b>` numeric patterns, `1+=value`, `#`
  in patterns, multi-word patterns `(x *)`, `case ($x)`, the order of redirections for assignment errors, `(z)`
  splitting and the `:s` glob qualifier.
- **bash.** `help` lists the options of `hash`, `pushd`, `popd` and `dirs`; `LINENO` is right inside multi-line
  command substitutions.
- **Robustness from fuzzing.** Brace expansion stops at 100,000 words; an empty jq program under `--check`, `!!`
  after a multi-command `run` block, a zsh command name with a NUL and `strftime`'s `%N` no longer fail internally.
- **Debian and root.** `ulimit -Sn unlimited` as root fails with EINVAL as in bash, and `exec` of a directory
  names its full path.
- **Faster under a policy.** The policy check on opening a file costs about 1.1 ms, down from 4.1 ms (`ps` under a
  policy is 3.5 times faster).
- **Memory.** Function bodies compiled by `eval` are cached up to 512 per state instead of piling up.
- **Builds.** Release builds are reproducible: the same commit and toolchain give a byte-identical binary in any
  directory (glibc, Alpine, clang); `sh t/repro.sh` checks it. The build works with Alpine 3.25's fortify-headers 3.
  README gains clone and install steps and rows for Fedora 45, Alpine 3.25 and Arch Linux.
- **Tests.** `t/check.sh` runs 25 suites. They cover every frontend through every entry point, trusted
  and untrusted, as well as crash reports, sockets, bash job control and Python smoke and syntax tests.
- **awk's output pipes.** `print | "command"` to a command that has already exited (`true`, `head -1` after its
  line) no longer kills awk with `SIGPIPE` (status 141; in a dialectsh script the whole script stopped). It is a
  write error, as in gawk: awk reports `write error on command` and exits 2. Writing to awk's standard output after
  the reader has gone still ends it with `SIGPIPE`.
- **Fewer hand-overs to the host's programs.** These no longer run the host's program of the same name (they
  failed where none is installed, as on Alpine): `cat -A`, `-E`, `-T` and their long forms, with GNU's output byte
  for byte (M- and ^ notation, `^M$` for a CR before a newline); `cat -e` and `-t` now also show nonprinting
  characters, as GNU's and BSD's do (`-vE`, `-vT`). `grep --label=NAME` names standard input, and under `-P` a bad
  `-A`, `-B`, `-C` or `-m` value is GNU's message and status 2. `date` refuses an option GNU date lacks too, such
  as toybox's `-D`, with GNU's message and status 1. In bash mode the `ps` front takes `--ppid LIST`,
  the `pgid` and `stat` columns and `-o pid=,comm=` (one empty header each, as procps 4). `grep -r PATTERN -`
  exits 0 on a match (it was 2). The fallback allowlist is down from 12 entries to 5.
- **Defaults and null.** A parameter's default now applies only when the argument is left out, as in Kotlin and
  Python. An explicit `null` is passed: for `fun f(t: Int? = 30) = t`, `f(null)` gives null, where it gave 30, and
  `f(1, null, 9)` passes null for the middle parameter. Leaving out trailing arguments and skipping by name
  (`f(1, c = 9)`) still select the defaults, and a default is no longer evaluated for a given null. `P(null)` now
  agrees with `p.copy(x = null)`. The same holds when a library method calls the function: `[null].map(f)` passes
  null where it gave the default. A parameter with a non-null type and a default (`t: Int = 30`) refuses a null: a
  load-time error (D33) for a literal `null`, else a run-time error with the same text. **Quiet change:** a
  forwarder such as `fun h(y = null) = f(y)` now gives `f` a null instead of selecting `f`'s default, with no
  message; write `f(y ?: "d")`, or give `f` a `null` default and write `x ?: "d"` inside it. Options of library and
  prelude functions keep treating null as absent (`joinToString(separator = null)`). See
  [functions](docs/tour.md#functions).
- **Transliteration.** iconv `//TRANSLIT` uses one built-in table in every locale and on every C library, musl
  and static builds included (musl had no `//TRANSLIT`): `café` gives `cafe` under `LC_ALL=C` too (glibc: `caf?`),
  accents go as Python's NFKD idiom drops them, `ä` is never `ae`, `ß` is `ss`, `€` `EUR`, `½` `1/2` (after a digit with a blank, `1½` `1 1/2`, never the number `11/2`), `≠` `!=`, `①`
  `(1)`, `™` `(TM)`, Greek and Cyrillic are romanized, and a character with no ASCII form (CJK, emoji) gives `?` with
  status 0. New in dialectsh script: `s.toAscii()` with the same table, and `s.toAscii("")` drops what has no ASCII
  form. The table is generated from Unicode 17.0.0 and anyascii 0.3.3 (ISC); a build with `DSH_LOCALE=0` keeps only a
  small fallback (accents of U+00C0 to U+017F and combining marks).
- **SIGPIPE.** When `SIGPIPE` was ignored as the shell started (systemd's default, Python's `os.system`,
  `env --ignore-signal=PIPE`), `echo`, `printf` and other builtins of the top-level shell that write to a closed
  pipe fail with `write error: Broken pipe` and status 1, and the script goes on, as in bash. The shell died with
  status 141, printed nothing and skipped the rest of the script after its `EXIT` trap. At the prompt, `trap - PIPE`
  keeps such an inherited ignore, as bash does for the programs it starts (interactive bash itself dies on its own
  write); it reset `PIPE` to its default. See
  [sh](docs/frontends/sh.md).
- **date -R and --rfc-3339.** The bundled `date` has `-R` (`--rfc-email`, `Fri, 18 Dec 2026 21:04:05 +0100`) and
  `--rfc-3339=date|seconds|ns` (`2026-12-18 21:04:05+01:00`), and `-I` takes GNU's names (`-Ihours`,
  `--iso-8601=ns`, or a prefix), always with English names and byte for byte as GNU date, with `-u`, `-d`, `-r` and
  `TZ`. They used to run the host's `date`, and failed where there is none (Alpine, minimal containers). The last
  of `-I`, `-R` and `--rfc-3339` wins; one of them with `+FORMAT`, or a bad or ambiguous argument, is GNU's error
  and status 1. A year before 1000 keeps GNU's four digits in these, `%Y`, `%C` and `%F` (`0001-01-01`).
- **date sets the clock only when asked, as GNU date.** The operand that sets the clock is `MMDDhhmm[[CC]YY][.ss]`
  only; with `-d` or `-r` an operand must be a `+FORMAT`, and `-s` with them is refused, with GNU's messages and
  status 1. Run with the privilege to set the clock, `date -I hours` (for `-Ihours`), `date tomorrow` or
  `date -d @0 hours` set it an hour or a day ahead, where GNU date refuses them.
- **Dates follow LC_TIME.** On glibc, `date` (month and day names, `%c %x %X %r %p`, and the default format from the
  locale, as GNU date), the month names of `ls -l` (padded to one width, as GNU ls: on the left for a name that starts with a digit, ` 3月`) and awk's `strftime()` follow
  `LC_TIME` (or `LC_ALL`, else `LANG`), as GNU date, GNU ls, gawk and dialectsh's own `printf %()T` and `sort -M` do.
  They printed English in every locale. `C`, `POSIX` and a locale that is not installed still give English names,
  and parsing (`date -d`, `touch -d`) and `date -I` stay locale-free. musl and Bionic builds keep
  English names. awk's `strftime()` without arguments now uses gawk's format, `%a %b %e %H:%M:%S %Z %Y` (it was
  `%c`, without the zone).
- **Command line.** `--version` and `DIALECTSH_VERSION` give the whole version, `0.1.1`, not `0.1`. An unknown long
  option (`dialectsh --nonsense`) is refused as `--nonsense: invalid option` with the usage, status 2, as bash does;
  it was read as a string of short options (`set: Illegal option -d`). An option refused before `--version` or
  `--help` fails the start with status 2 (`dialectsh -Z --version`), as bash does. `--version` and `--help` after
  `--dialect NAME` answer for NAME under the old name `dsh` too. `--untrusted` before `--dialect NAME` selects the
  frontend as a leading `--dialect` does (`dialectsh --untrusted --dialect just --list` was refused as an unknown
  option; just now refuses to run untrusted). `-c --dialect=NAME` is read as `-c --dialect NAME`.
- **Numbers.** A Rational is now always a numerator and a denominator of 64 bits each (the packed small form, left
  in 0.1.0 by accident, is gone). Int widens from 63 to 64 bits (−2^63 to 2^63 − 1): results between 2^62 and 2^63
  that raised an overflow now succeed, and JSON, YAML, TOML, SQL and command-line integers in that range are read.
  Overflow is still an error, never a wrap or a Double; −2^63 has no fraction form, so an exact result that needs
  it as a numerator raises an overflow. Fraction-heavy arithmetic is somewhat slower.
- **Grouping and commands in lambdas.** Parentheses no longer decide whether a command block is a statement or a
  value. `(run { … })` as a statement, or as the last line of a lambda, captured the output and dropped it without a
  word (`[1].map { (run { echo hi }) }` gave `[hi]`, `(run { echo hi })` alone printed nothing); both are now
  load-time errors (D29) that name `run { … }.text()`. A `try` whose bodies all end in a command, and `let` whose
  value is used (`val v = x.let { run { … } }`), at the end of a lambda are D29 as `map { run { … } }` already was;
  `x?.let { run { … } }` as a statement and `also` are unchanged. A lambda kept in a value that ends in a command
  (`val f = { run { … } }; xs.map(f)`) gave `[null]` after running the command; `map`, `filter` and the other
  methods that use the value now refuse it before the first call, and a declared type `() -> String` refuses it
  when it is assigned. The load-time and the run-time check read one list of those methods, which now has
  `joinToString`, `associate`, `distinctBy`, the comparators `sortWith` and `sortedWith`, and a regex `replace`
  with a function; `let` and `ifEmpty` refuse it where their own value is used, also when a lambda kept in a value
  ends in `it.let(f)` with such an `f`. `(if …)`, `(when …)` and `(try …)` alone on a line are the statement, so their
  commands run (the output was captured and dropped), and a command block as a condition is D29 in parentheses
  and in an `if` used as a value too. See [commands](docs/tour.md#commands).
- **Text and numbers.** In dialectsh script, text that reads as a number `+` a number is an error for a string
  literal too: `"10" + 5` gave `105` and is now the error that `val s = "10"; s + 5` already was. Text whose number
  is too large or small to keep exactly now counts as a number: `"1e20" + 1` gave `1e201` and `"1e-400" == 0` was
  false; both are errors that name `s.toDouble()`. Whether text reads as a number is decided in time linear in its
  length. See [text is not a number](docs/tour.md#text-is-not-a-number).
- **Platforms.** dialectsh builds and passes its checks with musl libc (Alpine 3.21 and 3.22, gcc and clang);
  `./build.sh -static` there gives a static binary that also runs on glibc systems. The static binary resolves host
  names with musl's resolver (`/etc/hosts` and `/etc/resolv.conf`), not the system's NSS modules, so names known only
  to systemd-resolved's `nss-resolve`, mDNS, LDAP or NIS do not resolve. What else differs on musl is listed under
  [supported platforms](docs/architecture.md#supported-platforms).
- **Android (Bionic):** dialectsh compiles and links with the Android NDK for x86_64 and aarch64 at API level 30
  (PIE and static); it has not been run on Android. CI checks that it builds (compile only). See
  [supported platforms](docs/architecture.md#supported-platforms).
- **Maths.** `exp`, `ln`/`log`, `log2`, `log10`, `sin`, `cos`, `tan`, `asin`, `acos`, `atan`, `atan2`, `cbrt` and
  `pow` (with a Double) are now correctly rounded (CORE-MATH, MIT) in dialectsh script's `math.*`, `ln` and `pow`, in
  Lua's `math` and `^` in every frontend, and in awk's `exp`, `log`, `sin`, `cos`, `atan2` and `^` (but for a whole
  exponent of 0 or more, which awk multiplies out), so they print the same digits on every C library: musl's results
  had differed from glibc's in up to 18% of `atan2` results. `math.sqrt` is exact as before; `math.hypot` keeps its
  own formula and is not correctly rounded (`math.hypot(1, 5)` is 5.099019513592785, one unit above √26). This is a
  one-off change on glibc too: about 0.1% of results differ in the last digit from earlier glibc output, `log10` about
  1.7%. `math.cbrt` was `pow(x, 1/3)` with a fix-up and now differs in the last digit for most inputs (exact cubes
  stay whole). A NaN made by an invalid operation (`sin` of infinity, `asin(2)`, `log` of a negative number) may
  change sign, now the same on every C library. awk's `2 ^ -1074` and other exact results below the normal range now
  print the number instead of "pow result out of range"; an inexact one still reports it. jq's maths is unchanged: jq
  follows the C library, as jq does. A build whose compiler lacks `__int128` (tcc) keeps the C library's maths and
  says so.
- **Fixed:** on a C library without `REG_STARTEND` (musl), `grep -o`, `grep -w` and a second match on a line no
  longer loop forever.
- **CI** also builds and checks in containers: Alpine 3.22 (musl; development, release and static builds, and name
  resolution by the static build), Ubuntu 22.04 (glibc 2.35, the documented minimum) and openSUSE Tumbleweed.

## 0.1.0 - 2026-12-14

The first public release: an experiment in a shell that does its own work in one process, on threads. Everything in it is **experimental**. It is a
research prototype for Linux x86_64 with glibc, built from source; it is not a drop-in replacement for any tool it
imitates, and it is not a sandbox (see [SECURITY.md](SECURITY.md)).

- **One process, native threads.** Subshells, pipeline stages, `$(…)` and most bundled utilities run as threads with
  their own file descriptor table and working directory, joined by ordinary kernel pipes. External programs and
  background jobs (`&`) are real processes.
- **One runtime, ten languages.** Every language but jq is a frontend that compiles to Lua (`--dump` shows the
  result, except in zsh); jq is an interpreter written in Lua. The
  same binary runs, by the name it is started under:
  - `dialectsh`: dialectsh script, a new language with Kotlin's syntax, exact numbers, lists, maps and data
    classes, in which commands, SQL, regular expressions, jq and awk live in blocks and take script values as
    arguments, never as text;
  - `dialectsh-sh` (POSIX sh), `dialectsh-bash` (bash 5.3), `dialectsh-zsh` (zsh 5.9 scripts),
    `dialectsh-nu` (a subset of Nushell 0.117);
  - `dialectsh-make` (GNU make 4.4.1), `dialectsh-just` (a subset of just 1.59), `dialectsh-ninja` (ninja 1.13),
    `dialectsh-task` (a subset of go-task 3);
  - `dialectsh-jq` (jq 1.8).
- **Refuse rather than guess.** Outside each frontend's supported subset, the aim is a message saying what is not
  supported, before anything runs where possible. Each frontend's page lists its refusals, its known differences
  and its measured compatibility: [docs/frontends/](docs/frontends/README.md).
- **Bundled utilities** from toybox and onetrue-awk, plus utilities written in Lua, can run in-process.
  Without a policy, the runtime passes options it recognizes as unsupported to the next program of that name
  on `PATH`. Under a policy these calls fail with status 2 by default (see [docs/architecture.md](docs/architecture.md)).
- **Policy hooks** (`DSH_POLICY`): the commands of every language reach the same hooks after expansion, for audit
  logs. They are not a dry run (a redirection has already opened its file) and not a security boundary.
- **Interactive prompts** for dialectsh script, sh and bash, with a line editor, completion and history. zsh and nu
  run scripts only.
- **Builds** with only a POSIX sh and a C11 compiler: a development build that reads its Lua runtime from disk, and
  a release build that carries it inside one executable.

Known limits of 0.1, measured: startup, shell arithmetic loops and bulk text processing with the bundled utilities
are slower than in dash and bash; in `dialectsh-sh`, command substitutions and short pipelines are faster than in both,
and `while read` over a regular file was faster than bash in a later run on a host without dash. See
[What it costs and what it saves](docs/architecture.md#what-it-costs-and-what-it-saves) and
[Supported platforms](docs/architecture.md#supported-platforms).

### Known issues

**sh and bash**

- In `dialectsh-sh`, `$?` is replaced by the status of a command substitution expanded earlier in the same command (`test -x f; printf "%s %s" "$(basename f)" "$?"`). Save `rc=$?` first.
- In `dialectsh-sh`, `VAR=x cmd` for an external command does not stop at a read-only `VAR`, and a guarded `. file || exit` suppresses `set -e` inside the sourced file.
- In `dialectsh-sh`, `set -n` inside a script stops only the lines after it: commands later on the same line, in the rest of the same compound command (a loop or `if`) or in the rest of a function still run. In an interactive `dialectsh-sh`, `set -n` stops every later command, `set +n` included; bash and dash ignore it there. Use `sh -n file` to check syntax.
- In `dialectsh-sh`, `?` and `*` in `${x#…}`, `${x%…}` and the other pattern removals count bytes, not characters, so `${x%?}` on `café` leaves a broken byte; a multi-byte `IFS` character joins `"$*"` with only its first byte; and `"${@#pat}"` in an assignment or a redirection joins the trimmed words with a space where bash uses the first `IFS` character (the same as with the default `IFS`). `dialectsh-bash` handles all three like bash: run such scripts with bash.
- In `dialectsh-sh`, an EXIT trap set inside a function called as `VAR=x func` sees the caller's value of `VAR`, not the temporary one.
- In `dialectsh-bash`, EXIT trap output from a background pipeline stage, a timed or negated background group, or an exit inside a nested redirected group can go into the pipe or outside the intended log. Redirect the trap explicitly.
- In `dialectsh-bash`, a background reader (timed, nested, or reading `<&0`) can consume its caller's input, including rows of a redirected `while read` loop. Redirect it from `/dev/null`.
- In `dialectsh-bash`, a process substitution in a negated background command can read empty input. Pass the input file explicitly.
- In `dialectsh-bash`, a later process substitution can discard the saved status of an earlier `$!`; a CHLD trap for an external command that follows a pipeline can see that pipeline's `PIPESTATUS` (`false | true; /bin/sh -c 'exit 7'` shows `1 0`; read `$?` in the trap); and with `lastpipe` and `pipefail`, a background pipeline ending in a function that calls `exec` can hide a producer failure from `wait`.
- In `dialectsh-bash`, `GLOBIGNORE` matches path by path: `a/*` does not ignore `a/build/f.log`, where bash's `*` crosses `/`, and `a` ignores everything under `a`. With `nocaseglob` it can miss accented names that differ in case. Spell out the paths to ignore.
- In `dialectsh-bash` with `globstar` enabled, `./**/` omits the starting directory `./`.
- In `dialectsh-bash`, `( [[ a -ef b ]] >a )` inside a subshell does not see a symlink `b` to `/dev/stdout` as the same file.
- In `dialectsh-bash`, a cached relative link to dialectsh can hide a local wrapper after `cd`. Run `hash -r`.
- In `dialectsh-sh` and `dialectsh-bash`, `jobs` can omit the output file of a stopped `command grep`.
- In interactive `dialectsh-sh` and `dialectsh-bash`, Ctrl-Z does not stop a foreground pipeline such as `sleep 20 | cat`; Ctrl-C ends it.
- In `dialectsh-bash`, a CHLD trap can fire once more than in bash for an earlier background subshell.

**Interactive prompts**

- In interactive `dialectsh-bash`, resizing the window can move recent output into scrollback. Background jobs
  can start and finish without a notice.
- In `dialectsh-bash`, recalling a command can turn a newline inside a quoted argument into `;` followed by a space.
- In `dialectsh-bash`, replaying a paste that contains a `:p` history preview can repeat only the trailing command, and a failed history substitution can discard later commands in the same paste.
- In `dialectsh-bash`, Ctrl-O can lose the following entry after you edit a recalled command, browse history and return to the draft.
- In `dialectsh-bash`, Ctrl-Z can leave `grep -P hi /dev/stdin >one` reading the next command line. Use `-` for stdin.
- At the dialectsh prompt, a trailing backslash does not continue the line.
- With `TERM=dumb`, the line editor still sends cursor and bracketed-paste escape sequences.

**dialectsh script**

- In `mapAsync`, a bare `run { … }` prints its output and returns `null`. End it with `.text()` to collect the output.
- An unawaited `async` assertion inside a dialectsh test can fail while the suite passes. Call `.await()` in the test.
- The default atomic `writeText()` replaces the file created by `File.createTemp()`. Call `deleteOnExit()` after
  the final write to register the replacement for cleanup.
- `copyRecursively(overwrite=true)` can wait for a reader or send data into an existing destination FIFO. Use a fresh destination directory.
- A document map's `copy()` shares nested values with the original.
- Plain `glob()` can miss multibyte names with `?` or bracket patterns. For example, `glob("?.c")` can miss
  `é.c` where `File(".").glob("?.c")` finds it.
- `Table.fromJsonLines` refuses an integer past 63 bits, as `parseJson` does (quote large IDs as strings), and it and `jsonLinesStream()` reject a leading UTF-8 BOM that `parseJsonLines()` accepts (strip it first).
- `yamlSet` can remove a later comment from a value such as `Graduation, '24` after a list dash and a block marker on separate lines.
- `parseYaml()` can drop text after a ` #` inside a quoted value that spans lines in a flow list or map (`[...]`, `{...}`). Use a block list or keep the quoted value on one line.
- `toXml()` can keep a legacy encoding declaration while writing UTF-8. Convert the document and its declaration to UTF-8 before editing.
- In policy hooks, the `argv` of `declare`/`typeset` array declarations carries an internal marker (a NUL byte followed by `arr1`) after the `=`.
- Reading JSON, YAML or TOML refuses a number that has no exact value within 63 bits of numerator and denominator and that a Double would round (`123456789012.123456789`). Quote it in the document to keep it as text.
- `toToml()`, `toJson()` and `toYaml()` write a whole number that was read as `1.0` as `1`, which a TOML reader takes as an integer. Use `tomlSet` to change one value and keep the rest as written.

**make, just, ninja and task**

- `dialectsh-make` can split prerequisites at escaped spaces. CMake builds in paths with spaces can fail, and
  GCC `.d` files can cause needless rebuilds.
- In `dialectsh-make -e`, a `?=` default in the makefile plus a target-specific assignment gives the environment value where GNU gives the target's. Avoid `-e` with target-specific assignments.
- In `dialectsh-make`, with a bare `export`, a variable defined only for a target (`all: NEW = yes`, with no global definition) is not exported to recipes and `$(shell)`; export the variable by name (`export NEW`). A variable name that is not a shell identifier (`APP-MODE`) cannot be exported, and `undefine APP-MODE` of such a name inherited from the environment stops the build.
- In `dialectsh-make`, a job count above 65535 (`-j65536`) or a negative one (`--jobs=-1`) runs jobs without a limit and without a jobserver, where GNU make keeps the count; `-j1` is not passed on in `MAKEFLAGS`.
- In `dialectsh-make`, grouped targets can stay stale when only one member has an extra prerequisite.
- In `dialectsh-make`, bare `.NOTINTERMEDIATE:` can leave generated intermediates subject to deletion. Name the files explicitly.
- In `dialectsh-make`, `undefine .DEFAULT_GOAL` can expose a Lua error on the next rule. Reset the goal with `.DEFAULT_GOAL :=`.
- In `dialectsh-make`, secondary expansion of a child's prerequisites can miss target-specific variables inherited from its parent.
- In `dialectsh-make`, `make -C` with a command-line `!=` or `:=` assignment that creates the makefile or directory runs after the makefile is selected.
- In `dialectsh-make`, an extra argument to `$(file <name)` can be ignored, letting an enclosing write replace a file. Check the input separately.
- In `dialectsh-make -j`, a `.WAIT` barrier can lose its effect across separate declarations of the same target (keep the sequence on one rule), and `.NOTPARALLEL: target` can leave prerequisites of a double-colon rule running concurrently.
- In `dialectsh-just`, a double-quoted dotenv path containing `\t` can get a tab instead of a parse error, and trimming a non-UTF-8 value from `.env` can expose a Lua error. Save `.env` as UTF-8. An unquoted `\n` in a `.env` value loses its backslash instead of becoming a newline; double-quote the value.
- `dialectsh-ninja -t clean` stops at the first unknown target and cleans none of the targets named after it. Name only existing targets.
- In `dialectsh-ninja`, after a build with `deps = gcc`, `-t query` can repeat the source and reject a header learned from the depfile.
- In `dialectsh-task`, a computed `ref` using `splitList` can turn a list into bracketed text. For comma-separated values use `for: {var: SERVICES, split: ','}`.
- In `dialectsh-task`, a list wrapped in `value:` can leave templates literal in a loop. Use a direct list such as `APPS: ['api:{{.TAG}}']`.
- In `dialectsh-task`, `.TASK_EXE` can expand to bare `task` even after an absolute launch. Use `task: child` when the executable is outside PATH.
- In `dialectsh-task`, a timeout can hide a template error in a deferred child task, and a second timeout inside deferred cleanup can skip the innermost deferred command.
- In `dialectsh-task`, a variable holding an integer of 20 or more digits stops the whole Taskfile with "Parsing Int Base 10 failed". Quote the value.

**Text utilities**

- Error messages of many bundled utilities (find, sed, grep, sort, xargs, date, expr, patch, dos2unix and others)
  are worded differently from GNU's; output and exit status are meant to agree.
- Bundled `grep` with context options omits the `--` line between groups from different files, prints `-b` offsets only on matching lines, and with `-m` leaves standard input at its end instead of after the last match. Run one `grep` per file, and read the rest with `sed -n` instead of relying on `-m`.
- `grep -PL`, and `grep -Ff` with an empty pattern file, can wait for EOF on a named pipe. Check the pattern file first.
- On piped input, `grep -Ic` can print zero and exit successfully if a match precedes the first NUL. Check the count.
- `grep -rP --exclude-dir=src/vendor` can still search the explicit operand `src/vendor`. Use a basename if excluding every directory named `vendor` is acceptable.
- `find` evaluates its expression in the order written, as POSIX and bfs do: `-delete` before `-o` can remove files
  that GNU find, which reorders `-name` tests ahead of it, would keep.
- Bundled `seq` can still omit the last value when the operands need more than 18 decimal places or
  exceed the scaled integer range. For example, `seq 0 .1 .3000000000000000000` prints only three values.
- Bundled `awk -v` keeps a literal newline after a backslash where GNU awk joins the lines. Join continued lines first.
- Bundled `iconv -c -f SHIFT_JIS -t ASCII` can leave a stray ASCII letter (the trail byte of a two-byte character it cannot convert).
- Bundled `numfmt` prints a decimal point for IEC values in a German locale and rejects inputs such as `1,5K`; `--to=iec` is slow on long listings.
- `ls -lh`, `du -h` and `df -h` round sizes down where GNU rounds up (1500 bytes shows as 1.4K).
- Bundled `cat -v`, `-e` and `-t` can report success when a later input names the output file. Keep the output outside the input glob.
- Bundled `tail -f <file` (input redirected from a file) fails with "tail: xnotify_add overflow" and status 1, where GNU follows the file. Use `tail -f file`.
- Bundled `timeout -k 0` can kill a command during its TERM cleanup (omit `-k`), and `timeout -s INT` can wait indefinitely on a bash readiness loop run through `"$BASH"`.
- Bundled `md5sum` and its family exit 1 without a message for a directory.
- `sha256sum --status -c` can skip a tab-separated binary entry in a mixed list and report success. Use a space before `*`.
- Bundled `file` applies later options to earlier `-f` lists and returns 1 for an empty list.
- Bundled `stat -c %W` and `%w` print `?` instead of the birth time.
- Bundled `uudecode` treats a header filename of `-` as a file (use `-o -`) and can succeed on a partial input with no end marker.
- Bundled `wc` does not count a no-break space (U+00A0) as a word separator, and pads counts for several files to a fixed width where GNU uses the width of the largest count.
- Bundled `sed` does not support the `F` command; `sed -i` does not keep a file's ACL entries; and two `w /dev/stdout` commands on input without a final newline join their copies.
- Bundled `sed` reads the GNU control escape `\cX` as the letters `cX`, so `sed -i '/\cM/d'` deletes lines containing `cM` instead of lines with a carriage return. The GNU numeric escapes `\dNNN` and `\oNNN` are read the same way. Write `\r` (or another escape GNU and POSIX both take) instead.
- Bundled `xargs -I` ignores a following `-n`.
- In bundled `sed`, `.` does not match a NUL byte, so `s/.*/[&]/` ends the match at the first NUL. Anchor with `s/^/[/; s/$/]/` instead.

**patch**

- Bundled `patch` applies unified diffs only, all or nothing per file: a failed hunk leaves the file unchanged and writes no `.rej`. It refuses context and normal diffs, git rename, copy, mode-change and binary metadata; its fuzz is stricter than GNU patch, including at the start or end of a short file.
- A truncated creation patch from `/dev/null` can leave an empty destination. Check the destination before retrying.
- Bundled `patch` refuses a diff whose last line has no final newline (for example `printf %s "$(git diff)" | patch`), because it cannot be told apart from a truncated patch. Pipe the diff without command substitution.
- A git `new file mode` or `deleted file mode` header whose path is shorter than the `-p` count is skipped with exit status 0.
- Bundled `patch` can truncate a replacement line at a NUL in a forced-text diff.

**Archives and files**

- Bundled `cpio -i` extracts `../` members and through symlinked directories, like GNU cpio's default. Use `--no-absolute-filenames` where supported, or extract with `tar`.
- Bundled `tar x` ignores a `-C` placed after the member names, like GNU tar. Put `-C` before the names.
- Bundled `cp -rT` / `mv -T` onto an empty existing directory fail with "is a directory".
- Bundled `tar` will not replace a symlink that points outside the destination. Remove the link first.
- Bundled `tar` refuses the old option form without a dash for append and update (`tar rf x.tar a`, `tar uf …`: "Unknown option", nothing changed). Use `tar -rf` / `tar -uf`.
- `zip` can store the same file twice when it is named twice, or with different spellings (`x x`, `sub/./y` and `sub/y`, or `-r sub sub/y`). With `-j`, two different files with the same base name are both stored under that name, and a later update of that name replaces both. In `zip -x` and `unzip -x` patterns, a bracket expression containing `%` (`[%d]`, `[0-9%]`) can match the wrong names or be refused.
- `unzip -p` does not report a failed write to its output other than a closed pipe (a full disk or a file-size limit), like Info-ZIP's `unzip`; check the extracted size when that matters.
- Bundled `zip` and `unzip` hold a whole entry in memory; entries larger than about 1 GB can fail with "not enough memory".
- Bundled `cpio -p` without `-0` fails with "unsupported child setup in a threaded utility". Use `find … -print0 | cpio -0pdm`.
- Bundled `split` keeps the default two-letter suffix and stops with "bad suffix" after 676 parts, where GNU widens it. Pass `-a 3` (or more) for large splits.
- Bundled `split -n N` refuses pipes and FIFOs. Save the input to a regular file first.
- Bundled `split -n N` on an empty regular file exits 1 and creates no parts.
- Bundled `cpio -iu` can restore a hard-link group that appears more than once in the archive as separate files.
- Bundled `rm -rf` can return 1 for a directory symlink with a trailing slash and stop a cleanup script under `set -e`.
- Bundled `zgrep` refuses UNIX pack files with status 2, and running the host script `/usr/bin/zcmp` fails with "diff: unrecognized option --__cmp" (the bundled `zcmp` works).
- `R.limits.memory` does not limit a bundled utility written in Lua (jq, zip, unzip, rg and others) when it runs as its own process (after `ulimit`, as the last command of `bash -c`), nor a shell started as its own process (`sh -c … &`); the bundled C utilities (awk, sort, grep, tar, xzcat) are limited there. Inside the shell's process (a subshell or a pipeline) all of them are limited.
- Under a policy without `R.hostfallback = true`, `tar -z` and `tar --zstd` fail with status 126 because they run the host `zcat` or `zstdcat`, and `zgrep` refuses its input. Decompress with the bundled `gzip -dc` or `zstd -dc` into the pipeline.
- Even under an audit-only policy with `R.hostfallback = true`, bundled `ln`, `link` and `cp -l` (and `cp -al`) refuse
  hard links and bundled `mkfifo` refuses FIFO creation, and the host's programs are not run in their place.
- Under a policy, bundled `zless` hands a named pipe, or a file name starting with `-` after `--`, to the host `less` without checking it against the policy, and `zmore` on a terminal reports success when gzip cannot read a named pipe.

**jq**

- In `dialectsh-jq`, `input_line_number` can be zero when the first object occupies exactly 4,095 bytes before its newline.

**Nu**

`dialectsh-nu` is experimental in 0.1 and covers a subset of Nushell 0.117. Known gaps:

- `where x > 1` can stop with an error on `null`, as can `where x? > 1` on a missing field.
- Writing to a file that is still being read lazily can overwrite or empty it: an `each` input inside `do`, another `par-each` worker's input, `length` then `collect | … | save -f` inside `do`, or an `o>` target renamed while the pipeline runs. Write to a separate file.
- Bounded consumers (`first`, `take`, `bytes at`, `^head`) can wait for the end of a live or infinite upstream instead of stopping early.
- A pipeline whose external command writes a lot to stderr can stall when combined with a Nu filter or `complete`. Capture that command first.
- `complete` on `do { … }` can lose an earlier failing command's stderr, fail to report the exit status after `o> file`, or include an empty `stderr` field; `o+e>| lines` can lose an external command's diagnostic; and an external command inside lazy `each` can write to the terminal despite `e>`.
- `par-each` in a custom command can skip a piped `null` (start with `$in | par-each`), and consecutive top-level `par-each` calls start fresh workers.
- `touch -` can succeed without updating a file attached to stdout. Pass the filename.
- Under `do -i`, a failing element of a nested lazy `each` becomes `null` inside the row, where Nushell makes the whole row `null`. Add `| collect` inside the closure to get Nushell's result.
- After a `do -i` block over a collected file fails, a later `save -f` to that same file in the same script is refused with "pipeline input and output are the same file". Save to a new name and rename it.
- `extern --strict` and `export extern --strict` forward undeclared flags, and `run --full-reparse` can run the version read before a script edit.
- `help modules`, bare `overlay`, `overlay hide --keep-*`, `overlay list` after hiding an overlay, and `module` with a file path are not supported.
- CSV: a single unnamed column can turn its first row into the header on reopening, and `open file.csv | to text` prints one line per record, not per field.
- TOML: `open file.toml | … | save -f file.toml` drops the file's comments, where Nushell keeps them.
- TOML: a local time with seconds 60 (`t = 12:34:60`, a leap second) stops the file from opening ("bad time"), where Nushell reads it.
- YAML: saving can turn a quoted `"<<"` key into a merge, and a `|+` block or a backslash before a blank line can gain or lose a newline.
- Dates: `format date "%Y"` omits leading zeros for years before 1000, and a TOML timestamp with more than nine fractional digits stops the file from opening.
- `str contains -i`, `str starts-with -i`, `str ends-with -i` and `sort -i` treat `ß` differently from Nushell.
- Under a policy, a built-in such as `echo hello o> file` can log `exec` before the output file's `open` event.
- `open r.json | do -i { take 1 } | save -f r.json` keeps the taken rows where Nushell refuses the same-file save.
- Under `do -i`, a pipeline ending in `reverse`, `par-each`, `update` or `compact` over a failing conversion can give `null` or drop the failed row.
- Under `do -i`, `select id` over a row missing `id` makes the whole result `null`, where Nushell makes only that row `null`. Write `select id?`.
- YAML: keys `null` and numbers with leading zeros (`001`) are rewritten as `""` and `"1"` on save, where Nushell refuses the file.
- TOML: a string shaped exactly like a local time (`"12:34:56"`) is written back by `to toml` as an unquoted local time, and `to yaml` of a TOML datetime is refused ("unsupported: to yaml of a datetime").
