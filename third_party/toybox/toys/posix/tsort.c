/* tsort.c - topological sort dependency resolver
 *
 * Copyright 2023 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/tsort.html

USE_TSORT(NEWTOY(tsort, ">1", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config TSORT
  bool "tsort"
  default y
  help
    usage: tsort [FILE]

    Topological sort dependency resolver.

    Read pairs of input strings indicating before/after dependency relationships
    and find an ordering that respects all dependencies. On success output each
    string once to stdout; a loop is reported and broken, and the status is 1.
*/

#include "toys.h"

// dialectsh: GNU tsort's order and loop reports, written anew. The names are
// sorted; those nothing must come before start the output, in that order.
// Each name output frees its successors, the last given first, and one freed
// that way goes to the end of the queue. When the queue runs dry with names
// left, a depth-first walk from the first of them, successors in sorted order,
// finds a loop: it is reported ("input contains a loop:" and each name), the
// relation that closed it is dropped, and the output goes on (status 1).

struct tsnode {
  char *name;
  long count, nsuc, *suc;
};

static int tscmp(const void *a, const void *b)
{
  return strcmp(*(char **)a, *(char **)b);
}

static long tsfind(char **names, long n, char *s)
{
  char **p = bsearch(&s, names, n, sizeof(char *), tscmp);

  return p - names;
}

// a loop reached from START: reported, its closing relation dropped; the
// node that relation led to is returned
static long tsloop(struct tsnode *nd, long n, long start, char *name)
{
  long *stack = xmalloc(n*sizeof(long)), *at = xzalloc(n*sizeof(long)), sp = 0,
    found = -1, i, j, w;
  char *state = xzalloc(n);   // 1 on the stack, 2 explored

  stack[sp++] = start;
  state[start] = 1;
  while (sp && found < 0) {
    long v = stack[sp-1];

    // the successors in sorted order still left, from position at[v]
    for (w = -1, j = 0; j < nd[v].nsuc; j++) {
      long c = nd[v].suc[j];

      if (c >= 0 && state[c] != 2 && (w < 0 || c < w) && c >= at[v]) w = c;
    }
    if (w < 0) {
      state[v] = 2;
      sp--;
      continue;
    }
    at[v] = w+1;
    if (state[w] == 1) found = w;
    else {
      state[w] = 1;
      stack[sp++] = w;
    }
  }
  if (found >= 0) {
    long v = stack[sp-1];

    fprintf(stderr, "tsort: %s: input contains a loop:\n", name);
    for (i = 0; stack[i] != found; i++);
    for (; i < sp; i++) fprintf(stderr, "tsort: %s\n", nd[stack[i]].name);
    for (j = 0; nd[v].suc[j] != found; j++);
    nd[v].suc[j] = -1;
    nd[found].count--;
  }
  free(stack);
  free(at);
  free(state);

  return found;
}

static void do_tsort(int fd, char *name)
{
  off_t plen = 0;
  char *ss, **tok, **names;
  long len = 0, n = 0, i, j, *queue, qh = 0, qt = 0, done = 0;
  struct tsnode *nd;

  if (!(ss = readfd(fd, 0, &plen))) return;
  tok = xmalloc((plen/2+1)*sizeof(char *));
  for (i = 0;;) {
    while (i < plen && isspace(ss[i])) i++;
    if (i >= plen) break;
    tok[len++] = ss+i;
    while (i < plen && !isspace(ss[i])) i++;
    if (i < plen) ss[i++] = 0;
  }
  if (len&1) {
    error_msg("%s: input contains an odd number of tokens", name);
    return;
  }
  names = xmalloc((len+1)*sizeof(char *));
  memcpy(names, tok, len*sizeof(char *));
  qsort(names, len, sizeof(char *), tscmp);
  for (i = 0; i < len; i++) if (!n || strcmp(names[n-1], names[i])) names[n++] = names[i];
  nd = xzalloc((n+1)*sizeof(*nd));
  for (i = 0; i < n; i++) nd[i].name = names[i];
  for (i = 0; i < len; i += 2) {
    long u = tsfind(names, n, tok[i]), v = tsfind(names, n, tok[i+1]);

    if (u == v) continue;
    nd[u].suc = xrealloc(nd[u].suc, (nd[u].nsuc+1)*sizeof(long));
    nd[u].suc[nd[u].nsuc++] = v;
    nd[v].count++;
  }
  queue = xmalloc((n+1)*sizeof(long));
  for (i = 0; i < n; i++) if (!nd[i].count) queue[qt++] = i;
  for (;;) {
    while (qh < qt) {
      long v = queue[qh++];

      xprintf("%s\n", nd[v].name);
      done++;
      for (j = nd[v].nsuc; j--;) {
        long c = nd[v].suc[j];

        if (c >= 0 && !--nd[c].count) queue[qt++] = c;
      }
      nd[v].nsuc = 0;
    }
    if (done == n) break;
    for (i = 0; i < n && !nd[i].count; i++);
    if (i == n) break;
    j = tsloop(nd, n, i, name);
    toys.exitval = 1;
    if (j < 0) break;
    if (!nd[j].count) queue[qt++] = j;
  }
  for (i = 0; i < n; i++) free(nd[i].suc);
  free(nd);
  free(queue);
  free(names);
  free(tok);
  free(ss);
}

void tsort_main(void)
{
  loopfiles(toys.optargs, do_tsort);
}
