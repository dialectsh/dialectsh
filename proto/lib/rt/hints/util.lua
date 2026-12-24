-- SPDX-License-Identifier: MIT
-- rt/hints/util.lua: what the original utilities have and ours do not (lib/rt/hints_util.lua), by utility: ref, the
-- original's name; prog, its program when it has another name; absolute, the hint in place of one with {member:} for a name with / at the start; usage, the line after "unrecognized option" when it is not
-- "Try 'NAME --help' for more information."; open: the original may have options that are not here; exact: it takes no
-- shortened names; all: the names of the options it has, for a utility that refuses the call as a whole; values: what an
-- option takes, with | between those of another meaning; attached: the options of these that take it after = only. takes: the options with a
-- value that ours does not have, and for a utility that is not an applet all of them; flags: other options without one (for a utility that is not an applet); idle: the options that a replacement may drop; units: those that
-- change the unit of sizes. Then rows {SPELLINGS, HINT}, and none, the spellings without a hint.
-- A hint is one of these. "use: X": X does the same. "nearest: X (DIFFERENCE)". "without it: WHAT IS LOST".
-- "... leave it out": only when that changes nothing. "no replacement: WHAT IS MISSING": never a way to drop a
-- protection. A hint must not overwrite, delete or signal more than the refused call would have: a new file is
-- complete before the old one goes. D is a name that does not exist yet: "mkdir D &&" stops the rest when it does.
-- What only the replacement needs goes into d=$(mktemp -d). A step that can fail stops the rest, and is in no pipeline;
-- where it is in one, the hint says so. Words in capitals are the reader's
-- names, {WHAT:NAME} is filled from the call (lib/rt/hints_call.lua). trusted = true: the replacement runs neither
-- under a policy nor under --untrusted. An option in no row, no none and not in lib/rt/gnulong.lua is one the original
-- does not have either. t/hints/util.tab has a case for each row. MIT
local ANYWAY = "it is what happens anyway: leave it out"
-- (a pipeline: what the status does not show)
local LIST = "--no-recursion --null -T \"$d/list\""
local function hidden(program) return "an error of " .. program .. " does not show in the status" end
local LABEL = "without it: the file gets the security label that the system gives to a new file"
local TRYUSAGE = "Try '%s --help' or '%s --usage' for more information."
local M = {}

M.tar = {
  ref = "GNU tar", usage = TRYUSAGE, idle = "-c -r -x -t -v -f -d -A",
  absolute = "no replacement: a name loses the / at its start when the archive is unpacked",
  takes = "-g --listed-incremental -N --newer --after-date --newer-mtime --add-file --exclude-tag --exclude-tag-all "
    .. "--exclude-tag-under --exclude-ignore --exclude-ignore-recursive -L --tape-length -K --starting-file --index-file "
    .. "-V --label -F --info-script --new-volume-script --rmt-command --rsh-command --volno-file --group-map --owner-map "
    .. "--pax-option --suffix --checkpoint-action --quote-chars --no-quote-chars --quoting-style --sparse-version "
    .. "--hole-detection --warning --level --xattrs-exclude --xattrs-include",
  {"--totals", "without it: no line with the number of bytes written; stat -c %s {-f:A} gives the size of the archive"},
  {"-A --catenate --concatenate", "without it: two archives, not one; to unpack them as if they were one, use: "
    .. "tar -xf {-f:A} && tar -xf {one:B}"},
  {"--delete", "without absolute names, nearest: tar -tf {-f:A} -- {member:NAME} >/dev/null && mkdir D && mkdir D/x && tar -xpf {-f:A} -C D/x && "
    .. "tar -cf D/new.tar -C D/x --anchored --no-wildcards --exclude=./{path:NAME} . (D/new.tar: the names as ./NAME, "
    .. "each once, with their directories; you are the owner)"},
  {"-d --diff --compare", "nearest: mkdir D && tar -xf {-f:A} -C D && diff -r D/{one:F} {one:F} (compares the contents only, and leaves D)"},
  {"-W --verify", "without it: the archive is not compared with the files"},
  {"-g --listed-incremental", "first: touch STAMP && tar -cf FULL {all:D}; then, nearest: d=$(mktemp -d) && "
    .. "touch \"$d/next\" && find {all:D} \\( -type d -o -cnewer STAMP \\) -print0 >\"$d/list\" && tar -cf {-f:A} " .. LIST
    .. " && mv \"$d/next\" STAMP (no record of deleted files)"},
  {"-N --newer --after-date", "use: d=$(mktemp -d) && find {all:D} \\( -type d -o -newermt {value:DATE} -o -newerct {value:DATE} \\) "
    .. "-print0 >\"$d/list\" && tar -cf {-f:A} " .. LIST},
  {"--newer-mtime", "use: d=$(mktemp -d) && find {all:D} \\( -type d -o -newermt {value:DATE} \\) -print0 >\"$d/list\" && "
    .. "tar -cf {-f:A} " .. LIST},
  {"--add-file", "use: {call:tar -cf A} -- {value:F}"},
  {"--exclude-backups", "use: --exclude='*~' --exclude='.#*' --exclude='#*#'"},
  {"--exclude-caches-all --exclude-tag-all",
    "for each directory D that holds the tag, use: --anchored --exclude=D --no-anchored"},
  {"--exclude-caches-under --exclude-tag-under",
    "for each directory D that holds the tag, use: --anchored --exclude='D/*' --no-anchored"},
  {"--exclude-tag", "nearest: --anchored --exclude='D/*' --no-anchored "
    .. "(D: each directory that holds the tag; the tag is left out too)"},
  {"--exclude-ignore --exclude-ignore-recursive",
    "nearest: --exclude-from={value:F} (one list of patterns, for the whole tree)"},
  {"--check-device --no-null --unquote --no-verbatim-files-from --recursion --overwrite-dir --no-ignore-command-error "
    .. "--no-delay-directory-restore --no-acls --no-selinux --no-xattrs --no-auto-compress --force-local "
    .. "--read-full-records -B", ANYWAY},
  {"--no-check-device", "it matters only with -g, which is not here either: leave it out"},
  {"--no-seek --seek -n", "without it: tar finds out itself whether it can seek in the archive"},
  {"--preserve-order --same-order", "without it: the names are looked for in the whole archive"},
  {"--sparse-version --hole-detection", "without it: tar chooses how it finds and stores holes"},
  {"--checkpoint", "without it: no messages about the progress"},
  {"--check-links -l", "without it: no message when a file has more links than the archive"},
  {"--show-omitted-dirs", "without it: directories that are passed over are not named"},
  {"--warning", "without it: the usual warnings"},
  {"--block-number -R", "without it: the messages have no block numbers"},
  {"--label -V", "without it: the archive gets no label, and none is checked"},
  {"--clamp-mtime", "without it: --mtime sets the time of every file, not only of newer ones"},
  {"--xattrs --xattrs-exclude --xattrs-include --acls", "without it: extended attributes and ACLs are not kept"},
  {"--one-top-level", "when every member is in {value:D} already, leave it out; else, use: mkdir {value:D} && {call:tar -xf A} -C {value:D}"},
  {"-M --multi-volume -L --tape-length", "nearest: mkdir D && tar -cf - {all:F} | split -b SIZE - D/A. "
    .. "(parts of SIZE bytes; cat D/A.* gives the archive back; " .. hidden("tar") .. ")"},
  {"--posix", "use: --format=posix"},
  {"--auto-compress", "use: -a"},
  {"--lzma", "use: -I lzma", trusted = true},
  {"--lzip", "use: -I lzip", trusted = true},
  {"--lzop", "use: -I lzop", trusted = true},
  {"--compress --uncompress", "use: -Z"},
  {"-K --starting-file", "for an archive without a name twice, use: tar -tf {-f:A} | awk -v n={value:NAME} '$0 == n {p = 1} p' | tar -xf {-f:A} --no-recursion -T -"},
  {"--index-file", "unless the archive goes to standard output, use: {call:tar -cvf A D} >{value:F}"},
  {"-w --interactive --confirmation", "without it: no question before a member; tar -tf {-f:A} lists them, "
    .. "tar -xf {-f:A} NAME takes one"},
  none = "--test-label --occurrence --keep-directory-symlink --no-overwrite-dir -U --unlink-first -G --incremental --level "
    .. "--ignore-command-error --atime-preserve --delay-directory-restore --group-map --owner-map -F --info-script "
    .. "--new-volume-script --rmt-command --rsh-command --volno-file -i --ignore-zeros --old-archive --portability "
    .. "--pax-option --backup --suffix --checkpoint-action --quote-chars --no-quote-chars --quoting-style "
    .. "--show-defaults --show-snapshot-field-ranges --show-stored-names --usage --verbatim-files-from --no-unquote "
    .. "--exclude-vcs-ignores"
}
M.cpio = {
  ref = "GNU cpio", usage = TRYUSAGE, takes = "-D --directory -C --io-size --block-size -O -I -E -M --format --file",
  {"--extract", "use: -i"},
  {"--create", "use: -o"},
  {"--pass-through", "use: -p"},
  {"--list", "use: -t"},
  {"--format", "use: -H {value:FORMAT}"},
  {"--file", "use: -F {value:A}"},
  {"-O", "use: -F {value:A}"},
  {"-I", "use: -F {value:A}"},
  {"--dereference", "use: -L"},
  {"--preserve-modification-time", "use: -m"},
  {"--unconditional", "use: -u"},
  {"-0 --null", "nearest: tr '\\0' '\\n' | {call:cpio -o -H newc} (a name with a newline in it is lost)"},
  {"-D --directory", "with {value:D} made, the redirections after the parenthesis and -F with a full path, use: (cd {value:D} && {call:cpio -i})"},
  {"-B -C --io-size --block-size", "without it: the usual padding at the end of the archive"},
  {"--force-local", ANYWAY},
  none = "-c --quote-chars --quoting-style -V --dot -W --warning -M --message --rsh-command -b --swap -f --nonmatching "
    .. "-n --numeric-uid-gid -r --rename -s --swap-bytes -S --swap-halfwords --to-stdout -E --pattern-file "
    .. "--only-verify-crc -A --append --device-independent --reproducible --ignore-dirnlink -l --link --sparse "
    .. "--absolute-filenames --no-absolute-filenames -a --reset-access-time --usage "
    .. "--rename-batch-file"
}
M.find = {
  ref = "GNU find",
  {"-fprint", "when nothing else in the call prints, use: -print >{value:F}"},
  {"-fprint0", "when nothing else in the call prints, use: -print0 >{value:F}"},
  {"-fprintf", "when nothing else in the call prints, use: -printf FORMAT >{value:F}"},
  {"-fls", "when nothing else in the call prints, use: -ls >{value:F}"},
  {"-files0-from", "use: xargs -0 -I@@ find @@ {rest:EXPRESSION} <{value:F}"},
  {"-fstype", "nearest: find D -xdev (what is on the file system of D, whatever its type)"},
  {"-O0 -O1 -O2 -O3", "without it: find chooses the order of the tests itself"},
  {"-warn -nowarn", "without it: the usual warnings"},
  {"-ignore_readdir_race -noignore_readdir_race", "without it: the usual messages for files that go away meanwhile"},
  {"--help -help", "use: find --help"},
  none = "-used -context -xautofs -D"
}
M.xargs = {
  ref = "GNU xargs", takes = "-I -L -d",
  {"--show-limits", "without it: no table of the limits; getconf ARG_MAX gives the system's"},
  none = "-o --open-tty -p --interactive"
}
M.sort = {
  ref = "GNU sort", collate = "nearest: LC_ALL=C {call:sort} (in the order of the bytes)",
  takes = "-S --buffer-size --batch-size --compress-program --files0-from --random-source",
  {"-S --buffer-size", "without it: the same order, but sort chooses the memory it takes"},
  {"--batch-size", "without it: the same order, but sort chooses how many files it merges at once"},
  {"--compress-program", "without it: the same order, but temporary files are not compressed"},
  {"--debug", "without it: the lines are sorted, but the keys are not marked and nothing is said about the order"},
  {"--files0-from", "nearest: xargs -0 {call:sort} -- <{value:F} (for a list of less than 100 KB; an error ends with status 123)"},
  none = "--random-source"
}
M.uniq = {ref = "GNU uniq", collate = "nearest: LC_ALL=C {call:uniq} (compares the bytes)"}
M.comm = {ref = "GNU comm", collate = "nearest: LC_ALL=C comm (for files in the order of the bytes)"}
M.join = {ref = "GNU join", takes = "-1 -2 -a -e -j -o -t -v", collate = "nearest: LC_ALL=C join (for files in the order of the bytes)"}
local WHEN = "always yes force|never no none|auto tty if-tty"
M.ls = {
  ref = "GNU ls", attached = "--classify --hyperlink",
  values = {["--time"] = "atime access use|ctime status|mtime modification|birth creation", ["--hyperlink"] = WHEN,
    ["--format"] = "verbose long|commas|horizontal across|vertical|single-column", ["--classify"] = WHEN},
  {"--author", "without it: no column for the author, who is the owner on Linux"},
  {"--classify --classify=always --classify=yes --classify=force", "use: -F"},
  {"--classify=never --classify=no --classify=none", ANYWAY},
  {"--classify=auto --classify=tty --classify=if-tty", "when the output is not a terminal, leave it out"},
  {"--file-type", "use: --indicator-style=file-type"},
  {"--format=long --format=verbose", "use: -l"},
  {"--format=commas", "use: -m"},
  {"--format=across --format=horizontal", "use: -x"},
  {"--format=vertical", "use: -C"},
  {"--format=single-column", "use: -1"},
  {"-G --no-group", "without -l it changes nothing: leave it out; with -l, use: -o"},
  {"--time=atime --time=access --time=use", "use: -u"},
  {"--time=ctime --time=status", "use: -c"},
  {"--time=mtime --time=modification", "with -l or -t it is what happens anyway: leave it out; without them, use: -t"},
  {"--time=birth --time=creation", "nearest: stat -c '%w %n' {all:F} (the times, not sorted)"},
  {"--hyperlink", "without it: the names are no links"},
  none = "-D --dired --dereference-command-line-symlink-to-dir"
}
local UPDATE = {["--update"] = "all|none|none-fail|older"}
M.cp = {
  ref = "GNU cp", values = UPDATE, attached = "--update",
  {"--debug", "nearest: -v (names the files, but not how they are copied)"},
  {"--strip-trailing-slashes", "write the source without its last slash, and leave it out"},
  {"--update=none-fail", "for a target T that is no directory, use: test ! -e T && test ! -L T && cp -n F T"},
  {"-Z --context", LABEL},
  none = "--copy-contents --keep-directory-symlink"
}
M.mv = {
  ref = "GNU mv", values = UPDATE, attached = "--update",
  {"--debug", "nearest: -v (names the files, but not how they are moved)"},
  {"--exchange", "nearest: test -e {second:B} && d=$(mktemp -d ./swap.XXXXXX) && mv -T {first:A} \"$d/x\" && "
    .. "mv -T {second:B} {first:A} && mv -T \"$d/x\" {second:B} && rmdir \"$d\" (three steps, not one: "
    .. "when one fails, look for {first:A} as \"$d/x\")"},
  {"--strip-trailing-slashes", "write the source without its last slash, and leave it out"},
  {"--update=none", "use: -n"},
  {"--update=older", "use: -u"},
  {"--update=all", ANYWAY},
  {"--update=none-fail", "for a target T that is no directory, use: test ! -e T && test ! -L T && mv -n F T"},
  {"-Z --context", LABEL},
  none = "--no-copy"
}
M.ln = {
  ref = "GNU ln",
  {"-i --interactive", "without it: ln does not ask; a name that exists is kept, and ln fails"},
  none = "-d -F --directory"
}
M.install = {
  ref = "GNU install",
  {"--debug", "nearest: -v (names the files, but not how they are copied)"},
  {"-Z --context --preserve-context", LABEL},
  none = "--strip-program"
}
M.mkdir = {
  ref = "GNU mkdir",
  {"--mode", "use: -m {value:MODE}"}, {"--verbose", "use: -v"},
  {"-Z --context", "without it: the directory gets the security label that the system gives to a new one"}
}
M.mkfifo = {ref = "GNU mkfifo", {"--mode", "use: -m {value:MODE}"}, {"-Z --context", LABEL}}
M.chown = {
  ref = "GNU chown", takes = "--from", idle = "-R -h",
  {"--from", "with -R alone, use: find F {owner:-user U -group G} -exec chown -h NEW {} +; without -R, use: "
    .. "find -H F -maxdepth 0 {owner:-user U -group G} -exec chown NEW {} +; with -h alone, use: "
    .. "find F -maxdepth 0 {owner:-user U -group G} -exec chown -h NEW {} +"},
  {"--dereference --no-preserve-root", ANYWAY},
  {"--preserve-root", "no replacement: nothing would keep -R from /"}
}
M.chgrp = {
  ref = "GNU chgrp", takes = "--from", idle = "-R -h",
  {"--from", "with -R alone, use: find F {owner:-user U -group G} -exec chgrp -h NEW {} +; without -R, use: "
    .. "find -H F -maxdepth 0 {owner:-user U -group G} -exec chgrp NEW {} +; with -h alone, use: "
    .. "find F -maxdepth 0 {owner:-user U -group G} -exec chgrp -h NEW {} +"},
  {"--dereference --no-preserve-root", ANYWAY},
  {"--preserve-root", "no replacement: nothing would keep -R from /"}
}
M.chmod = {
  ref = "GNU chmod", {"--dereference --no-preserve-root", ANYWAY},
  {"--preserve-root", "no replacement: nothing would keep -R from /"},
  none = "-h --no-dereference -H -L -P"
}
M.cut = {
  ref = "GNU cut", takes = "-f", idle = "-f",
  {"--no-partial", "use: -n"},
  {"--whitespace-delimited=trimmed", false},
  {"-w --whitespace-delimited", "nearest: tr -s ' \\t' '\\t' <{one:F} | cut -f {-f:N} (the status is that of cut)"}
}
M.date = {ref = "GNU date", none = "--resolution"}
M.df = {
  ref = "GNU df", idle = "-P -k",
  {"--no-sync", ANYWAY},
  {"--sync", "use: sync; {call:df}"},
  {"-v", ANYWAY},
  {"--total", "nearest: df -Pk {all:D} | awk 'NR > 1 {b += $2; u += $3; a += $4} END {print b, u, a}' "
    .. "(the sums alone: size, used, available, in KiB; the status is that of awk)"}
}
M.du = {
  ref = "GNU du", takes = "-t --threshold -X --exclude-from --files0-from --time-style", idle = "-s -a -c -k",
  units = "-h -m -B -b --si --block-size --bytes --human-readable --apparent-size --inodes",
  values = {["--time"] = "atime access use|ctime status"}, attached = "--time",
  {"-A", "use: --apparent-size"},
  {"-D --dereference-args", "use: -H"},
  {"-P --no-dereference", ANYWAY},
  {"--files0-from", "use: xargs -0 {call:du} <{value:F}"},
  {"-t --threshold", "with the sizes in KiB, nearest: {call:du D} | awk '$1 >= {kib:N}' (the status is that of awk)"},
  {"-X --exclude-from", "for each pattern in {value:F}, use: --exclude=PATTERN"},
  {"--time --time-style", "nearest: stat -c '%y %n' {all:F} (the times alone, without the sizes)"},
  none = "--si"
}
M.id = {
  ref = "GNU id",
  {"-a", ANYWAY},
  {"-z --zero", "nearest: {call:id -Gn} | tr ' \\n' '\\0\\0' (the status is that of tr)"},
  none = "-Z --context"
}
M.stat = {ref = "GNU stat", takes = "--cached", {"--cached", "without it: on a network file system, the system chooses how fresh the answer is"}}
M.touch = {
  ref = "GNU touch", values = {["--time"] = "atime access use|mtime modify"},
  {"--time=access --time=atime --time=use", "use: -a"}, {"--time=modify --time=mtime", "use: -m"}
}
M.tail = {ref = "GNU tail", takes = "--max-unchanged-stats", {"--debug", "without it: no messages about how it follows"},
  {"--max-unchanged-stats", "without it: tail -F looks for a renamed file at its own times"}}
M.readlink = {ref = "GNU readlink", {"-s --silent", ANYWAY}}
M.realpath = {ref = "GNU realpath", {"-E --canonicalize", ANYWAY}}
M.truncate = {ref = "GNU truncate", none = "-o --io-blocks"}
M.od = {ref = "GNU od", none = "--traditional"}
M.wc = {ref = "GNU wc", {"--debug", "without it: no messages about how it counts"}}
M.uname = {ref = "GNU uname", none = "-A"}
M.fold = {ref = "GNU fold", {"-c --characters", "for text without tabs and wide characters it changes nothing: leave it out"}}
M.env = {
  ref = "GNU env", takes = "-a -C -S",
  {"--ignore-signal", "use: (trap '' SIGNAL; exec CMD)"},
  {"-a --argv0", "use: bash -c 'exec -a NAME CMD'"},
  none = "--env0-from --block-signal --list-signal-handling"
}
M.timeout = {ref = "GNU timeout", {"-f", "use: --foreground"}, {"-p", "use: --preserve-status"}}
M.cksum = {
  ref = "GNU cksum", takes = "-l --length", idle = "-a --algorithm",
  {"-c --check", "with the program of the algorithm, use: sha256sum -c {all:F} or md5sum -c {all:F}"},
  {"-l --length", "for -a blake2b, use: b2sum --tag -l {value:N} {all:F}"},
  {"--tag", ANYWAY},
  none = "--base64 --raw -z --zero --ignore-missing --quiet --status --strict -w --warn --debug"
}
M.numfmt = {ref = "GNU numfmt", takes = "-d", none = "--grouping --unit-separator"}
M.split = {
  ref = "GNU split", starts = true, takes = "--filter -a -b -C -l -n -t --lines --bytes --number", flags = "-d -x -e -u",
  {"--filter", "nearest: mkdir D && split{flags:} {first:F} D/{second:x} && for FILE in D/{second:x}*; do CMD <\"$FILE\"; done "
    .. "(the pieces stay in D, and FILE is D/NAME)"}
}
M.csplit = {
  ref = "GNU csplit", takes = "-b -f -n",
  {"--prefix", "use: -f PREFIX"},
  {"--digits", "use: -n N"},
  {"--suffix-format", "use: -b FORMAT"},
  none = "--suppress-matched"
}
M.pr = {
  ref = "GNU pr", takes = "-D -h -l -N -o -w -W -e -i -n -s -S",
  {"--header", "use: -h TEXT"},
  {"--length", "use: -l N"},
  {"--width", "use: -w N"},
  {"--indent", "use: -o N"},
  {"--omit-header", "use: -t"},
  none = "--pages -c --show-control-chars --expand-tabs -e -i --output-tabs -J --join-lines --first-line-number -N -r "
    .. "--no-file-warnings -S --sep-string -T --omit-pagination -v --show-nonprinting -W --page-width"
}
M.dd = {
  ref = "GNU dd",
  {"conv=fdatasync", "use: conv=fsync"},
  {"conv=excl", "use: test ! -e F && test ! -L F && dd of=F"},
  {"iflag=sync iflag=dsync", "without it: the data may come from the system's cache"},
  {"iflag=noatime oflag=noatime", "without it: the time of access of the file may change"},
  {"iflag=nocache oflag=nocache", "without it: the data stay in the system's cache"},
  {"iflag=noctty oflag=noctty", "for a file that is no terminal, leave it out"},
  {"iflag=nofollow oflag=nofollow", "no replacement: nothing would keep dd from following a symbolic link"},
  {"iseek", "use: skip=N"},
  {"oseek", "use: seek=N"},
  none = "conv=swab conv=ascii conv=ebcdic conv=ibm conv=block conv=unblock conv=sparse iflag=append iflag=directory "
    .. "iflag=nonblock oflag=directory oflag=fullblock oflag=nonblock cbs"
}
M.which = {
  ref = "GNU which", usage = false,
  {"--all", "use: -a"},
  {"-i --read-alias --read-functions", "without it: aliases and functions of the shell are not looked at"},
  {"--skip-alias --skip-functions --tty-only", ANYWAY},
  none = "--skip-dot --skip-tilde --show-dot --show-tilde"
}
M.time = {
  ref = "GNU time", usage = false, takes = "-f -o",
  {"-o --output", "nearest: time -f FORMAT CMD 2>F (F also gets the errors of CMD)"},
  {"-a --append", "nearest: time -f FORMAT CMD 2>>F (F also gets the errors of CMD)"},
  {"-v --verbose", "nearest: time -f 'Elapsed %e, maximum resident set %M KiB' CMD (these two alone)"},
  {"-V", "use: --version"},
  none = "-q --quiet"
}
M.file = {
  ref = "the original file", usage = false, takes = "-e -f -F -m -P",
  {"-z --uncompress -Z --uncompress-noreport", "for gzip, nearest: gzip -dc F | file - (says what is inside, not that it was compressed; the status is that of file)"},
  {"--exclude", "use: -e TEST"},
  {"--files-from", "use: -f F"},
  {"--separator", "use: -F TEXT"},
  {"--special-files", "use: -s"},
  {"-n --no-buffer", "without it: the output may wait until the last file"},
  {"-p --preserve-date", "without it: the time of access of the files may change"},
  {"-S --no-sandbox", ANYWAY},
  {"-d --debug", "without it: no messages about how it decides"},
  {"-P --parameter", "without it: the limits are the usual ones"},
  none = "-E -m --magic-file -c --checking-printout --exclude-quiet --apple --extension -k --keep-going -l --list -0 "
    .. "--print0 -r --raw -C --compile"
}
M.awk = {
  ref = "gawk", prog = "gawk", usage = false, takes = "-f -F -v -e -E -i -l -d -D -L -o -p -W",
  {"--file", "use: -f F"},
  {"--field-separator", "use: -F FS"},
  {"--assign", "use: -v NAME=VALUE"},
  {"-e --source", "without -f, use: awk 'PROGRAM' F"},
  {"-E --exec", "use: -f F --"},
  {"-i=inplace --include=inplace", "for each file F, nearest: d=$(mktemp -d) && awk 'PROGRAM' F >\"$d/new\" && cp \"$d/new\" F "
    .. "(NR, BEGIN and END are those of one file; other links to F change too)"},
  {"-i --include", "use: awk '@include \"LIBRARY\"; PROGRAM' F"},
  {"-l --load", "use: awk '@load \"LIBRARY\"; PROGRAM' F"},
  {"-k", "use: --csv"},
  {"-n --non-decimal-data", "in the program, use: strtonum(X)"},
  {"-M --bignum", "nearest: echo 'EXPRESSION' | bc (a long number is broken into lines that end in \\)"},
  {"-O --optimize", "without it: awk chooses itself what to optimize"},
  {"-s --no-optimize", "without it: you cannot turn the optimizing off"},
  {"-c --traditional", "without it: gawk's extensions stay on"},
  {"-N --use-lc-numeric", "without it: numbers have a point, also where the locale has a comma"},
  {"-t --lint-old", "without it: no warnings about what the first awk did not have"},
  {"-h", "use: --help"},
  {"-V", "use: --version"},
  {"-S --sandbox", "no replacement: system(), pipes and writing to files would not be forbidden"},
  none = "-C --copyright -d --dump-variables -D --debug -g --gen-pot -I --trace -L -p --profile -P"
}
M.gawk = M.awk
M.cal = {
  ref = "util-linux cal",
  all = "-1 -3 -n -S -s -m -j -y -Y -w -c -v -h -V --one --three --months --span --sunday --monday --julian --year --twelve "
    .. "--reform --iso --week --color --columns --vertical --help --version",
  {"(call)", "nearest: dialectsh-python -m calendar YEAR MONTH (the weeks begin on Monday)", trusted = true}
}
M.hexdump = {
  ref = "util-linux hexdump", takes = "-e -f",
  {"--one-byte-octal", "use: -b"},
  {"--one-byte-char", "use: -c"},
  {"--canonical", "use: -C"},
  {"--two-bytes-decimal", "use: -d"},
  {"--two-bytes-octal", "use: -o"},
  {"--two-bytes-hex", "use: -x"},
  {"--format", "use: -e FORMAT"},
  {"--format-file", "use: -f F"},
  {"--length", "use: -n N"},
  {"--skip", "use: -s N"},
  {"--no-squeezing", "use: -v"},
  {"-X --one-byte-hex", "nearest: od -An -v -tx1 F (without the offsets)"},
  {"-L --color", "without it: the output has no colours"},
  {"-h", "use: --help"},
  {"-V", "use: --version"}
}
M.pgrep = {
  ref = "procps pgrep", usage = false, open = true, takes = "-F -r -O",
  {"--list-name", "use: -l"},
  {"--list-full", "use: -a"},
  {"--inverse", "use: -v"},
  {"--count", "use: -c"},
  {"--full", "use: -f"},
  {"--delimiter", "use: -d TEXT"},
  {"--pgroup", "use: -g GROUP"},
  {"--group", "use: -G GROUP"},
  {"--newest", "use: -n"},
  {"--oldest", "use: -o"},
  {"--parent", "use: -P PID"},
  {"--session", "use: -s SESSION"},
  {"--terminal", "use: -t TTY"},
  {"--euid", "use: -u USER"},
  {"--uid", "use: -U USER"},
  {"--exact", "use: -x"},
  {"--quiet", "use: pgrep NAME >/dev/null"},
  {"-h", "use: --help"},
  {"-V", "use: --version"},
  none = "-w --lightweight -i --ignore-case -O --older -p --pid --signal -F --pidfile --logpidfile -r --runstates -A "
    .. "--ignore-ancestors -Q --shell-quote --cgroup --ns --nslist --env"
}
M.pidof = {
  ref = "procps pidof", usage = false, takes = "-S",
  {"--single-shot", "use: -s"},
  {"--omit-pid", "use: -o PID"},
  {"-q", "use: pidof NAME >/dev/null"},
  {"-S --separator", "nearest: pidof NAME | tr ' ' SEPARATOR (the status is that of tr)"},
  {"-h", "use: --help"},
  {"-V", "use: --version"},
  none = "-c --check-root -w --with-workers -t --lightweight"
}
M.free = {
  ref = "procps free", usage = false, takes = "-s -c",
  {"--bytes", "use: -b"},
  {"--kibi", "use: -k"},
  {"--mebi", "use: -m"},
  {"--gibi", "use: -g"},
  {"--human", "use: -h"},
  {"-V", "use: --version"},
  none = "--kilo --mega --giga --tera --peta --tebi --pebi --si -l --lohi -L --line -t --total -v --committed -s "
    .. "--seconds -c --count -C --full-cache -w --wide"
}
M.ps = {
  ref = "procps ps", usage = false, open = true, takes = "-C",
  {"--forest f axf auxf -efH -ejH axjf -H", "nearest: ps -eo pid,ppid,args (every process with its parent, not drawn as a tree)"},
  {"-ef -eF -Af aux -aux ax -e -A", "nearest: ps -eo pid,ppid,stat,args (without the user and the times)"}
}
M.hostname = {
  ref = "the hostname of net-tools", usage = false,
  {"--long", "use: -f"},
  {"-I --all-ip-addresses", "nearest: awk '/host LOCAL/ && a !~ /^127/ && !s[a]++ {print a} {a = $2}' /proc/net/fib_trie "
    .. "(one to a line, IPv4 alone)"},
  none = "-V --version -h --help -a --alias -A --all-fqdns --file -i --ip-address -y --yp --nis"
}
M.strings = {
  ref = "GNU strings", usage = false, takes = "-T -e -s",
  {"--all", "use: -a"},
  {"--print-file-name", "use: -f"},
  {"--bytes", "use: -n N"},
  {"--radix", "use: -t RADIX"},
  {"-h", "use: --help"},
  {"-v -V", "use: --version"},
  none = "-d --data -w --include-all-whitespace -T --target -e --encoding -U --unicode -s --output-separator"
}
M.getopt = {
  ref = "util-linux getopt", takes = "-l -n -o -s",
  all = "-a -h -l -n -o -q -Q -s -T -u -V --alternative --help --longoptions --name --options --quiet --quiet-output --shell "
    .. "--test --unquoted --version",
  {"-h", "use: --help"},
  {"-V", "use: --version"},
  none = "-s --shell -U --unknown"
}
M.bc = {ref = "bc", usage = false, {"-h", "use: --help"}, {"-v", "use: --version"}}
M.bzip2 = {
  ref = "the original bzip2", usage = false,
  {"-h", "use: --help"},
  {"-V -L --license", "use: --version"},
  {"--repetitive-best --repetitive-fast", "the original does nothing for it either: leave it out"}
}
M.unzip = {
  ref = "Info-ZIP unzip", usage = false, open = true, takes = "-P -d -O -I", flags = "-1 -2 -q -o -n -j -l -v -p -t", idle = "-q",
  all = "-Z -p -l -f -t -u -z -v -T -x -d -n -q -o -a -j -aa -U -UU -C -L -X -V -K -M -O -I -D -DD -P -b -W -s -^ -: -h",
  {"-u", "nearest: -n (writes the files that are not there and replaces none; take out -o too)"},
  {"-P", "for an archive that is not encrypted, leave it out"},
  {"-X", "without it: the owner is not restored"},
  {"-K", "without it: set-user-ID, set-group-ID and sticky bits are not restored"},
  {"-Z", "for the names, nearest: unzip -l A | sed '1,3d' | head -n -2 | cut -c31- (the status is that of cut)"},
  none = "-f -U -C -T -z -a -b -L -M -D"
}
M.zip = {
  ref = "Info-ZIP zip", usage = false, open = true, takes = "--password -P -b -t -n -O -s -Z -i -x", flags = "-r -q -j -D -X -0 -1 -2 -3 -4 -5 -6 -7 -8 -9", idle = "-r -q",
  {"-d --delete", "nearest: unzip -l {first:A} {entry:NAME} >/dev/null && mkdir D && mkdir D/x && unzip -q {first:A} -x {entry:NAME} -d D/x && "
    .. "(cd D/x && zip -qr ../new.zip .) (D/new.zip is the archive without it; a symbolic link becomes the file it points to)"},
  {"-y", "without it: a symbolic link is stored as the file it points to"},
  {"-m --move", "without it: the files stay beside the archive"},
  {"--junk-paths", "use: -j"},
  {"-T --test", "without it: the archive is not tested; unzip -tq {first:A} does that"},
  {"-e -P --encrypt --password", "no replacement: the archive would not be encrypted"},
  {"(call)", "name the archive and the files, use: zip -r A F"},
  none = "-s -z -u -f -FS -i -c -t -tt -g -A -F -FF -J -l -ll -o -R -n -b -O -v -h -sf -tt -TT -MM -db -dc -dd -dg -ds -du -dv"
}
M.zstd = {
  ref = "the original zstd", usage = false, open = true, flags = "-q -d -c -f -k -t --rm --stdout --decompress --keep --quiet "
    .. "-1 -2 -3 -4 -5 -6 -7 -8 -9", takes = "-o -T -D -M --filelist --output-dir-flat", idle = "-q -k",
  {"-v --verbose", "without it: no messages about each file"},
  {"--long --adapt --rsyncable --auto-threads --stream-size --size-hint -M --memory -B --target-compressed-block-size "
    .. "--no-dictID --priority", "without it: the usual speed and size of the result, which every zstd can read"},
  {"--exclude-compressed", "without it: files that are compressed already are compressed again"},
  {"--ultra", "without it: -19 is the highest level"},
  {"--fast", "nearest: -1 (slower, and a smaller result)"},
  {"-r", "use: find {all:D} -type f -exec zstd{flags:} {} +"},
  {"--filelist", "use: xargs -d '\\n' {call:zstd} <{value:F}"},
  {"--output-dir-flat", "with {value:D} made, for each file F, use: zstd F -o {value:D}/F.zst"},
  {"--format", "without it: the format is zstd"},
  {"-l --list", "nearest: zstd -dc {one:F} | wc -c (the size of the contents alone; the status is that of wc)"},
  {"-h -H", "use: --help"},
  {"-V", "use: --version"},
  none = "-D --trace --output-dir-mirror --patch-from --train --train-cover --train-fastcover --train-legacy --maxdict "
    .. "--dictID -b -e -i -S"
}
M.rg = {
  ref = "ripgrep", usage = false, open = true, exact = true, choice = true, takes = "-A -B -C -d -e -E -f -g -j -m -M -r -t -T",
  values = {["--sort"] = "none|path|modified|accessed|created", ["--sortr"] = "none|path|modified|accessed|created"},
  {"--replace -r", false},
  {"-U --multiline --multiline-dotall", "for the matches alone, nearest: grep -Pzo 'PATTERN' F | tr '\\0' '\\n' (the status is that of tr)"},
  {"--json", "nearest: -nH --no-heading (lines FILE:LINE:TEXT, no JSON)"},
  {"--column --vimgrep", "nearest: -nH --no-heading (lines FILE:LINE:TEXT, without the column)"},
  {"-p --pretty", "nearest: --heading -n (without the colours)"},
  {"--color --colors --hyperlink-format", "without it: the output has no colours"},
  {"-M --max-columns --max-columns-preview", "without it: long lines are shown whole"},
  {"-E --encoding", "nearest: iconv -f ENCODING -t UTF-8 F | rg PATTERN (" .. hidden("iconv") .. ")"},
  {"--sort-files", "use: --sort path"},
  {"-b --byte-offset", "for one file F, use: grep -bE PATTERN F"},
  {"-z --search-zip", "for gzip, nearest: gzip -dc F | rg PATTERN (" .. hidden("gzip") .. ")"},
  {"--crlf", "nearest: tr -d '\\r' <F | rg PATTERN (the lines come out without \\r)"},
  {"--null-data", "use: grep -zP PATTERN F"},
  {"--type-add", "use: -g GLOB"},
  {"--passthru --passthrough", "for one file F, nearest: cat F (every line, the matches are not marked)"},
  {"-L --follow", "nearest: find -L D -type f -exec rg -H PATTERN {} + (hidden and ignored files too)"},
  {"--stats", "without it: no statistics"},
  {"--debug --trace --no-ignore-messages", "without it: no messages about how it searches"},
  {"--dfa-size-limit --regex-size-limit", "without it: rg has its own limits for the memory of a pattern"},
  {"--auto-hybrid-regex", "for a pattern with (?=, (?!, (?<= or \\1, use: -P"},
  {"--unicode --no-crlf --no-json --no-stats --no-pre --no-follow --no-binary --no-column --no-encoding --no-multiline "
    .. "--no-multiline-dotall --no-search-zip --no-byte-offset --no-text --no-invert-match --no-one-file-system "
    .. "--messages --ignore --ignore-vcs --ignore-dot --ignore-parent --ignore-global --ignore-exclude --ignore-files "
    .. "--ignore-messages --require-git --pcre2-unicode", ANYWAY},
  {"-h", "use: --help"},
  {"-V", "use: --version"},
  none = "--pre --pre-glob --hostname-bin --engine --ignore-file --sort --sortr "
    .. "--ignore-file-case-insensitive --one-file-system --max-filesize --include-zero --stop-on-nonmatch --binary "
    .. "--type-clear --generate --pcre2-version --no-unicode --no-pcre2-unicode --path-separator --no-ignore-files "
    .. "--context-separator --field-context-separator --field-match-separator"
}
M.patch = {ref = "GNU patch", takes = "-B -D -F -V -Y -o -r -x -z", none = "--merge --ifdef -D --reject-format"}
M.diff = {
  ref = "GNU diff", takes = "-C -D -I -W -X -x",
  {"-l --paginate", "nearest: diff F G | pr (the status is that of pr)"},
  {"-B or -I with columns side by side", "nearest: diff -B F G (without the columns)"}, none = "--ignore-file-name-case"
}
M.who = {
  ref = "GNU who",
  none = "-a --all -d --dead -l --login --lookup -m -p --process -r --runlevel -s --short -t --time -T -w --mesg -u "
    .. "--users --message --writable"
}
M.column = {
  ref = "util-linux column", takes = "-c -o -s -l -C -H -i -n -N -O -p -r -R -T -W -S",
  {"--input-separator", "use: -s SEPARATOR"},
  {"-h", "use: --help"},
  {"-V", "use: --version"},
  {"--color", "without it: the output has no colours"},
  none = "--table-colorscheme -m --table-maxout -e --table-header-repeat -K --table-header-as-columns -W --table-wrap "
    .. "--wrap-separator -i --tree-id -p --tree-parent -S --use-spaces -C --table-column -E --table-noextreme "
    .. "-T --table-truncate -n --table-name -r --tree --table-empty-lines"
}
M.locale = {
  ref = "the locale of glibc", {"-V", "use: --version"},
  none = "-c --category-name -k --keyword-name -v --verbose -m --charmaps --usage"
}
M.getent = {ref = "the getent of glibc", takes = "-s --service", none = "-A --no-addrconfig -i --no-idn -s --service -v --verbose"}
M.grep = {ref = "GNU grep", takes = "-d -D"}

return M
