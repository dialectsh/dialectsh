/* xxd.c - hexdump.
 *
 * Copyright 2015 The Android Open Source Project
 *
 * No obvious standard.
 * Regular output:
 *   "00000000: 4c69 6e75 7820 7665 7273 696f 6e20 342e  Linux version 4."
 * xxd -i "include" or "initializer" output:
 *   "  0x4c, 0x69, 0x6e, 0x75, 0x78, 0x20, 0x76, 0x65, 0x72, 0x73, 0x69, 0x6f,"
 * xxd -p "plain" output:
 *   "4c696e75782076657273696f6e20342e392e302d342d616d643634202864"

USE_XXD(NEWTOY(xxd, ">1uCn:c#<0>256l#o#g#<0=2eiprs#[!rs][!re]", TOYFLAG_USR|TOYFLAG_BIN))

config XXD
  bool "xxd"
  default y
  help
    usage: xxd [-Ceipru] [-cglos N] [-n NAME] [file]

    Hexdump a file to stdout. If no file is listed, copy from stdin.
    Filename "-" is a synonym for stdin.

    -c N	Show N bytes per line (default 16)
    -e	Little-endian
    -g N	Group bytes by adding a ' ' every N bytes (default 2)
    -i	Output include file (CSV hex bytes, plus C header/footer if not stdin)
    -l N	Limit of N bytes before stopping (default is no limit)
    -o N	Add N to display offset
    -p	Plain hexdump (30 bytes/line, no grouping. With -c 0 no wrap/group)
    -r	Reverse operation: turn a hexdump into a binary file
    -s N	Skip to offset N
    -n NAME	Array name for -i (default from the file name)
    -C	Capitalize that name
    -u	Upper case hex digits
*/

#define FOR_xxd
#include "toys.h"

GLOBALS(
  long s, g, o, l, c;
  char *n;
)

static void do_xxd(int fd, char *name)
{
  FILE *fp = xfdopen(xdup(fd), "r");
  long long pos = 0;
  long long limit = TT.l;
  int i, j, k, len, space, c = TT.c ? : sizeof(toybuf);

  if (FLAG(s)) {
    if (fseek(fp, TT.s, SEEK_SET)) perror_exit("seek %ld", TT.s);
    pos = TT.s;
    if (limit) limit += TT.s;
  }

  while ((len=fread(toybuf, 1, (limit && limit-pos<c) ? limit-pos : c, fp))>0){
    if (!FLAG(p)) printf("%08llx: ", TT.o + pos);
    pos += len;
    space = 2*TT.c;
    space += TT.g ? (TT.c+TT.g-1)/TT.g+1 : 2;

    for (i=0, j=1; i<len; ) {
      // Insert padding for short groups in little-endian mode.
      if (FLAG(e) && j==1 && (len-i)<TT.g) {
        for (k=0; k<(TT.g-(len-i)); k++) {
          space -= printf("  ");
          j++;
        }
      }

      space -= printf(FLAG(u) ? "%02X" : "%02x", toybuf[FLAG(e) ? (i + TT.g - j) : i]);
      i++,j+=2;
      if (!FLAG(p) && TT.g && !(i%TT.g)) {
        putchar(' ');
        space--;
        j=1;
      }
    }

    if (!FLAG(p)) {
      printf("%*s", space, "");
      for (i = 0; i<len; i++)
        putchar((toybuf[i]>=' ' && toybuf[i]<='~') ? toybuf[i] : '.');
    }
    if (TT.c || !FLAG(p)) putchar('\n');
  }
  if (!TT.c && FLAG(p)) putchar('\n');
  if (len<0) perror_exit("read");
  fclose(fp);
}

// dialectsh: the C name of a file for -i, as the original xxd makes it: what
// is not a letter or digit is _, a leading digit gets __ before it; -C
// capitalizes it
static char *xxd_cname(char *name)
{
  char *id = xmprintf("__%s", name), *s;

  for (s = id+2; *s; s++) {
    if (!isalnum(*s)) *s = '_';
    else if (FLAG(C)) *s = toupper(*s);
  }
  if (!isdigit(id[2])) memmove(id, id+2, strlen(id+2)+1);

  return id;
}

static void do_xxd_include(int fd, char *name)
{
  long long total = 0;
  int col = 0, i, len;
  char *id = 0;

  // (dialectsh: as the original xxd, a header and footer when a file is
  // named, -n NAME for the array, and no comma after the last byte)
  if (fd) {
    id = FLAG(n) ? xstrdup(TT.n) : xxd_cname(name);
    printf("unsigned char %s[] = {\n", id);
  }
  while ((len = read(fd, toybuf, sizeof(toybuf))) > 0) {
    for (i = 0; i < len; ++i) {
      if (total++) printf(col ? ", " : ",\n");
      // "%#x" drops the 0x of a zero byte and sign-extends high bytes
      printf(FLAG(u) ? "%s0x%02X" : "%s0x%02x", col ? "" : "  ",
        (unsigned char)toybuf[i]);
      if (++col == TT.c) col = 0;
    }
  }
  if (len < 0) perror_msg_raw(name);
  if (total) xputc('\n');
  if (id) {
    printf("};\nunsigned int %s_%s = %lld;\n", id, FLAG(C) ? "LEN" : "len", total);
    free(id);
  }
}

static int dehex(char ch)
{
  if (ch >= '0' && ch <= '9') return ch - '0';
  if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
  if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
  return (ch == '\n') ? -2 : -1;
}

static void do_xxd_reverse(int fd, char *name)
{
  FILE *fp = xfdopen(xdup(fd), "r");
  long long pos, current_pos = 0;
  int tmp;

  // -ri is a very easy special case.
  if (FLAG(i)) while (fscanf(fp, " 0x%02x,", &tmp) == 1) xputc(tmp);
  else while (!feof(fp) && !ferror(fp)) {
    int col = 0, eol = 0;
    char ch;

    // Each line of a regular hexdump starts with an offset/address.
    // Each line of a plain hexdump just goes straight into the bytes.
    if (!FLAG(p) && fscanf(fp, "%llx%c ", &pos, &ch) == 2) {
      if (ch != ':' && ch != ' ')
        error_exit("%s: no separator between offset/address and bytes "
            "(missing -p?)", name);
      // dialectsh: an output that cannot seek (a pipe) gets zeros up to a
      // later offset, as xxd does
      if (pos != current_pos && fseek(stdout, pos, SEEK_SET)) {
        if (errno == ESPIPE && pos < current_pos) {
          fflush(stdout);
          fprintf(stderr, "xxd: Sorry, cannot seek backwards.\n");
          toys.exitval = 5;
          xexit();
        }
        if (errno != ESPIPE) perror_exit("%s: seek %llx failed", name, pos);
        while (current_pos < pos) xputc(0), current_pos++;
      }
      current_pos = pos;
    }

    // A plain hexdump can have as many bytes per line as you like,
    // but a non-plain hexdump assumes garbage after it's seen the
    // specified number of bytes.
    while (FLAG(p) || !TT.c || col < TT.c) {
      int n1, n2;

      // If we're at EOF or EOL or we read some non-hex...
      if ((n1 = n2 = dehex(fgetc(fp))) < 0 || (n2 = dehex(fgetc(fp))) < 0) {
        // If we're at EOL, start on that line (dialectsh: a line with an
        // offset ends there, the next one has its own)
        if ((n1 == -2 || n2 == -2) && !FLAG(p) && (eol = 1)) break;
        if (n1 == -2 || n2 == -2) continue;
        // Otherwise, skip to the next line.
        break;
      }

      fputc((n1 << 4) | (n2 & 0xf), stdout);
      col++;
      current_pos++;

      // Is there any grouping going on? Ignore a single space.
      tmp = fgetc(fp);
      if (tmp != ' ') ungetc(tmp, fp);
    }

    // Skip anything else on this line (such as the ASCII dump).
    while (!eol && (tmp = fgetc(fp)) != EOF && tmp != '\n');
  }

  if (ferror(fp)) perror_msg_raw(name);
  fclose(fp);
}

void xxd_main(void)
{
  // Plain style is 30 bytes/line, no grouping.
  if (!FLAG(c)) TT.c = FLAG(p) ? 30 : FLAG(i) ? 12 : 16;
  if (FLAG(e) && !FLAG(g)) TT.g = 4;
  if (FLAG(p) && !FLAG(g)) TT.g = TT.c;

  loopfiles(toys.optargs,
    FLAG(r) ? do_xxd_reverse : (FLAG(i) ? do_xxd_include : do_xxd));
}
