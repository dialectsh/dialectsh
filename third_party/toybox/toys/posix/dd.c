/* dd.c - convert/copy a file
 *
 * Copyright 2013 Ashwini Kumar <ak.ashwini@gmail.com>
 * Copyright 2013 Kyungwan Han <asura321@gmail.com>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/dd.html
 *
 * Deviations from posix: no conversions, no cbs=
 * TODO: seek=n with unseekable output? (Read output and... write it back?)

USE_DD(NEWTOY(dd, 0, TOYFLAG_USR|TOYFLAG_BIN))

config DD
  bool "dd"
  default y
  help
    usage: dd [if|of=FILE] [ibs|obs|bs|count|seek|skip=N] [conv|status|iflag|oflag=FLAG[,FLAG...]]

    Copy/convert blocks of data from input to output, with the following
    keyword=value modifiers (and their default values):

    if=FILE  Read FILE (stdin)          of=FILE  Write to FILE (stdout)
       bs=N  Block size in bytes (512)  count=N  Stop after copying N blocks (all)
      ibs=N  Input block size (bs=)       obs=N  Output block size (bs=)
     skip=N  Skip N input blocks (0)     seek=N  Skip N output blocks (0)

    Each =N value accepts the normal unit suffixes (see toybox --help).
    The x in a product multiplies decimal factors. 0x2 means zero.
    For count, skip and seek, append B to a decimal number to count bytes.
    Without conv=notrunc, a seek shorter than one output block truncates
    of=FILE on open. Inherited output is never truncated by dd.

    These modifiers take a comma separated list of potential options:

    iflag=
      count_bytes count=N is in bytes   direct   Skip caches
      skip_bytes  skip=N is in bytes
    oflag=
      append      Append to file        direct   Skip caches
      seek_bytes  seek=N is in bytes
    status=noxfer,none             don't show transfer rate, no summary info
    conv=
      notrunc  Don't truncate output    noerror  Continue after read errors
      sync     Zero pad short reads     fsync    Flush output to disk at end
      nocreat  Fail if of=FILE missing
*/

#define FOR_dd
#include "toys.h"

GLOBALS(
  // Display fields
  int show_xfer, show_records;
  unsigned long long bytes, in_full, in_part, out_full, out_part, start;
)

struct dd_flag {
  char *name;
};

static const struct dd_flag dd_conv[] = TAGGED_ARRAY(DD_conv,
  {"fsync"}, {"noerror"}, {"notrunc"}, {"sync"}, {"nocreat"}, {"ucase"}, {"lcase"}, // TODO sparse excl
);

// (dialectsh: GNU's iflag=fullblock and oflag=sync, dsync)
static const struct dd_flag dd_iflag[] = TAGGED_ARRAY(DD_iflag,
  {"count_bytes"}, {"direct"}, {"skip_bytes"}, {"fullblock"},
);

static const struct dd_flag dd_oflag[] = TAGGED_ARRAY(DD_oflag,
  {"append"}, {"direct"}, {"seek_bytes"}, {"sync"}, {"dsync"},
);

static void status()
{
  unsigned long long now = millitime()-TT.start ? : 1, bytes = TT.bytes*1000;

  if (TT.show_records)
    fprintf(stderr, "%llu+%llu records in\n%llu+%llu records out\n",
            TT.in_full, TT.in_part, TT.out_full, TT.out_part);

  if (TT.show_xfer) {
    // (dialectsh: GNU's size words: none under 1000 bytes, then the SI size
    // and from 1024 bytes the IEC one too, "1500 bytes (1.5 kB, 1.5 KiB)")
    fprintf(stderr, "%llu bytes ", TT.bytes);
    if (TT.bytes >= 1000) {
      char *si = "kMGTPE", *v[2] = {toybuf, toybuf+64};
      int k, b;

      for (b = 0; b < 2; b++) {
        double x = TT.bytes;

        for (k = -1; x >= (b ? 1024 : 1000) && k < 5; k++) x /= b ? 1024 : 1000;
        if (x < 9.95) sprintf(v[b], "%.1f %c%s", x, b ? toupper(si[k]) : si[k], b ? "iB" : "B");
        else sprintf(v[b], "%.0f %c%s", x, b ? toupper(si[k]) : si[k], b ? "iB" : "B");
      }
      if (TT.bytes < 1024) fprintf(stderr, "(%s) ", v[0]);
      else fprintf(stderr, "(%s, %s) ", v[0], v[1]);
    }
    fprintf(stderr, "copied, ");
    // (the time as %g seconds and the rate in SI units from kB, as GNU)
    {
      double rate = TT.bytes*1000.0/now/1000;
      int k = 0;

      while (rate >= 1000 && k < 5) rate /= 1000, k++;
      fprintf(stderr, "%g s, %.*f %cB/s\n", now/1000.0, rate < 100 ? 1 : 0, rate,
        "kMGTPE"[k]);
    }
    (void)bytes;
  }
}

static void parse_flags(char *what, char *arg,
    const struct dd_flag* flags, int flag_count, unsigned *result)
{
  char *pre = xstrdup(arg);
  int i;

  for (i = 0; i<flag_count; ++i)
    while (comma_remove(pre, flags[i].name)) *result |= 1<<i;
  if (*pre) error_exit("bad %s=%s", what, pre);
  free(pre);
}

// Multiply detecting overflow.
static unsigned long long overmul(unsigned long long x, unsigned long long y)
{
  if (y>LLONG_MAX || (x && y>LLONG_MAX/x)) error_exit("overflow");

  return x*y;
}

// Split decimal products before atolx can read 0x as a hex prefix.
static unsigned long long argxarg(char *arg, int cap, int *bytes)
{
  long long ll = 1;
  int warn = 0;
  char x QUIET, *s, *new;

  if (bytes) *bytes = 0;
  arg = xstrdup(arg);
  for (new = s = arg;; new = s+1) {
    if ((s = strchr(new, 'x'))) {
      if (s==new) break;
      if (s==new+1 && *new=='0') warn = 1;
      x = *s;
      *s = 0;
    }
    // Reject a minus before conversion can lose it on zero or a suffix.
    if (new[strspn(new, " \t\r\n\v\f")]=='-') error_exit("bad factor %s", new);
    // A decimal factor ending in B selects bytes. atolx folds B to b
    // (512), so handle it here before applying any block multiplier.
    if (strchr(new, 'B')) {
      size_t n = strspn(new, "0123456789");

      if (!n || strcmp(new+n, "B")) error_exit("invalid number: '%s'", arg);
      new[n] = 0;
      if (bytes) *bytes = 1;
    }
    ll = overmul(ll, atolx(new));
    if (s) *s = x;
    else break;
  }
  if (warn) fprintf(stderr, "dd: warning: '0x' is a zero multiplier; use '00x' if that is intended\n");
  if (s || ll<cap || ll>(cap ? LONG_MAX : LLONG_MAX)) error_exit("invalid number: '%s'", arg);
  free(arg);

  return ll;
}


// Point 1 or 2 iovec at len bytes at buf, starting at "start" and wrapping
// around at buflen.
int iovwrap(char *buf, unsigned long long buflen, unsigned long long start,
  unsigned long long len, struct iovec *iov)
{
  iov[0].iov_base = buf + start;
  iov[0].iov_len = len;
  if (start+len<=buflen) return 1;

  iov[1].iov_len = len-(iov[0].iov_len = buflen-start);
  iov[1].iov_base = buf;

  return 2;
}

void dd_main()
{
  char **args, *arg, *iname = 0, *oname = 0, *buf, *base;
  unsigned long long bs = 0, seek = 0, skip = 0, ibs = 512, obs = 512,
    count = ULLONG_MAX, buflen;
  long long len;
  struct iovec iov[2];
  int opos, olen, ifd = 0, ofd = 1, trunc = O_TRUNC, iflags, oflags, ii;
  int count_bytes = 0, skip_bytes = 0, seek_bytes = 0, append_stdout = 0, direct_stdout = 0;
  unsigned conv = 0, iflag = 0, oflag = 0;

  TT.show_xfer = TT.show_records = 1;

  for (args = toys.optargs; (arg = *args); args++) {
    if (strstart(&arg, "bs=")) bs = argxarg(arg, 1, 0);
    else if (strstart(&arg, "ibs=")) ibs = argxarg(arg, 1, 0);
    else if (strstart(&arg, "obs=")) obs = argxarg(arg, 1, 0);
    else if (strstart(&arg, "count=")) count = argxarg(arg, 0, &count_bytes);
    else if (strstart(&arg, "if=")) iname = arg;
    else if (strstart(&arg, "of=")) oname = arg;
    else if (strstart(&arg, "seek=")) seek = argxarg(arg, 0, &seek_bytes);
    else if (strstart(&arg, "skip=")) skip = argxarg(arg, 0, &skip_bytes);
    else if (strstart(&arg, "status=")) {
      if (!strcmp(arg, "noxfer")) TT.show_xfer = 0;
      else if (!strcmp(arg, "none")) TT.show_xfer = TT.show_records = 0;
      // (progress: the summary at the end, as GNU's for a short copy)
      else if (!strcmp(arg, "progress"));
      else error_exit("unknown status '%s'", arg);
    } else if (strstart(&arg, "conv="))
      parse_flags("conv", arg, dd_conv, ARRAY_LEN(dd_conv), &conv);
    else if (strstart(&arg, "iflag="))
      parse_flags("iflag", arg, dd_iflag, ARRAY_LEN(dd_iflag), &iflag);
    else if (strstart(&arg, "oflag="))
      parse_flags("oflag", arg, dd_oflag, ARRAY_LEN(dd_oflag), &oflag);
    else error_exit("bad arg %s", arg);
  }
  if (bs) ibs = obs = bs; // bs overrides ibs and obs regardless of position

  if (iflag & _DD_iflag_skip_bytes) skip_bytes = 1;
  if (!skip_bytes) skip = overmul(skip, ibs);
  if (!seek_bytes && !(oflag & _DD_oflag_seek_bytes)) seek = overmul(seek, obs);
  if (count!=ULLONG_MAX && !count_bytes && !(iflag & _DD_iflag_count_bytes))
    count = overmul(count, ibs);

  TT.start = millitime();
  sigatexit(status);
  xsignal(SIGUSR1, status);

  // If bs set, output blocks match input blocks (passing along short reads).
  // Else read ibs blocks and write obs, which worst case requires ibs+obs-1.
  buflen = ibs+obs*!bs;
  if (buflen<ibs || buflen<obs) error_exit("tilt");
  // Align both ends of the ring so a wrapped direct block stays aligned.
  size_t mask = (iflag & _DD_iflag_direct) || (oflag & _DD_oflag_direct)
    ? getpagesize()-1 : 0;
  if (buflen>SIZE_MAX-2*mask) error_exit("overflow");
  buflen = (buflen+mask)&~mask;
  base = xmalloc(buflen+mask);
  buf = base + (-(uintptr_t)base & mask);

  oflags = O_CREAT|O_WRONLY;
  if (conv & _DD_conv_nocreat) oflags &= ~O_CREAT;
  if (conv & _DD_conv_notrunc) trunc = 0;
  if (oflag & _DD_oflag_append) oflags |= O_APPEND;
  if (oflag & _DD_oflag_sync) oflags |= O_SYNC;
  if (oflag & _DD_oflag_dsync) oflags |= O_DSYNC;
  if (oname && (oflag & _DD_oflag_direct)) oflags |= O_DIRECT;

  iflags = O_RDONLY|WARN_ONLY; // WARN_ONLY means the opposite with openro()!
  if (iflag & _DD_iflag_direct) iflags |= O_DIRECT;
  // (dialectsh: GNU's words, and no counts, for an input it cannot open)
  if (iname) {
    if (0>(ifd = strcmp(iname, "-") ? open(iname, iflags&~WARN_ONLY) : 0)) {
      TT.show_xfer = TT.show_records = 0;
      perror_exit("failed to open '%s'", iname);
    }
  } else iname = "stdin";
  // GNU dd truncates a named output on open when the seek covers
  // less than one output block. Leave inherited output untruncated.
  // (dialectsh: a file that is cut below, at the seek, is not opened for
  // appending yet: a policy is told ">>" only when what is there stays)
  if (oname) {
    int cut = trunc && seek>=obs;

    ofd = xcreate(oname, (oflags & ~(cut ? O_APPEND : 0))|(cut ? 0 : trunc),
      0666);
  }
  else {
    oname = "stdout";
    trunc = 0;
    append_stdout = oflags & O_APPEND;
    direct_stdout = oflag & _DD_oflag_direct;
  }

  // On a pipe a short read is one block, unless skip counts bytes.
  if (skip && lseek(ifd, skip, SEEK_CUR) < 0) {
    int partial = 0;

    while (skip) {
      len = read(ifd, buf, minof(skip, ibs));
      if (len < 0) {
        perror_msg_raw(iname);
        if (!(conv & _DD_conv_noerror)) return;
        status();
        len = minof(skip, ibs);
      } else if (!len) {
        count = 0;
        break;
      } else if (!skip_bytes && len<ibs) partial = 1;
      skip -= skip_bytes ? len : ibs;
    }
    if ((skip || partial) && TT.show_records)
      fprintf(stderr, "dd: %s: cannot skip to specified offset\n", iname);
  }

  // A seek of at least one block keeps the prefix up to that offset.
  if (seek) {
    struct stat st;

    xlseek(ofd, seek, SEEK_CUR);
    if (trunc && seek>=obs && !fstat(ofd, &st) && S_ISREG(st.st_mode)
        && ftruncate(ofd,seek))
      perror_exit("truncate");
    if (trunc && seek>=obs && (oflags&O_APPEND)
        && fcntl(ofd, F_SETFL, fcntl(ofd, F_GETFL)|O_APPEND))
      perror_exit("append");
  }

  // output start position, output bytes available
  opos = olen = 0;
  for (;;) {
    // Write as many output blocks as we can. Using writev() avoids memmove()
    // to realign data but is still a single atomic write.
    while (olen>=obs || (olen && (bs || !count))) {
      int restore = -1;

      // A short output block may not meet the direct I/O length requirement.
      if (olen<obs) direct_stdout = 0;
      if (olen<obs && (oflags&O_DIRECT)) {
        oflags &= ~O_DIRECT;
        if (fcntl(ofd, F_SETFL, oflags)) perror_exit("%s: buffered write", oname);
      }
      errno = 0;
      ii = iovwrap(buf, buflen, opos, minof(obs, olen), iov);
      // Inherited descriptors share their flags with the caller. Enable
      // direct I/O only for the write and restore even on a failed transfer.
      if (direct_stdout) {
        int flags = fcntl(ofd, F_GETFL);

        if (flags<0) perror_exit("%s", oname);
        if (!(flags&O_DIRECT)) {
          if (fcntl(ofd, F_SETFL, flags|O_DIRECT)) perror_exit("%s: direct", oname);
          restore = flags;
        }
      }
      if (append_stdout) {
        // Append each write without changing the caller's shared file flags.
#ifdef RWF_APPEND
        vp_poll();
        len = pwritev2(ofd, iov, ii, -1, RWF_APPEND);
#else
        error_exit("cannot append to inherited output");
#endif
      } else len = writev(ofd, iov, ii);
      if (restore!=-1) {
        int err = errno;

        if (fcntl(ofd, F_SETFL, restore)) perror_exit("%s: restore flags", oname);
        errno = err;
      }
      if (len<1) {
        if (errno==EINTR) continue;
        perror_exit("%s: write error", oname);
      }
      TT.bytes += len;
      olen -= len;
      if ((opos += len)>=buflen) opos -= buflen;
      if (len == obs) TT.out_full++;
      else TT.out_part++;
    }
    if (!count) break;

    // Read next block of input. (There MUST be enough space, we sized buf.)
    len = opos+olen;
    if (len>buflen) len -= buflen;
    errno = 0;
    // A partial final block also needs zero padding for conv=sync.
    if (conv & _DD_conv_sync) {
      if (iovwrap(buf, buflen, len, ibs, iov) == 2)
        memset(iov[1].iov_base, 0, iov[1].iov_len);
      memset(iov[0].iov_base, 0, iov[0].iov_len);
    }
    ii = iovwrap(buf, buflen, len, minof(count, ibs), iov);
    // (iflag=fullblock: short reads are joined into whole input blocks)
    if (iflag & _DD_iflag_fullblock) {
      unsigned long long want = minof(count, ibs), got = 0, at = len;
      long long r;

      while (got < want) {
        ii = iovwrap(buf, buflen, (at+got)%buflen, want-got, iov);
        if ((r = readv(ifd, iov, ii)) < 1) {
          if (r < 0 && errno == EINTR) continue;
          if (!got) got = r;
          break;
        }
        got += r;
      }
      len = got;
      ii = iovwrap(buf, buflen, at, len > 0 ? len : 0, iov);
    } else len = readv(ifd, iov, ii);
    // (dialectsh: conv=ucase and conv=lcase, as GNU dd)
    if (len>0 && (conv & (_DD_conv_ucase|_DD_conv_lcase))) {
      size_t left = len, n, m;
      int k;
      char *c;

      for (k = 0; k<ii && left; k++) {
        n = minof(left, iov[k].iov_len);
        for (c = iov[k].iov_base, m = 0; m < n; m++)
          c[m] = (conv & _DD_conv_ucase) ? toupper((unsigned char)c[m]) : tolower((unsigned char)c[m]);
        left -= n;
      }
    }
    if (len<1) {
      if (errno==EINTR) continue;
      if (!len) count = 0;
      else {
        //read error case.
        perror_msg("%s: read error", iname);
        if (!(conv & _DD_conv_noerror)) xexit();

        // Complain and try to seek past it
        status();
        lseek(ifd, ibs, SEEK_CUR);
        if (conv & _DD_conv_sync) olen += ibs;
      }

      continue;
    }
    if (len == ibs) TT.in_full++;
    else TT.in_part++;
    // A short read counts as one input block.
    if (count!=ULLONG_MAX) count -= minof(ibs, count);
    if (conv & _DD_conv_sync) len = ibs;
    olen += len;
  }
  if ((conv & _DD_conv_fsync) && fsync(ofd)) perror_exit("%s: fsync", oname);

  // dialectsh: a failed close is a failed write, as GNU dd
  if (ofd != 1 && close(ofd)) perror_exit("closing output file '%s'", oname);
  if (CFG_TOYBOX_FREE) {
    close(ifd);
    free(base);
  }
}
