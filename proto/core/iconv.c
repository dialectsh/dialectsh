// iconv.c - the descriptors of the iconv utility (toybox's, through core/tbshim.h; core/vp.c owns them per utility).
// SPDX-License-Identifier: MIT
// Without //TRANSLIT a descriptor is the C library's conversion, called as it is. With it (TO//TRANSLIT, also with
// //IGNORE, any case, "," or "//" between) the conversion is done here, the same on glibc, musl and Bionic: FROM is
// decoded one character at a time to UTF-32LE by the C library, each code point goes to TO as it is when TO holds it,
// else as its text from the one table (core/translit.c: "cafe" for "café" in every locale, "EUR" for the euro sign),
// else as "?". glibc's own //TRANSLIT depends on the locale (C gives "caf?") and musl has none.
// Status as glibc's: the count of transliterated characters; invalid input stops with EILSEQ (with //IGNORE it is
// skipped and the call still ends in EILSEQ) and input cut short with EINVAL, the input left before that character; a
// full output with E2BIG. A stateful TO (ISO-2022-JP) may have changed its shift state for a
// character whose bytes do not fit: each character is therefore encoded into a scratch buffer, what fits is written,
// the rest is kept (pend) and written first by the next call, and the input goes past the character (E2BIG).
#include <errno.h>
#include <iconv.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include "vp.h"
int dsh_translit(unsigned c, const char **s);
int dsh_translit_frac(unsigned c);
// the most bytes one decoded character gives: up to 8 code points, each up to 32 characters of text, each up to 8
// bytes in TO with a shift sequence
#define PEND 2048
typedef struct {
  iconv_t enc; // to TO: from FROM (no //TRANSLIT), or from UTF-32LE
  iconv_t dec; // //TRANSLIT: FROM to UTF-32LE; (iconv_t)-1 without it
  int ign, skipped;
  size_t unit; // what is skipped where no character is
  int dig;   // the text written last ends in an ASCII digit: a fraction after it is written " 1/2" (core/translit.c)
  size_t pn; // the bytes in pend: the end of a character that did not fit the output
  char pend[PEND];
} Ic;
// the flags of TO's suffix: 1 TRANSLIT, 2 IGNORE; *base: TO's length before it
static int suffix(const char *to, size_t *base) {
  const char *p = strstr(to, "//");
  int f = 0;
  *base = p ? (size_t)(p - to) : strlen(to);
  while (p && *p) {
    p += strspn(p, "/,");
    size_t n = strcspn(p, "/,");
    if (n == 8 && !strncasecmp(p, "TRANSLIT", 8))
      f |= 1;
    else if (n == 6 && !strncasecmp(p, "IGNORE", 6))
      f |= 2;
    p += n;
  }
  return f;
}
// (by the name: no call tells it. Letters and digits count, as in the C library's names)
size_t vp_iconv_unit(const char *from) {
  static const char *const names[] = {"UTF8", "UTF7", "UTF32", "UCS4", "WCHART", "INTERNAL", "10646", "UTF16", "UCS2",
                                      "UNICODE"};
  static const unsigned char units[] = {1, 1, 4, 4, 4, 4, 4, 2, 2, 2};
  char b[64];
  size_t n = 0;
  for (; *from && n < sizeof b - 1; from++) {
    char c = *from;
    if (c >= 'a' && c <= 'z')
      c -= 'a' - 'A';
    if ((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))
      b[n++] = c;
  }
  b[n] = 0;
  for (size_t i = 0; i < sizeof units; i++)
    if (strstr(b, names[i]))
      return units[i];
  return 1;
}
void *dsh_ic_open(const char *to, const char *from) {
  size_t n;
  int f = suffix(to, &n);
  Ic *ic = malloc(sizeof *ic);
  char *base = malloc(n + 1);
  if (!ic || !base) {
    free(ic);
    free(base);
    errno = ENOMEM;
    return (void *)-1;
  }
  memcpy(base, to, n);
  base[n] = 0;
  ic->ign = f >> 1;
  ic->unit = vp_iconv_unit(from);
  ic->skipped = ic->dig = 0;
  ic->pn = 0;
  ic->dec = (iconv_t)-1;
  if (f & 1) {
    ic->enc = iconv_open(base, "UTF-32LE");
    if (ic->enc != (iconv_t)-1) {
      ic->dec = iconv_open("UTF-32LE", from);
      if (ic->dec == (iconv_t)-1) {
        int e = errno;
        iconv_close(ic->enc);
        errno = e;
        ic->enc = (iconv_t)-1;
      }
    }
  } else
    ic->enc = iconv_open(to, from);
  free(base);
  if (ic->enc == (iconv_t)-1) {
    free(ic);
    return (void *)-1;
  }
  return ic;
}
int dsh_ic_close(void *h) {
  Ic *ic = h;
  int r = iconv_close(ic->enc);
  if (ic->dec != (iconv_t)-1)
    iconv_close(ic->dec);
  free(ic);
  return r;
}
// the code point c into TO as it is: 0, or -1 with E2BIG or EILSEQ (TO has no c). musl writes '*' for a character TO
// lacks and counts it: that is EILSEQ here, and the '*' is not kept
static int put1(Ic *ic, unsigned c, char **out, size_t *outl) {
  unsigned char u[4] = {c & 0xFF, c >> 8 & 0xFF, c >> 16 & 0xFF, c >> 24};
  char *p = (char *)u, *o = *out;
  size_t pl = 4, ol = *outl, r = iconv(ic->enc, &p, &pl, &o, &ol);
  if (r == (size_t)-1)
    return -1;
  if (r) {
    errno = EILSEQ;
    return -1;
  }
  *out = o;
  *outl = ol;
  return 0;
}
// c as it is, else its text, else "?": 0 as it is, 1 transliterated, -1 with errno (out unchanged)
static int put(Ic *ic, unsigned c, char **out, size_t *outl) {
  if (!put1(ic, c, out, outl)) {
    ic->dig = c >= '0' && c <= '9';
    return 0;
  }
  if (errno != EILSEQ)
    return -1;
  const char *t;
  int n = dsh_translit(c, &t);
  for (int q = n < 0; q < 2; q++) {
    char *o = *out;
    size_t ol = *outl;
    if (q)
      t = "?", n = 1;
    int i = 0;
    if (!q && n > 0 && ic->dig && dsh_translit_frac(c) && put1(ic, ' ', &o, &ol))
      i = n + 1;
    while (i < n && !put1(ic, (unsigned char)t[i], &o, &ol))
      i++;
    if (i == n) {
      *out = o;
      *outl = ol;
      if (n > 0)
        ic->dig = t[n - 1] >= '0' && t[n - 1] <= '9';
      return 1;
    }
    if (errno != EILSEQ)
      return -1;
  }
  return -1;
}
// pend into the output: 0, or -1 with E2BIG when not all of it fits (the rest stays)
static int drain(Ic *ic, char **out, size_t *outl) {
  size_t k = ic->pn < *outl ? ic->pn : *outl;
  memcpy(*out, ic->pend, k);
  *out += k, *outl -= k;
  memmove(ic->pend, ic->pend + k, ic->pn - k);
  ic->pn -= k;
  if (!ic->pn)
    return 0;
  errno = E2BIG;
  return -1;
}
size_t vp_iconv(void *h, char **in, size_t *inl, char **out, size_t *outl) {
  Ic *ic = h;
  if (ic->dec == (iconv_t)-1)
    return iconv(ic->enc, in, inl, out, outl);
  if (!in || !*in) {
    iconv(ic->dec, 0, 0, 0, 0);
    ic->skipped = ic->dig = 0;
    if (!out || !*out)
      ic->pn = 0;
    else if (drain(ic, out, outl))
      return (size_t)-1;
    return iconv(ic->enc, 0, 0, out, outl);
  }
  if (drain(ic, out, outl))
    return (size_t)-1;
  size_t done = 0;
  while (*inl) {
    // the first whole character: the input given a byte more until the decoder takes some (a byte-order mark or a
    // shift sequence alone gives no code point), so it never reads past one character
    unsigned char u[32];
    char *i, *up;
    size_t il, ul, r, k = 0;
    do {
      i = *in, il = ++k, up = (char *)u, ul = sizeof u;
      r = iconv(ic->dec, &i, &il, &up, &ul);
    } while (r == (size_t)-1 && errno == EINVAL && k < *inl);
    if (r == (size_t)-1 && errno != E2BIG) {
      if (errno != EILSEQ || !ic->ign)
        return (size_t)-1;
      size_t n = ic->unit < *inl ? ic->unit : *inl;
      *in += n, *inl -= n;
      ic->skipped = 1;
      continue;
    }
    if (i == *in) {
      errno = EINVAL;
      return (size_t)-1;
    }
    char sb[PEND], *o = sb;
    size_t ol = sizeof sb, t = 0;
    for (unsigned char *c = u; c + 4 <= (unsigned char *)up; c += 4) {
      unsigned cp = c[0] | c[1] << 8 | c[2] << 16 | (unsigned)c[3] << 24;
      int x = put(ic, cp, &o, &ol);
      if (x < 0)
        return (size_t)-1;
      t += (size_t)x;
    }
    // the character's bytes: what fits now, the rest in pend for the next call
    size_t n = (size_t)(o - sb), w = n < *outl ? n : *outl;
    memcpy(*out, sb, w);
    *out += w, *outl -= w;
    memcpy(ic->pend, sb + w, n - w);
    ic->pn = n - w;
    *inl -= (size_t)(i - *in);
    *in = i;
    done += t;
    if (ic->pn) {
      errno = E2BIG;
      return (size_t)-1;
    }
  }
  if (ic->skipped) {
    ic->skipped = 0;
    errno = EILSEQ;
    return (size_t)-1;
  }
  return done;
}
