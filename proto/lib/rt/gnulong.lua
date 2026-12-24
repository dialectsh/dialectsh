-- SPDX-License-Identifier: MIT
-- The long options of the GNU programs (and procps ps, file) that our toybox applets of those names stand in for:
-- lib/rt/tbopts.lua matches a long option ours abbreviates by GNU's rule over both tables, so a name GNU has, or the
-- start of one, is never read as an abbreviation of another of ours (ls --time is not --time-style; grep --file is
-- not --files-with-matches). Taken from the programs' --help: coreutils 9.12, diffutils 3.12, cpio 2.15, patch
-- 2.8.1, sed 4.10, tar 1.35, findutils 4.11, procps-ng 4.0.7, file 5.48, util-linux 2.42, and the GNU grep 3.11
-- manual. A name here only makes ours hand a call over (or refuse it), never accept one. MIT
return {
  chgrp = [[
    changes dereference from help no-dereference no-preserve-root preserve-root quiet recursive reference silent
    verbose version
  ]],
  chown = [[
    changes dereference from help no-dereference no-preserve-root preserve-root quiet recursive reference silent
    verbose version
  ]],
  cmp = [[
    bytes help ignore-initial print-bytes quiet silent verbose version
  ]],
  cp = [[
    archive attributes-only backup context copy-contents debug dereference force help interactive
    keep-directory-symlink link no-clobber no-dereference no-preserve no-target-directory one-file-system parents
    preserve recursive reflink remove-destination sparse strip-trailing-slashes suffix symbolic-link
    target-directory update verbose version
  ]],
  cpio = [[
    absolute-filenames append block-size create dereference device-independent directory dot extract file
    force-local format help ignore-devno ignore-dirnlink io-size link list make-directories message
    no-absolute-filenames nonmatching no-preserve-owner null numeric-uid-gid only-verify-crc owner pass-through
    pattern-file preserve-modification-time quiet quote-chars quoting-style rename renumber-inodes reproducible
    reset-access-time rsh-command sparse swap swap-bytes swap-halfwords to-stdout unconditional usage verbose
    version warning
  ]],
  cut = [[
    bytes characters complement delimiter fields help no-partial only-delimited output-delimiter version
    whitespace-delimited zero-terminated
  ]],
  date = [[
    date debug file help iso-8601 reference resolution rfc-3339 rfc-email set universal utc version
  ]],
  diff = [[
    brief color context ed exclude exclude-from expand-tabs from-file GTYPE-group-format help horizon-lines ifdef
    ignore-all-space ignore-blank-lines ignore-case ignore-file-name-case ignore-matching-lines ignore-space-change
    ignore-tab-expansion ignore-trailing-space initial-tab label left-column line-format LTYPE-line-format minimal
    new-file no-dereference no-ignore-file-name-case normal paginate palette rcs recursive report-identical-files
    show-c-function show-function-line side-by-side speed-large-files starting-file strip-trailing-cr
    suppress-blank-empty suppress-common-lines tabsize text to-file unidirectional-new-file unified version width
  ]],
  file = [[
    apple brief checking-printout compile debug dereference exclude exclude-quiet extension files-from help
    keep-going list magic-file mime mime-encoding mime-type no-buffer no-dereference no-pad no-sandbox parameter
    preserve-date print0 raw separator special-files uncompress uncompress-noreport version
  ]],
  head = [[
    bytes help lines quiet silent verbose version zero-terminated
  ]],
  install = [[
    backup compare context debug directory group help mode no-target-directory owner preserve-context
    preserve-timestamps strip strip-program suffix target-directory verbose version
  ]],
  ls = [[
    all almost-all author block-size classify color context dereference dereference-command-line
    dereference-command-line-symlink-to-dir directory dired escape file-type format full-time
    group-directories-first help hide hide-control-chars human-readable hyperlink ignore ignore-backups
    indicator-style inode kibibytes literal no-group numeric-uid-gid quote-name quoting-style recursive reverse
    show-control-chars si size sort tabsize time time-style version width zero
  ]],
  mcookie = [[
    file help max-size verbose version
  ]],
  md5sum = [[
    binary check help ignore-missing quiet status strict tag text version warn zero
  ]],
  mkdir = [[
    context help mode parents verbose version
  ]],
  mktemp = [[
    directory dry-run help quiet suffix tmpdir version
  ]],
  mv = [[
    backup context debug exchange force help interactive no-clobber no-copy no-target-directory
    strip-trailing-slashes suffix target-directory update verbose version
  ]],
  nproc = [[
    all help ignore version
  ]],
  patch = [[
    backup backup-if-mismatch basename-prefix batch binary context directory dry-run ed force forward fuzz get help
    ifdef ignore-whitespace input merge no-backup-if-mismatch normal output posix prefix quiet quoting-style
    read-only reject-file reject-format remove-empty-files reverse set-time set-utc silent strip suffix unified
    verbose version version-control
  ]],
  readlink = [[
    canonicalize canonicalize-existing canonicalize-missing help no-newline quiet silent verbose version zero
  ]],
  realpath = [[
    canonicalize canonicalize-existing canonicalize-missing help logical no-symlinks physical quiet relative-base
    relative-to strip version zero
  ]],
  rm = [[
    dir force help interactive no-preserve-root one-file-system preserve-root recursive verbose version
  ]],
  rmdir = [[
    help ignore-fail-on-non-empty parents verbose version
  ]],
  sed = [[
    debug expression file follow-symlinks help in-place line-length null-data posix quiet regexp-extended sandbox
    separate silent unbuffered version
  ]],
  sha1sum = [[
    binary check help ignore-missing quiet status strict tag text version warn zero
  ]],
  sha224sum = [[
    binary check help ignore-missing quiet status strict tag text version warn zero
  ]],
  sha256sum = [[
    binary check help ignore-missing quiet status strict tag text version warn zero
  ]],
  sha384sum = [[
    binary check help ignore-missing quiet status strict tag text version warn zero
  ]],
  sha512sum = [[
    binary check help ignore-missing quiet status strict tag text version warn zero
  ]],
  stat = [[
    cached dereference file-system format help printf terse version
  ]],
  sync = [[
    data file-system help version
  ]],
  tail = [[
    bytes debug follow help lines max-unchanged-stats pid quiet retry silent sleep-interval verbose version
    zero-terminated
  ]],
  tar = [[
    absolute-names acls add-file after-date anchored append atime-preserve auto-compress backup blocking-factor
    block-number bzip2 catenate check-device check-links checkpoint checkpoint-action clamp-mtime compare compress
    concatenate confirmation create delay-directory-restore delete dereference diff directory exclude
    exclude-backups exclude-caches exclude-caches-all exclude-caches-under exclude-from exclude-ignore
    exclude-ignore-recursive exclude-tag exclude-tag-all exclude-tag-under exclude-vcs exclude-vcs-ignores extract
    file files-from force-local format full-time get group group-map gunzip gzip hard-dereference help
    hole-detection ignore-case ignore-command-error ignore-failed-read ignore-zeros incremental index-file
    info-script interactive keep-directory-symlink keep-newer-files keep-old-files label level list
    listed-incremental lzip lzma lzop mode mtime multi-volume newer newer-mtime new-volume-script no-acls
    no-anchored no-auto-compress no-check-device no-delay-directory-restore no-ignore-case no-ignore-command-error
    no-null no-overwrite-dir no-quote-chars no-recursion no-same-owner no-same-permissions no-seek no-selinux
    no-unquote no-verbatim-files-from no-wildcards no-wildcards-match-slash no-xattrs null numeric-owner occurrence
    old-archive one-file-system one-top-level overwrite overwrite-dir owner owner-map pax-option portability posix
    preserve-order preserve-permissions quote-chars quoting-style read-full-records record-size recursion
    recursive-unlink remove-files restrict rmt-command rsh-command same-order same-owner same-permissions seek
    selinux show-defaults show-omitted-dirs show-snapshot-field-ranges show-stored-names show-transformed-names
    skip-old-files sort sparse sparse-version starting-file strip-components suffix tape-length test-label
    to-command to-stdout totals touch transform uncompress ungzip unlink-first unquote update usage
    use-compress-program utc verbatim-files-from verbose verify version volno-file warning wildcards
    wildcards-match-slash xattrs xattrs-exclude xattrs-include xform xz zstd
  ]],
  timeout = [[
    foreground help kill-after preserve-status signal verbose version
  ]],
  xargs = [[
    arg-file delimiter eof exit help interactive max-args max-chars max-lines max-procs no-run-if-empty null
    open-tty process-slot-var replace show-limits verbose version
  ]],
  ps = [[
    cols columns context cumulative delimiter deselect forest format group Group headers help lines no-headers pid
    ppid quick-pid rows sid signames sort tty user User version width
  ]],
  grep = [[
    after-context basic-regexp before-context binary binary-files byte-offset color colour context count
    dereference-recursive devices directories exclude exclude-dir exclude-from extended-regexp file
    files-with-matches files-without-match fixed-strings group-separator help ignore-case include initial-tab
    invert-match label line-buffered line-number line-regexp max-count no-filename no-group-separator
    no-ignore-case no-messages null null-data only-matching perl-regexp quiet recursive regexp silent text version
    with-filename word-regexp
  ]],
  egrep = [[
    after-context basic-regexp before-context binary binary-files byte-offset color colour context count
    dereference-recursive devices directories exclude exclude-dir exclude-from extended-regexp file
    files-with-matches files-without-match fixed-strings group-separator help ignore-case include initial-tab
    invert-match label line-buffered line-number line-regexp max-count no-filename no-group-separator
    no-ignore-case no-messages null null-data only-matching perl-regexp quiet recursive regexp silent text version
    with-filename word-regexp
  ]],
  fgrep = [[
    after-context basic-regexp before-context binary binary-files byte-offset color colour context count
    dereference-recursive devices directories exclude exclude-dir exclude-from extended-regexp file
    files-with-matches files-without-match fixed-strings group-separator help ignore-case include initial-tab
    invert-match label line-buffered line-number line-regexp max-count no-filename no-group-separator
    no-ignore-case no-messages null null-data only-matching perl-regexp quiet recursive regexp silent text version
    with-filename word-regexp
  ]],
  -- (from the --help of coreutils 9.7 in Debian 13)
  ln = [[
    backup directory force help interactive logical no-dereference no-target-directory physical relative suffix
    symbolic target-directory verbose version
  ]],
  touch = [[
    date help no-create no-dereference reference time version
  ]],
  chmod = [[
    changes dereference help no-dereference no-preserve-root preserve-root quiet recursive reference silent verbose
    version
  ]],
  cat = [[
    help number number-nonblank show-all show-ends show-nonprinting show-tabs squeeze-blank version
  ]],
  wc = [[
    bytes chars debug files0-from help lines max-line-length total version words
  ]],
  sort = [[
    batch-size buffer-size check compress-program debug dictionary-order field-separator files0-from
    general-numeric-sort help human-numeric-sort ignore-case ignore-leading-blanks ignore-nonprinting key merge
    month-sort
    numeric-sort output parallel random-sort random-source reverse sort stable temporary-directory unique version
    version-sort zero-terminated
  ]],
  uniq = [[
    all-repeated check-chars count group help ignore-case repeated skip-chars skip-fields unique version zero-terminated
  ]],
  paste = [[
    delimiters help serial version zero-terminated
  ]],
  tr = [[
    complement delete help squeeze-repeats truncate-set1 version
  ]],
  tee = [[
    append help ignore-interrupts output-error version
  ]],
  seq = [[
    equal-width format help separator version
  ]],
  basename = [[
    help multiple suffix version zero
  ]],
  dirname = [[
    help version zero
  ]],
  od = [[
    address-radix endian format help output-duplicates read-bytes skip-bytes strings traditional version width
  ]],
  cksum = [[
    algorithm base64 check debug help ignore-missing length quiet raw status strict tag untagged version warn zero
  ]],
  df = [[
    all block-size exclude-type help human-readable inodes local no-sync output portability print-type si sync total
    type version
  ]],
  du = [[
    all apparent-size block-size bytes count-links dereference dereference-args exclude exclude-from files0-from
    help human-readable inodes max-depth no-dereference null one-file-system separate-dirs si summarize threshold
    time time-style total version
  ]],
  comm = [[
    check-order help nocheck-order output-delimiter total version zero-terminated
  ]],
  nl = [[
    body-numbering footer-numbering header-numbering help join-blank-lines line-increment no-renumber number-format
    number-separator number-width section-delimiter starting-line-number version
  ]],
  tac = [[
    before help regex separator version
  ]],
  id = [[
    context group groups help name real user version zero
  ]],
  truncate = [[
    help io-blocks no-create reference size version
  ]],
  expand = [[
    help initial tabs version
  ]],
  mkfifo = [[
    context help mode version
  ]],
  link = [[
    help version
  ]],
  unlink = [[
    help version
  ]],
  tsort = [[
    help version
  ]],
  sleep = [[
    help version
  ]],
  uname = [[
    all hardware-platform help kernel-name kernel-release kernel-version machine nodename operating-system processor
    version
  ]],
  whoami = [[
    help version
  ]],
  tty = [[
    help quiet silent version
  ]],
  base64 = [[
    decode help ignore-garbage version wrap
  ]],
  base32 = [[
    decode help ignore-garbage version wrap
  ]],
  mknod = [[
    context help mode version
  ]],
}
