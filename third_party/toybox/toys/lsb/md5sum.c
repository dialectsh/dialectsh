/* md5sum.c - Calculate hashes md5, sha1, sha224, sha256, sha384, sha512.
 *
 * Copyright 2012, 2021 Rob Landley <rob@landley.net>
 *
 * See http://refspecs.linuxfoundation.org/LSB_4.1.0/LSB-Core-generic/LSB-Core-generic/md5sum.html
 * and http://www.ietf.org/rfc/rfc1321.txt
 * and http://www.ietf.org/rfc/rfc4634.txt
 *
 * They're combined this way to share infrastructure, and because md5sum is
 * a LSB standard command (but sha1sum and newer hashes are a good idea,
 * see http://valerieaurora.org/hash.html).
 *
 * We optionally use openssl (or equivalent) to access assembly optimized
 * versions of these functions, but provide a built-in version to reduce
 * required dependencies.
 *
 * coreutils supports --status but not -s, busybox supports -s but not --status

USE_MD5SUM(NEWTOY(md5sum, "\377(ignore-missing)\376(strict)\375(quiet)\374(tag)z(zero)w(warn)t(text)b(binary)c(check)s(status)[!bc]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))
USE_SHA1SUM(OLDTOY(sha1sum, md5sum, TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))
USE_SHA224SUM(OLDTOY(sha224sum, md5sum, TOYFLAG_USR|TOYFLAG_BIN))
USE_SHA256SUM(OLDTOY(sha256sum, md5sum, TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))
USE_SHA384SUM(OLDTOY(sha384sum, md5sum, TOYFLAG_USR|TOYFLAG_BIN))
USE_SHA512SUM(OLDTOY(sha512sum, md5sum, TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config MD5SUM
  bool "md5sum"
  default y
  help
    usage: ???sum [-bcs] [FILE]...

    Calculate hash for each input file, reading from stdin if none, writing
    hexadecimal digits to stdout for each input file (md5=32 hex digits,
    sha1=40, sha224=56, sha256=64, sha384=96, sha512=128) followed by filename.

    -b	Binary mode: " *" before the name (coreutils)
    -c	Check each line of each FILE is the same hash+filename we'd output
    -s	No output, exit status 0 if all hashes match, 1 otherwise

config SHA1SUM
  bool "sha1sum"
  default y
  help
    See md5sum

config SHA224SUM
  bool "sha224sum"
  default y
  help
    See md5sum

config SHA256SUM
  bool "sha256sum"
  default y
  help
    See md5sum

config SHA384SUM
  bool "sha384sum"
  default y
  help
    See md5sum

config SHA512SUM
  bool "sha512sum"
  default y
  help
    See md5sum
*/

#define FORCE_FLAGS
#define FOR_md5sum
#include "toys.h"

GLOBALS(
  int sawline, bad, unread, mismatch, lineno, escaped, verified;
  char *name;
)

// dialectsh: the algorithm's name as GNU's --tag and messages give it (MD5, SHA256)
static char *algo_name(void)
{
  char *s = toys.which->name, *d = libbuf;

  while (*s && strcmp(s, "sum")) *d++ = toupper(*s++);
  *d = 0;

  return libbuf;
}

// a name with \, newline or carriage return escaped, as GNU writes it
static void put_name(char *name, int escape)
{
  char *p;

  if (!escape) fputs(name, stdout);
  else for (p = name; *p; p++) {
    if (*p=='\\') fputs("\\\\", stdout);
    else if (*p=='\n') fputs("\\n", stdout);
    else if (*p=='\r') fputs("\\r", stdout);
    else putchar(*p);
  }
}

// Callback for loopfiles()
// Call builtin or lib hash function, then display output if necessary
static int hash_one(int fd)
{
  return hash_by_name(fd, toys.which->name, toybuf);
}

static void do_hash(int fd, char *name)
{
  char *p;

  if (hash_one(fd)) {
    // dialectsh: a failed read gives no record (the status is nonzero), and
    // its reason, as GNU
    perror_msg_raw(name);
    toys.exitval = 1;
    return;
  }

  // dialectsh: -b is binary mode as coreutils, " *" before the name;
  // a name with a backslash or newline is escaped, the record starts with '\\'
  // (not under -z); --tag writes ALGO (NAME) = HASH
  if (!name) return;
  p = (!FLAG(z) && strpbrk(name, "\\\n\r")) ? "\\" : "";
  if (FLAG(X7C)) {
    printf("%s%s (", p, algo_name());
    put_name(name, *p);
    printf(") = %s", toybuf);
  } else {
    printf("%s%s %c", p, toybuf, FLAG(b) ? '*' : ' ');
    put_name(name, *p);
  }
  putchar(FLAG(z) ? 0 : '\n');
}

// Decode a plain or tagged record and return the filename in place.
static char *checksum_name(char **digest, int len)
{
  char *p = *digest, *name, *end, *algorithm = toys.which->name;
  int escaped, tag = strlen(algorithm)-3;

  // dialectsh: leading blanks are allowed, as coreutils
  while (isblank(*p)) p++;
  TT.escaped = escaped = *p=='\\';
  p += escaped;
  if (!strncasecmp(p, algorithm, tag)) {
    p += tag;
    if (*p==' ') p++;
    if (*p++!='(') return 0;
    name = p;
    // Find the final ')' so parentheses inside a filename remain literal.
    end = strrchr(name, ')');
    if (!end || end==name) return 0;
    *end++ = 0;
    while (isblank(*end)) end++;
    if (*end++!='=') return 0;
    while (isblank(*end)) end++;
    if (strlen(end)!=len) return 0;
    *digest = end;
    for (p = *digest; *p; p++) if (!isxdigit(*p)) return 0;
  } else {
    *digest = p;
    while (isxdigit(*p)) p++;
    // (dialectsh: a tab separates as a space does, as coreutils)
    if (p-*digest!=len || !isblank(*p)) return 0;
    *p++ = 0;
    name = p+(*p==' ' || *p=='*');
    if (!*name) return 0;
  }
  if (escaped) {
    for (p = end = name; *p; p++) {
      if (*p!='\\') *end++ = *p;
      else if (*++p=='\\') *end++ = '\\';
      else if (*p=='n') *end++ = '\n';
      else if (*p=='r') *end++ = '\r';
      else return 0;
    }
    *end = 0;
  }

  return name;
}

static void do_c_line(char *line)
{
  int fail = 0, fd, len = 0;
  char *name, *n = toys.which->name;

  if (strstart(&n, "sha")) len = atoi(n)==1 ? 40 : atoi(n)/4;
  else len = 32;
  TT.lineno++;
  if (!(name = checksum_name(&line, len))) {
    TT.bad++;
    // (dialectsh: -w tells each one, as GNU)
    if (FLAG(w)) {
      fflush(stdout);
      fprintf(stderr, "%s: %s: %d: improperly formatted %s checksum line\n", toys.which->name, TT.name,
        TT.lineno, algo_name());
    }
    return;
  }

  fd = !strcmp(name, "-") ? 0 : open(name, O_RDONLY);

  TT.sawline = 1;
  // (dialectsh: --ignore-missing passes over a file that is not there)
  if (fd==-1 && errno==ENOENT && FLAG(X7F)) return;
  TT.verified = 1;
  if (fd==-1) {
    fflush(stdout);
    perror_msg_raw(name);
    TT.unread++;
    toys.exitval = 1;
    if (!FLAG(s)) printf("%s: FAILED open or read\n", name);
    return;
  }
  if (hash_one(fd)) {
    // dialectsh: a failed read is not a match, nor an OK
    TT.unread++;
    toys.exitval = 1;
    if (!FLAG(s)) printf("%s: FAILED open or read\n", name);
    if (fd>0) close(fd);
    return;
  }
  if (strcasecmp(line, toybuf)) {
    toys.exitval = fail = 1;
    TT.mismatch++;
  }
  // (dialectsh: --quiet leaves out OK; a name that needs it is printed
  // escaped, one that was escaped needlessly plain, as coreutils)
  if (!FLAG(s) && !(FLAG(X7D) && !fail)) {
    TT.escaped = !!strpbrk(name, "\\\n\r");
    if (TT.escaped) putchar('\\');
    put_name(name, TT.escaped);
    printf(": %s\n", fail ? "FAILED" : "OK");
  }
  if (fd>0) close(fd);
}

static void c_warn(int n, char *one, char *more)
{
  if (!n || FLAG(s)) return;
  fflush(stdout);
  fprintf(stderr, "%s: WARNING: %d %s\n", toys.which->name, n, n==1 ? one : more);
}

// Used instead of loopfiles_line to report error on files containing no hashes.
static void do_c_file(char *name)
{
  FILE *fp = !strcmp(name, "-") ? stdin : fopen(name, "r");
  char *line;

  if (!fp) return perror_msg_raw(name);

  TT.sawline = TT.bad = TT.unread = TT.mismatch = TT.lineno = TT.verified = 0;
  TT.name = name;

  for (;;) {
    if (!(line = xgetline(fp))) break;
    do_c_line(line);
    free(line);
  }
  if (fp!=stdin) fclose(fp);

  if (!TT.sawline) {
    fflush(stdout);
    error_msg("%s: no properly formatted checksum lines found", name);
    return;
  }
  if (TT.bad && FLAG(X7E)) toys.exitval = 1;
  if (FLAG(X7F) && !TT.verified) {
    fflush(stdout);
    error_msg("%s: no file was verified", name);
  }
  c_warn(TT.bad, "line is improperly formatted", "lines are improperly formatted");
  c_warn(TT.unread, "listed file could not be read", "listed files could not be read");
  c_warn(TT.mismatch, "computed checksum did NOT match", "computed checksums did NOT match");
}

void md5sum_main(void)
{
  int i;

  // -c with no file reads the list from stdin, as GNU does (do_c_file warns about mismatches)
  if (FLAG(c)) {
    // (dialectsh: --tag does not go with -c, GNU's words)
    if (FLAG(X7C))
      help_exit("the --tag option is meaningless when verifying checksums");
    if (!*toys.optargs) do_c_file("-");
    for (i = 0; toys.optargs[i]; i++) do_c_file(toys.optargs[i]);
  } else {
    if (FLAG(s)) error_exit("-s only with -c");
    loopfiles(toys.optargs, do_hash);
  }
}
