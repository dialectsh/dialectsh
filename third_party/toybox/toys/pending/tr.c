/* tr.c - translate or delete characters
 *
 * Copyright 2014 Sandeep Sharma <sandeep.jack2756@gmail.com>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/tr.html
 * TODO: -a (ascii)

USE_TR(NEWTOY(tr, "^<1>2Cc(complement)s(squeeze-repeats)t(truncate-set1)d(delete)[+cC]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config TR
  bool "tr"
  default n
  help
    usage: tr [-cdst] SET1 [SET2]

    Translate, squeeze, or delete characters from stdin, writing to stdout

    -c/-C  Take complement of SET1
    -d     Delete input characters coded SET1
    -s     Squeeze multiple output characters of SET2 into one character
    -t     Truncate SET1 to length of SET2
*/

#define FOR_tr
#include "toys.h"

GLOBALS(
  short *map;
  int len1, len2, endclass;
)

enum {
  class_alpha, class_alnum, class_digit,
  class_lower,class_upper,class_space,class_blank,
  class_punct,class_cntrl,class_xdigit,class_print,class_graph,class_invalid
};

static void map_translation(char *set1 , char *set2)
{
  int i = TT.len1, k = 0;

  if (FLAG(d))
    for (; i; i--, k++) TT.map[set1[k]] = set1[k]|0x100; //set delete bit

  if (FLAG(s)) {
    for (i = TT.len1, k = 0; i; i--, k++)
      TT.map[set1[k]] = TT.map[set1[k]]|0x200;
    for (i = TT.len2, k = 0; i; i--, k++)
      TT.map[set2[k]] = TT.map[set2[k]]|0x200;
  }
  i = k = 0;
  while (!FLAG(d) && set2 && TT.len1--) { //ignore set2 if -d present
    TT.map[set1[i]] = ((TT.map[set1[i]] & 0xFF00) | set2[k]);
    if (k + 1 < TT.len2) k++; // (dialectsh: a NUL in SET2 is a character, not its end)
    i++;
  }
}

static int handle_escape_char(char **esc_val) //taken from printf
{
  char *ptr = *esc_val;
  int esc_length = 0;
  unsigned  base = 0, num = 0, result = 0, count = 0;

  if (*ptr == 'x') {
    ptr++;
    esc_length++;
    base = 16;
  } else if (isdigit(*ptr)) base = 8;

  while (esc_length < 3 && base) {
    // (dialectsh: only a digit, or a hex letter, is a digit here: "\0\n" is
    // NUL then newline, the backslash was read as octal 5)
    num = isdigit(*ptr) ? *ptr-'0' : isxdigit(*ptr) ? tolower(*ptr)-'a'+10 : 99;
    if (num >= base) {
      if (base == 16) {
        esc_length--;
        if (!esc_length) {// Invalid hex value eg. /xvd, print as it is /xvd
          result = '\\';
          ptr--;
        }
      }
      break;
    }
    esc_length++;
    result = (char)(count = (count * base) + num);
    ptr++;
  }
  if (base) ptr--;
  // dialectsh: any other escaped character stands for itself (\- \\ \[)
  else if (!(result = unescape(*ptr))) result = (unsigned char)*ptr;
  *esc_val = ptr;
  return result;
}

static int find_class(char *class_name)
{
  int i;
  static char *class[] = {
    "[:alpha:]","[:alnum:]","[:digit:]", "[:lower:]","[:upper:]","[:space:]",
    "[:blank:]","[:punct:]","[:cntrl:]", "[:xdigit:]", "[:print:]",
    "[:graph:]"
  };

  for (i = 0; i != class_invalid; i++)
    if (!strncmp(class_name, class[i], strlen(class[i]))) break;

  return i;
}

// (dialectsh: fill >= 0 reads a string2: [c*N] is N copies of c, [c*] as
// many as make it as long as fill, string1's length)
static char *expand_set(char *arg, int *len, size_t until, int fill)
{
  int i = 0, j, k, size = 256, star = -1, starc = 0;
  char *end;
  char *set = xzalloc(size), *orig = arg;

  while (*arg) {
    if (arg-orig >= until) break;
    TT.endclass = 0;
    // dialectsh: room for a whole range or class; ranges may have escaped
    // ends (\040-\176), as in coreutils
    if (i+256 >= size) {
      size += 512;
      set = xrealloc(set, size);
    }
    // [c*N] or [c*], c maybe escaped ([\n*])
    end = arg+2;
    j = (unsigned char)arg[1];
    if (fill >= 0 && *arg == '[' && arg[1] == '\\' && arg[2]) {
      end = arg+2;
      j = (unsigned char)handle_escape_char(&end);
      end++;
    }
    if (fill >= 0 && *arg == '[' && arg[1] && *end == '*') {
      unsigned long n = 0;

      end++;
      if (*end != ']') {
        n = strtoul(end, &end, *end == '0' ? 8 : 10);
        if (*end != ']') error_exit("invalid repeat count in '%s'", arg);
      }
      arg = end+1;
      if (!n) {
        if (star >= 0) error_exit("string2 has more than one [c*] without a count");
        star = i;
        starc = j;
        continue;
      }
      if (n > 1<<20) error_exit("repeat count too large");
      if (i+n+256 >= size) set = xrealloc(set, size = i+n+512);
      while (n--) set[i++] = j;
      continue;
    }
    if (*arg == '[' && arg[1] == ':') {

      if ((j = find_class(arg)) == class_invalid) {
        char *e = strstr(arg+2, ":]");

        // (dialectsh: a [:name:] that is no class is GNU's error)
        if (e) error_exit("invalid character class '%.*s'", (int)(e-arg-2), arg+2);
        goto save;
      }
      TT.endclass = 1;

      if ((j == class_alpha) || (j == class_upper) || (j == class_alnum))
        for (k = 'A'; k <= 'Z'; k++) set[i++] = k;
      if ((j == class_alpha) || (j == class_lower) || (j == class_alnum))
        for (k = 'a'; k <= 'z'; k++) set[i++] = k;
      if ((j == class_alnum) || (j == class_digit) || (j == class_xdigit))
        for (k = '0'; k <= '9'; k++) set[i++] = k;
      if (j == class_space || j == class_blank) {
        set[i++] = '\t';
        if (j == class_space) {
          set[i++] = '\n';
          set[i++] = '\f';
          set[i++] = '\r';
          set[i++] = '\v';
        }
        set[i++] = ' ';
      }
      if (j == class_punct)
        for (k = 0; k <= 255; k++) if (ispunct(k)) set[i++] = k;
      if (j == class_cntrl)
        for (k = 0; k <= 255; k++) if (iscntrl(k)) set[i++] = k;
      if (j == class_print || j == class_graph) {
        for (k = 0; k <= 255; k++)
          if (j == class_print ? isprint(k) : isgraph(k)) set[i++] = k;
        arg += 9;
        continue;
      }
      if (j == class_xdigit) {
        for (k = 'A'; k <= 'F'; k++) {
          set[i + 6] = k | 0x20;
          set[i++] = k;
        }
        i += 6;
        arg += 10;
        continue;
      }

      arg += 9; //never here for class_xdigit.
      continue;
    }
    if (*arg == '[' && arg[1] == '=') { //[=char=] only
      arg += 2;
      if (*arg) set[i++] = *arg;
      if (!arg[1] || arg[1] != '=' || arg[2] != ']')
        error_exit("bad equiv class");
      arg += 3;
      continue;
    }
    if (*arg == '\\' && arg[1]) {
      arg++;
      j = (unsigned char)handle_escape_char(&arg);
      arg++;
    } else j = (unsigned char)*arg++;
    if (*arg == '-' && arg[1] && !(arg+1-orig >= until)) {
      arg++;
      if (*arg == '\\' && arg[1]) {
        arg++;
        k = (unsigned char)handle_escape_char(&arg);
        arg++;
      } else k = (unsigned char)*arg++;
      if (j > k) error_exit("range-endpoints of '%c-%c' are in reverse collating sequence order", j, k);
      while (j <= k) set[i++] = j++;
    } else set[i++] = j;
    continue;
save:
    set[i++] = *arg++;
  }
  if (star >= 0) {
    int n = fill > i ? fill-i : 0;

    set = xrealloc(set, i+n+1);
    memmove(set+star+n, set+star, i-star);
    memset(set+star, starc, n);
    i += n;
  }
  *len = i;
  return set;
}

static void print_map(char *set1, char *set2)
{
  int n, ch, src, dst, prev = -1;

  while ((n = read(0, toybuf, sizeof(toybuf))) > 0) {
    if (!FLAG(d) && !FLAG(s))
      for (dst = 0; dst < n; dst++) toybuf[dst] = TT.map[toybuf[dst]];
    else for (src = dst = 0; src < n; src++) {
      ch = TT.map[toybuf[src]];
      if (FLAG(d) && (ch & 0x100)) continue;
      if (FLAG(s) && ((ch & 0x200) && prev == ch)) continue;
      toybuf[dst++] = prev = ch;
    }
    xwrite(1, toybuf, dst);
  }
}

static void do_complement(char **set)
{
  int i = 0, j = 0;
  char *comp = xmalloc(256);

  for (; i < 256; i++) {
    if (memchr(*set, i, TT.len1)) continue;
    else comp[j++] = (char)i;
  }
  free(*set);
  TT.len1 = j;
  *set = comp;
}

void tr_main(void)
{
  char *set1, *set2 = NULL;
  int i = 0;

  // (dialectsh: as GNU tr, translating needs both sets; -d or -s alone take one)
  if (!toys.optargs[1] && !FLAG(d) && !FLAG(s))
    error_exit("missing operand after '%s'\nTwo strings must be given when"
      " translating.\nTry 'tr --help' for more information.", *toys.optargs);
  TT.map = xmalloc(256*sizeof(*TT.map));
  for (; i < 256; i++) TT.map[i] = i; //init map

  set1 = expand_set(*toys.optargs, &TT.len1,
      (FLAG(t) && toys.optargs[1]) ? strlen(toys.optargs[1]) : -1, -1);
  if (FLAG(c)) do_complement(&set1);
  if (toys.optargs[1]) {
    if (!*toys.optargs[1]) error_exit("set2 can't be empty string");
    set2 = expand_set(toys.optargs[1], &TT.len2, -1, TT.len1);
    // (dialectsh: as GNU tr, a class can't be stretched to string1's length)
    if (!FLAG(d) && !FLAG(t) && TT.len1 > TT.len2 && TT.endclass)
      error_exit("string2 is shorter than string1 and ends in a character class,"
        " which can't be padded");
  }
  map_translation(set1, set2);

  print_map(set1, set2);
  free(set1);
  free(set2);
}
