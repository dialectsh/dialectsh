/* tee.c - cat to multiple outputs.
 *
 * Copyright 2008 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/tee.html

USE_TEE(NEWTOY(tee, "p(output-error):;i(ignore-interrupts)a(append)", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config TEE
  bool "tee"
  default y
  help
    usage: tee [-ai] [FILE...]

    Copy stdin to each listed file, and also to stdout.
    Files are opened for writing only. A FIFO needs a reader.
    Filename "-" is a synonym for stdout.

    -a	Append to files
    -i	Ignore SIGINT
*/

#define FOR_tee
#include "toys.h"

GLOBALS(
  char *p;
  void *outputs;
  int out;
)

struct fd_list {
  struct fd_list *next;
  int fd;
  char *name;
};

// Open each output file, saving filehandles to a linked list.

static void do_tee_open(int fd, char *name)
{
  struct fd_list *temp;

  // loopfiles_rw passes stdin for an explicit "-". stdout is already
  // included once, regardless of how many times it is named.
  if (!fd) return;
  temp = xmalloc(sizeof(struct fd_list));
  temp->next = 0;
  temp->name = name;
  if (1 == (temp->fd = fd)) TT.out++;
  // dialectsh: written in GNU's order, standard output first and then the
  // files as named, so --output-error=exit stops at the same file
  if (!name) {
    temp->next = TT.outputs;
    TT.outputs = temp;
  } else {
    struct fd_list **at = (struct fd_list **)&TT.outputs;

    while (*at) at = &(*at)->next;
    *at = temp;
  }
}

void tee_main(void)
{
  struct fd_list *fdl;
  int len;

  // dialectsh: --output-error[=MODE], GNU's words: warn and exit diagnose any
  // failed output, the -nopipe forms (the default MODE) drop a closed pipe
  // quietly; the exit forms end tee at the first one diagnosed
  int pipeok = 0, quit = 0;

  if (FLAG(p)) {
    char *m = TT.p ? TT.p : "warn-nopipe";

    if (!strcmp(m, "warn-nopipe")) pipeok = 1;
    else if (!strcmp(m, "exit")) quit = 1;
    else if (!strcmp(m, "exit-nopipe")) pipeok = quit = 1;
    else if (strcmp(m, "warn")) {
      fprintf(stderr, "tee: invalid argument '%s' for '--output-error'\n"
        "Valid arguments are:\n  - 'warn'\n  - 'warn-nopipe'\n  - 'exit'\n"
        "  - 'exit-nopipe'\nTry 'tee --help' for more information.\n", m);
      toys.exitval = 1;
      xexit();
    }
  }
  if (FLAG(p)) vp_pipew(1);
  if (FLAG(i)) xsignal(SIGINT, SIG_IGN);
  // (dialectsh: "-" is a file of that name, as GNU tee 9 has it)
  {
    char **a;

    for (a = toys.optargs; *a; a++) if (!strcmp(*a, "-")) *a = "./-";
  }

  // Open output files (plus stdout if not already in output list)
  loopfiles_rw(toys.optargs,
    O_WRONLY|O_CREAT|WARN_ONLY|(FLAG(a)?O_APPEND:O_TRUNC),
    0666, do_tee_open);
  if (!TT.out) do_tee_open(1, 0);

  // Read data from stdin, write to each output file.
  for (;;) {
    if (1>(len = xread(0, toybuf, sizeof(toybuf)))) break;
    // dialectsh: a failed write (ENOSPC) is told once, as GNU tee, and that
    // output is dropped; the others go on
    for (fdl = TT.outputs; fdl;fdl = fdl->next)
      if (fdl->fd != -1 && len != writeall(fdl->fd, toybuf, len)) {
        int quiet = errno == EPIPE && (pipeok || (!FLAG(p) && fdl->fd == 1));

        // (written here: perror_msg is silent on EPIPE)
        if (!quiet) {
          int e = errno;

          fflush(stdout);
          fprintf(stderr, "tee: %s: %s\n", fdl->name ? : "'standard output'",
            strerror(e));
        }
        fdl->fd = -1;
        if (!quiet || !FLAG(p)) toys.exitval = 1;
        if (quit && !quiet) xexit();
      }
  }

  // dialectsh: a failed close is a failed write, as GNU tee
  for (fdl = TT.outputs; fdl; fdl = fdl->next)
    if (fdl->name && fdl->fd != -1 && close(fdl->fd))
      perror_msg("%s", fdl->name);
}
