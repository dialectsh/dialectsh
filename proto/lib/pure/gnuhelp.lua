-- SPDX-License-Identifier: MIT
-- --help and --version of the utilities that stand in for GNU grep, sed, diffutils and patch: GNU's layout (the
-- usage line, the options by group, the closing notes), our own words, and a version line that names dialectsh
-- and the GNU release whose behaviour it follows (scripts that look for "GNU" or take the last word still work). MIT
local M = {}

function M.version(name, gnu)
  return name .. " (dialectsh) " .. R.VERSION .. ", compatible with " .. gnu .. "\n" ..
    "Copyright (C) the dialectsh authors.\n" ..
    "License MIT: <https://opensource.org/license/mit>.\n" ..
    "This is free software: you are free to change and redistribute it.\n" ..
    "There is NO WARRANTY, to the extent permitted by law.\n"
end

local TEXT = {}

TEXT.grep = [==[
Usage: grep [OPTION]... PATTERNS [FILE]...
Search for PATTERNS in each FILE.
Example: grep -i 'hello world' menu.h main.c
PATTERNS may hold several patterns, one a line.

Pattern selection and interpretation:
  -E, --extended-regexp     PATTERNS are POSIX extended regular expressions
  -F, --fixed-strings       PATTERNS are plain strings
  -G, --basic-regexp        PATTERNS are POSIX basic regular expressions (default)
  -P, --perl-regexp         PATTERNS are Perl-compatible regular expressions
  -e, --regexp=PATTERNS     match PATTERNS (may be given more than once)
  -f, --file=FILE           read the patterns from FILE, one a line
  -i, --ignore-case         make upper and lower case match each other
      --no-ignore-case      tell upper and lower case apart (default)
  -w, --word-regexp         a match must be a whole word
  -x, --line-regexp         a match must be the whole line
  -z, --null-data           lines of input end in a NUL byte, not a newline

Miscellaneous:
  -s, --no-messages         do not report missing or unreadable files
  -v, --invert-match        select the lines that do not match
  -V, --version             print the version and exit
      --help                print this help and exit

Output control:
  -m, --max-count=NUM       stop after NUM selected lines
  -b, --byte-offset         put the byte offset before each output line
  -n, --line-number         put the line number before each output line
      --line-buffered       flush the output after every line
  -H, --with-filename       put the file name before each output line
  -h, --no-filename         leave the file name out
      --label=LABEL         the name to show for standard input
  -o, --only-matching       print only the matched (non-empty) parts of lines
  -q, --quiet, --silent     print nothing; the status tells whether a line matched
      --binary-files=TYPE   treat binary files as TYPE:
                            'binary', 'text', or 'without-match'
  -a, --text                the same as --binary-files=text
  -I                        the same as --binary-files=without-match
  -d, --directories=ACTION  what to do with a directory:
                            ACTION is 'read', 'recurse', or 'skip'
  -D, --devices=ACTION      what to do with devices, FIFOs and sockets:
                            ACTION is 'read' or 'skip'
  -r, --recursive           the same as --directories=recurse
  -R, --dereference-recursive  the same, following every symbolic link
      --include=GLOB        search only the files whose name matches GLOB
      --exclude=GLOB        skip the files whose name matches GLOB
      --exclude-from=FILE   skip the files that match a pattern in FILE
      --exclude-dir=GLOB    skip the directories whose name matches GLOB
  -L, --files-without-match  print only the names of files with no selected line
  -l, --files-with-matches  print only the names of files with a selected line
  -c, --count               print only the number of selected lines of each file
  -T, --initial-tab         align the line contents with a tab
  -Z, --null                end each file name with a NUL byte

Context control:
  -B, --before-context=NUM  print NUM lines before each match
  -A, --after-context=NUM   print NUM lines after each match
  -C, --context=NUM         print NUM lines before and after each match
  -NUM                      the same as --context=NUM
      --group-separator=SEP  print SEP between groups of context lines
      --no-group-separator  print nothing between groups of context lines
      --color[=WHEN],
      --colour[=WHEN]       highlight the matches; WHEN is 'always', 'never',
                            or 'auto'
  -U, --binary              keep the carriage return before a newline

With FILE '-' standard input is read. With no FILE, '.' is searched when
recursive and standard input otherwise. With fewer than two FILEs, -h is assumed.
The exit status is 0 when a line is selected, 1 otherwise, and 2 after an error
(unless -q is given and a line is selected).

dialectsh home page: <https://github.com/dialectsh/dialectsh>
]==]

TEXT.sed = [==[
Usage: sed [OPTION]... {script-only-if-no-other-script} [input-file]...

  -n, --quiet, --silent
                 print the pattern space only when a command asks for it
      --debug
                 accepted; prints no trace here
  -e script, --expression=script
                 add the commands of script
  -f script-file, --file=script-file
                 add the commands read from script-file
  --follow-symlinks
                 with -i, edit the file a symbolic link points to
  -i[SUFFIX], --in-place[=SUFFIX]
                 replace each file by its edited copy (a backup with SUFFIX)
  -l N, --line-length=N
                 wrap the output of the `l' command at N characters
  --posix
                 turn off the GNU extensions
  -E, -r, --regexp-extended
                 extended regular expressions in the script
                 (-E is the portable spelling).
  -s, --separate
                 treat each file on its own instead of as one long stream
      --sandbox
                 refuse the e, r and w commands
  -u, --unbuffered
                 write each line out as soon as it is done
  -z, --null-data
                 lines end in a NUL byte instead of a newline
      --help     print this help and exit
      --version  print the version and exit

Without -e, --expression, -f or --file, the first operand that is not an
option is the script. The other operands are the input files; without any,
standard input is read.

dialectsh home page: <https://github.com/dialectsh/dialectsh>
]==]

TEXT.diff = [==[
Usage: diff [OPTION]... FILES
Compare FILES line by line.

Mandatory arguments to long options are mandatory for short options too.
      --normal                  the normal output (the default)
  -q, --brief                   say only whether the files differ
  -s, --report-identical-files  say so when the files are the same
  -c, -C NUM, --context[=NUM]   copied context, NUM lines of it (3 by default)
  -u, -U NUM, --unified[=NUM]   unified context, NUM lines of it (3 by default)
  -e, --ed                      an ed script
  -n, --rcs                     an RCS diff
  -y, --side-by-side            two columns
  -W, --width=NUM               at most NUM columns (130 by default)
      --left-column             common lines only in the left column
      --suppress-common-lines   leave the common lines out

  -p, --show-c-function         name the C function of each change
  -F, --show-function-line=RE   show the last line before a change matching RE
      --label LABEL             LABEL in place of a file name and time
                                  (once for each file)

  -t, --expand-tabs             turn tabs into spaces in the output
  -T, --initial-tab             start each line's text with a tab
      --tabsize=NUM             tab stops every NUM columns (8 by default)
      --suppress-blank-empty    no space or tab before an empty output line
  -l, --paginate                not supported here: pipe the output through pr

  -r, --recursive                 compare subdirectories too
      --no-dereference            do not follow symbolic links
  -N, --new-file                  a missing file is an empty one
      --unidirectional-new-file   a missing first file is an empty one
  -x, --exclude=PAT               skip the files whose name matches PAT
  -X, --exclude-from=FILE         skip the files matching a pattern in FILE
  -S, --starting-file=FILE        accepted (start with FILE in a directory)
      --from-file=FILE1           compare FILE1 with each operand
      --to-file=FILE2             compare each operand with FILE2

  -i, --ignore-case               upper and lower case are the same
  -E, --ignore-tab-expansion      tabs and the spaces they expand to are the same
  -Z, --ignore-trailing-space     ignore blanks at the end of a line
  -b, --ignore-space-change       ignore changes in the amount of blanks
  -w, --ignore-all-space          ignore all blanks
  -B, --ignore-blank-lines        ignore changes whose lines are all blank
  -I, --ignore-matching-lines=RE  ignore changes whose lines all match RE

  -a, --text                      read every file as text
      --strip-trailing-cr         drop a carriage return at the end of a line

  -D, --ifdef=NAME                the merged file with '#ifdef NAME' around changes
      --GTYPE-group-format=GFMT   the format of GTYPE groups of lines
      --line-format=LFMT          the format of every line
      --LTYPE-line-format=LFMT    the format of LTYPE lines
    (GTYPE: old, new, changed, unchanged; LTYPE: old, new, unchanged)

      --color[=WHEN]              colour the output; WHEN is 'never', 'always',
                                    or 'auto' (the default)
      --palette=PALETTE           the colours: rs, hd, ad, de, ln as SGR codes

  -d, --minimal            accepted (the edits found are already short)
      --horizon-lines=NUM  accepted
  -H, --speed-large-files  accepted

      --help               print this help and exit
  -v, --version            print the version and exit

FILES are 'FILE1 FILE2', 'DIR1 DIR2', 'DIR FILE' or 'FILE DIR'.
With --from-file or --to-file there may be any number of operands.
A FILE of '-' is standard input.
The exit status is 0 when the inputs are the same, 1 when they differ and 2 after
an error.

dialectsh home page: <https://github.com/dialectsh/dialectsh>
]==]

TEXT.cmp = [==[
Usage: cmp [OPTION]... FILE1 [FILE2 [SKIP1 [SKIP2]]]
Compare two files byte by byte.

SKIP1 and SKIP2, if given, are the numbers of bytes to skip at the start of
each file (0 by default).

Mandatory arguments to long options are mandatory for short options too.
  -b, --print-bytes          print the bytes that differ
  -i, --ignore-initial=SKIP         skip the first SKIP bytes of both inputs
  -i, --ignore-initial=SKIP1:SKIP2  skip SKIP1 bytes of FILE1 and SKIP2 of FILE2
  -l, --verbose              print the place and the values of every difference
  -n, --bytes=LIMIT          compare at most LIMIT bytes
  -s, --quiet, --silent      print nothing; the status tells
      --help                 print this help and exit
  -v, --version              print the version and exit

A SKIP or LIMIT may end in kB (1000), K (1024), MB, M, GB, G and so on for
T, P, E, Z, Y.

With FILE '-' or no FILE2, standard input is read.
The exit status is 0 when the inputs are the same, 1 when they differ and 2 after
an error.

dialectsh home page: <https://github.com/dialectsh/dialectsh>
]==]

TEXT.diff3 = [==[
Usage: diff3 [OPTION]... MYFILE OLDFILE YOURFILE
Compare three files line by line.

Mandatory arguments to long options are mandatory for short options too.
  -A, --show-all              all changes, conflicts in brackets
  -e, --ed                    an ed script that brings the changes from OLDFILE
                                to YOURFILE into MYFILE
  -E, --show-overlap          as -e, conflicts in brackets
  -3, --easy-only             as -e, only the changes that do not overlap
  -x, --overlap-only          as -e, only the changes that overlap
  -X                          as -x, conflicts in brackets
  -i                          end the ed script with 'w' and 'q'
  -m, --merge                 the merged file (-A unless another is given)

  -a, --text                  read every file as text
      --strip-trailing-cr     drop a carriage return at the end of a line
  -T, --initial-tab           start each line's text with a tab
      --diff-program=PROGRAM  accepted
  -L, --label=LABEL           LABEL in place of a file name (up to three times)

      --help                  print this help and exit
  -v, --version               print the version and exit

Without -AeExXm3 the output is a plain report of the differences.
A FILE of '-' is standard input.
The exit status is 0 on success, 1 when there are conflicts and 2 after an error.

dialectsh home page: <https://github.com/dialectsh/dialectsh>
]==]

TEXT.sdiff = [==[
Usage: sdiff [OPTION]... FILE1 FILE2
Show FILE1 and FILE2 side by side, and merge them.

Mandatory arguments to long options are mandatory for short options too.
  -o, --output=FILE            merge into FILE, asking which side to keep

  -i, --ignore-case            upper and lower case are the same
  -E, --ignore-tab-expansion   tabs and the spaces they expand to are the same
  -Z, --ignore-trailing-space  ignore blanks at the end of a line
  -b, --ignore-space-change    ignore changes in the amount of blanks
  -W, --ignore-all-space       ignore all blanks
  -B, --ignore-blank-lines     ignore changes whose lines are all blank
  -I, --ignore-matching-lines=RE  ignore changes whose lines all match RE
      --strip-trailing-cr      drop a carriage return at the end of a line
  -a, --text                   read every file as text

  -w, --width=NUM              at most NUM columns (130 by default)
  -l, --left-column            common lines only in the left column
  -s, --suppress-common-lines  leave the common lines out

  -t, --expand-tabs            turn tabs into spaces in the output
      --tabsize=NUM            tab stops every NUM columns (8 by default)

  -d, --minimal                accepted
  -H, --speed-large-files      accepted
      --diff-program=PROGRAM   not supported

      --help                   print this help and exit
  -v, --version                print the version and exit

A FILE of '-' is standard input.
The exit status is 0 when the inputs are the same, 1 when they differ and 2 after
an error.

dialectsh home page: <https://github.com/dialectsh/dialectsh>
]==]

TEXT.patch = [==[
Usage: patch [OPTION]... [ORIGFILE [PATCHFILE]]

Input options:

  -p NUM  --strip=NUM  Strip NUM leading components from the file names.
  -F LINES  --fuzz LINES  Accept up to LINES lines of context that do not match.
  -l  --ignore-whitespace  Let blanks differ between the patch and the file.

  -c  --context  Read the patch as a context diff.
  -e  --ed  Read the patch as an ed script.
  -n  --normal  Read the patch as a normal diff.
  -u  --unified  Read the patch as a unified diff.

  -N  --forward  Skip patches that seem reversed or already applied.
  -R  --reverse  The patch was made with the files swapped.

  -i PATCHFILE  --input=PATCHFILE  Read the patch from PATCHFILE.

Output options:

  -o FILE  --output=FILE  Write the patched files to FILE.
  -r FILE  --reject-file=FILE  Write the rejected hunks to FILE.

  -D NAME  --ifdef=NAME  Write '#ifdef NAME' around the changes.
  --merge  Write conflict markers instead of reject files.
  -E  --remove-empty-files  Remove the files that become empty.

  -Z  --set-utc  Set the times of the patched files from the patch, in UTC.
  -T  --set-time  The same, in local time.

Backup and version control options:

  -b  --backup  Keep the original of each file.
  -V STYLE  --version-control=STYLE  Name backups with STYLE.
  -B PREFIX  --prefix=PREFIX  Put PREFIX before a backup's name.
  -z SUFFIX  --suffix=SUFFIX  Put SUFFIX after a backup's name.

Miscellaneous options:

  -t  --batch  Ask no questions; skip patches that seem reversed.
  -f  --force  Ask no questions; apply them anyway.
  -s  --quiet  --silent  Print only the errors.
  --verbose  Tell more about what is done.
  --dry-run  Change no file; print what would happen.
  --posix  Follow POSIX.

  -d DIR  --directory=DIR  Change to DIR first.
  --reject-format=FORMAT  Write rejects as a 'context' or 'unified' diff.
  --binary  Accepted (files are always read as they are).

  -v  --version  Print the version and exit.
  --help  Print this help and exit.

dialectsh home page: <https://github.com/dialectsh/dialectsh>
]==]

-- the help text of NAME
function M.text(name)
  return TEXT[name]
end

return M
