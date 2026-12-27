struct gzip_data {
  int level;
};

struct hostname_data {
  char *F;
};

struct md5sum_data {
  int sawline, bad, unread, mismatch, lineno, escaped, verified;
  char *name;
};

struct mktemp_data {
  char *p, *tmpdir, *suffix;
};

struct pidof_data {
  char *o;
};

struct seq_data {
  char *s, *f;

  int precision, buflen;
};

struct base64_data {
  long w;

  unsigned total;
  unsigned n;  // number of bits used in encoding. 5 for base32, 6 for base64
  unsigned align;  // number of bits to align to
};

struct blkid_data {
  struct arg_list *s;
  char *o;
};

struct count_data {
  unsigned long long size, start;
  unsigned tick, *slice;
};

struct dos2unix_data {
  char *tempfile;
};

struct free_data {
  unsigned bits;
  unsigned long long units;
  char *buf;
};

struct rm_data {
  char *preserve_root, *interactive;

  int never, all;
  dev_t dev;
};

struct realpath_data {
  char *R, *relative_base;
};

struct shred_data {
  long o, n, s;
};

struct stat_data {
  char *c, *pf;

  union {
    struct stat st;
    struct statfs sf;
  } stat;
  char *file, *pattern;
  int patlen;
  int deflt;
};

struct tac_data {
  struct double_list *dl;
};

struct timeout_data {
  char *s, *k;

  struct pollfd pfd;
  sigjmp_buf sj;
  int fds[2], pid, rc;
};

struct truncate_data {
  char *s, *r;

  long long size, rsize;
  int type;
};

struct watch_data {
  int n;

  pid_t pid, oldpid;
};

struct xxd_data {
  long s, g, o, l, c;
  char *n;
};

struct diff_data {
  long U;
  struct arg_list *L;
  char *F, *S, *new_line_format, *old_line_format, *unchanged_line_format;

  int dir_num, size, is_binary, is_symlink, differ, change, len[2], *offset[2];
  struct stat st[2];
  struct {
    char **list;
    int nr_elm;
  } dir[2];
  struct {
    FILE *fp;
    int len;
  } file[2];
  struct {
    char *name;
    int len;
  } link[2];
};

struct expr_data {
  char **tok, *delete;
};

struct hexdump_data {
    long s, n;

    long long len, pos, ppos;
    const char *fmt;
    unsigned int fn, bc, shown;  // file number and byte count
    char linebuf[16];  // line buffer - serves double duty for sqeezing repeat
                       // lines and for accumulating full lines accross file
                       // boundaries if necessesary.
};

struct tr_data {
  short *map;
  int len1, len2, endclass;
};

struct basename_data {
  char *s;
};

struct cal_data {
  struct tm *now;
};

struct chgrp_data {
  char *ref;

  uid_t owner;
  gid_t group;
  char *owner_name, *group_name;
  int symfollow;
};

struct chmod_data {
  char *ref;

  char *mode;
};

struct cksum_data {
  char *a;
};

struct cmp_data {
  long n;

  int fd;
  char *name;
};

struct cp_data {
  union {
    // install's options
    struct {
      char *g, *o, *m, *t, *S, *backup;
      int flags;
    } i;
    // cp's options
    struct {
      char *t, *backup, *S, *sparse, *nopreserve, *reflink, *preserve;
    } c;
  };

  char *destname;
  struct stat top;
  int (*callback)(struct dirtree *try);
  uid_t uid;
  gid_t gid;
  int pflags, xloud, nlinks, wrote, backup, nomode;
  char *suffix;
  dev_t topdev;
  struct cp_id {
    dev_t dev;
    ino_t ino;
  } *written;
  struct cp_link {
    struct cp_id src, dst;
    char *dest;
  } *links;
  struct cp_parent *parents;
  struct cp_moved {
    unsigned long long path;
    off_t size;
    struct timespec mtime;
  } *moved;
  long nseen, nmoved;
};

struct cat_data {
  int cr, bol, blank;
  long line;
};

struct cpio_data {
  long o;
  char *F;
  struct arg_list *H;
  struct arg_list *R;
  struct dirlater *dirs;
  char *temp;

  // dialectsh: the groups of hard links while reading, by device and inode and
  // in the order they came; those with an open file. While writing, the numbers
  // given to files with several names, and which are taken
  struct link_table {
    struct link_node **bucket;
    unsigned long count, size;
  } links, numbers, taken;
  struct link_group *first, *last, *held[16];
  unsigned turn, number, inode;
  unsigned long long seed;
};

struct cut_data {
  char *d, *O;
  struct arg_list *select[5]; // we treat them the same, so loop through

  unsigned line;
  int pairs, eol;
  regex_t reg;
  unsigned *pp;
};

struct date_data {
  char *s, *r, *I, *d, *rfc, *f, *utz;

  unsigned nano;
};

struct dd_data {
  // Display fields
  int show_xfer, show_records;
  unsigned long long bytes, in_full, in_part, out_full, out_part, start;
};

struct df_data {
  struct arg_list *t, *x;
  char *output, *B;

  long long units;
  int width[12], cols[12], ncols, shown;
  char *file, head[32], suffix[4];
};

struct du_data {
  long d;
  char *B;
  struct arg_list *exclude;

  unsigned long depth, total;
  dev_t st_dev;
  void *inodes;
  unsigned long long unit;
  char suffix[4];
};

struct env_data {
  struct arg_list *u;
  char *e;
};

struct expand_data {
  struct arg_list *t;

  unsigned tabcount, *tab, rep;
  int repmode;
};

struct file_data {
  int max_name_len;
  off_t len;
};

struct find_data {
  char **filter;
  struct double_list *argdata;
  int topdir, startfd, xdev, depth, sawdepth, sawprune, sawdelete;
  time_t now;
  long max_bytes, nowns;
  char *start;
  int regextype;
  struct arg_list *regs;
  long maxdepth, mindepth;
  int daystart;
};

struct fold_data {
  long w;
};

struct grep_data {
  long m, A, B, C;
  struct arg_list *f, *e, *M, *S, *exclude_dir;
  char *color, *label;

  char *purple, *cyan, *red, *green, *grey;
  struct double_list *reg;
  int found, tried, delim;
  struct arg_list **fixed;
  struct grep_rule *rules;
};

struct head_data {
  long c, n;

  int file_no, eol;
};

struct iconv_data {
  char *f, *t;

  void *ic, *dec, *plain;
  int drop;
};

struct id_data {
  int is_groups;
};

struct ln_data {
  char *t, *S, *backup;
};

struct ls_data {
  struct arg_list *hide, *I;
  long w, l;
  char *block_size, *indicator, *quoting;
  long T;
  char *color, *sort, *time_style;

  struct dirtree *files, *singledir;
  unsigned screen_width;
  int nl_title;
  char *escmore;
  int tty, qs, qalign, noexe, eol;
  long long bsize;
  char *bsuffix;
};

struct mkdir_data {
  char *m, *Z;
};

struct mkfifo_data {
  char *m, *Z;

  mode_t mode;
};

struct nice_data {
  long n;
};

struct nl_data {
  char *s, *n, *b;
  long w, l, v;

  // Count of consecutive blank lines for -l has to persist between files
  long lcount, slen;
};

struct od_data {
  struct arg_list *t;
  char *A;
  long N, w, j;
  char *endian, *strings, *S;

  int address_idx, big, opened;
  unsigned types, leftover, star;
  char *buf; // Points to buffers[0] or buffers[1].
  char *bufs[2]; // Used to detect duplicate lines.
  off_t pos;
};

struct paste_data {
  char *d;

  int files;
};

struct patch_data {
  char *i, *d;
  long v, p, g, F;

  void *current_hunk;
  long oldline, oldlen, newline, newlen, linenum, outnum;
  int context, state, filein, fileout, filepatch, hunknum, mismatch, gitpend,
    gitmode, newmode, bkn, oid;
  char *tempname, *gitnames;
  long *bkdev, *bkino, odev, oino;
  char *fbuf, *fname, *obuf;
  long *fls, *fll;
  long nlines, pos, offset, olen, outbytes, lineno;
  int loaded, lastnl, del, skip, recognized, anyline;
};

struct ps_data {
  union {
    struct {
      struct arg_list *G, *g, *U, *u, *t, *s, *p, *O, *o, *P, *k;
    } ps;
    struct {
      long n, m, d, s;
      struct arg_list *u, *p, *o, *k, *O;
    } top;
    struct {
      char *L;
      struct arg_list *G, *g, *P, *s, *t, *U, *u;
      char *d;

      void *regexes, *snapshot;
      int signal;
      pid_t self, match;
    } pgrep;
  };

  struct ps_ptr_len {
    void *ptr;
    long len;
  } gg, GG, pp, PP, ss, tt, uu, UU;
  struct dirtree *threadparent;
  unsigned width, height, scroll;
  dev_t tty;
  void *fields, *kfields;
  long long ticks, bits, time;
  int kcount, forcek, sortpos, pidlen;
  int (*match_process)(long long *slot);
  void (*show_process)(void *tb);
};

struct sed_data {
  char *i;
  struct arg_list *f, *e;

  // processed pattern list
  struct double_list *pattern;

  char *nextline, *remember, *tarxform;
  void *restart, *lastregex;
  long nextlen, rememberlen, count;
  int fdout, noeol;
  unsigned xx, tarxlen, xflags;
  char delim, xftype, quit, hold_eol, script_started;
};

struct sort_data {
  struct arg_list *t, *k, *o;
  char *T, *S, *parallel, *batch_size, *sort, *check;
  size_t tlen;

  void *key_list;
  unsigned linecount;
  char **lines, *name, *kspec;
};

struct split_data {
  long n, l, b, a;

  char *outfile;
};

struct strings_data {
  long n;
  char *t;
};

struct tail_data {
  long n, c;
  char *s, *follow;
  long pid;

  int file_no, last_fd, ss, eol;
  // (dialectsh: following at all, by name, retrying, and by polling every -s
  // instead of inotify: --pid, --retry and name mode need the poll)
  int fol, byname, retry, poll, nf;
  struct xnotify *not;
  struct {
    char *path;
    int fd, had;
    struct dev_ino di;
  } *F;
};

struct tar_data {
  struct arg_list *f, *C;
  char *I;
  struct arg_list *T, *X;
  long b;
  char *H;
  struct arg_list *xform;
  long strip;
  char *to_command, *owner, *group, *mtime;
  struct arg_list *mode, *sort, *exclude;
  long record_size;

  struct double_list *incl, *excl;
  int *dirfds, ncd, current, restricted;

  // dialectsh: a new link or node that is to replace what is there, and the
  // directory it is in
  int tempat;
  char temp[32];
  struct dirlater *dirs;
  char *cwd, **xfsed;
  int fd, ouid, ggid, warn, sparselen, pid, xfpipe[2], ugw, datew;
  long long blocks;
  long rblocks;
  int warned_glob;
  struct tar_removal *rmd, **rmdend;
  char **dirnames;
  int differs, outfd, names, unshown, unfit;
  struct dev_ino archive_di;
  long long *sparse;
  time_t mtt;

  // dialectsh: the prefixes told as removed, the hardlinks seen so far, for
  // --recursive-unlink the directories with something of this run in them, and
  // for -u the names in the archive, each with the newest of its times
  struct tar_set {
    struct tar_seen **bucket;
    unsigned long count, size;
    unsigned long long seed;
  } warned, links, ours, upd;

  // Parsed information about a tar header.
  struct tar_header {
    char *name, *link_target, *uname, *gname, *label;
    long long size, ssize, oldsparse;
    uid_t uid;
    gid_t gid;
    mode_t mode;
    time_t mtime;
    long mtime_nsec;
    dev_t device;
  } hdr;

  // dialectsh: what PAX headers say of the next member (x), and of all that
  // follow (g)
  struct tar_pax {
    char *name, *link, *label;
    long long size, oldsparse;
    struct timespec mtime;
    int timed, sparse;
  } pax, all;

  // (dialectsh: the GNU sparse PAX 0.x attributes read for the next member)
  struct {
    long long size, count, *map;
    int len, bad;
  } sp0;
};

struct tee_data {
  char *p;
  void *outputs;
  int out;
};

struct touch_data {
  char *t, *r, *d;
};

struct uniq_data {
  long w, s, f;
  char *D, *group;

  long repeats;
  int method, groups;
};

struct uudecode_data {
  char *o;
};

struct wc_data {
  char *total, *files0;
  unsigned long totals[5];
  int width;
};

struct xargs_data {
  long s, n, P;
  char *E, *a, *process_slot_var;

  long entries, bytes, np;
  char delim;
  FILE *tty;
  pid_t *pids;
};
extern union global_union {
	struct gzip_data gzip;
	struct hostname_data hostname;
	struct md5sum_data md5sum;
	struct mktemp_data mktemp;
	struct pidof_data pidof;
	struct seq_data seq;
	struct base64_data base64;
	struct blkid_data blkid;
	struct count_data count;
	struct dos2unix_data dos2unix;
	struct free_data free;
	struct realpath_data realpath;
	struct rm_data rm;
	struct shred_data shred;
	struct stat_data stat;
	struct tac_data tac;
	struct timeout_data timeout;
	struct truncate_data truncate;
	struct watch_data watch;
	struct xxd_data xxd;
	struct diff_data diff;
	struct expr_data expr;
	struct hexdump_data hexdump;
	struct tr_data tr;
	struct basename_data basename;
	struct cal_data cal;
	struct chgrp_data chgrp;
	struct chmod_data chmod;
	struct cksum_data cksum;
	struct cmp_data cmp;
	struct cp_data cp;
	struct cat_data cat;
	struct cpio_data cpio;
	struct cut_data cut;
	struct date_data date;
	struct dd_data dd;
	struct df_data df;
	struct du_data du;
	struct env_data env;
	struct expand_data expand;
	struct file_data file;
	struct find_data find;
	struct fold_data fold;
	struct grep_data grep;
	struct head_data head;
	struct iconv_data iconv;
	struct id_data id;
	struct ln_data ln;
	struct ls_data ls;
	struct mkdir_data mkdir;
	struct mkfifo_data mkfifo;
	struct nice_data nice;
	struct nl_data nl;
	struct od_data od;
	struct paste_data paste;
	struct patch_data patch;
	struct ps_data ps;
	struct sed_data sed;
	struct sort_data sort;
	struct split_data split;
	struct strings_data strings;
	struct tail_data tail;
	struct tar_data tar;
	struct tee_data tee;
	struct touch_data touch;
	struct uniq_data uniq;
	struct uudecode_data uudecode;
	struct wc_data wc;
	struct xargs_data xargs;
} this;
