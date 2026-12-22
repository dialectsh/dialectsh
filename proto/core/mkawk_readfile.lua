-- SPDX-License-Identifier: MIT
-- The readfile extension can also supply one record per regular input
-- file, including an empty record for a zero-length file.
local edit = ...
edit('lib.c', 'int getrec(char **pbuf, int *pbufsize, bool isrecord)', [[
extern _Thread_local bool awk_readfile_enabled;
extern void awk_io_error(int);

static bool awk_whole_input(void)
{
    if (!awk_readfile_enabled)
        return false;
    Cell *info = lookup("PROCINFO", symtab);
    return info && isarr(info) && lookup("readfile", (Array *)info->sval);
}

int awk_read_all(FILE *fp, char **buf, int *size)
{
    struct stat st;
    if (fstat(fileno(fp), &st))
        return -1;
    if (!S_ISREG(st.st_mode)) {
        errno = EINVAL;
        return -1;
    }
    size_t used = 0;
    for (;;) {
        vp_poll();
        adjbuf(buf, size, used + 8193, 65536, NULL, "readfile");
        size_t n = fread(*buf + used, 1, 8192, fp);
        used += n;
        if (n < 8192) {
            if (ferror(fp))
                return -1;
            break;
        }
    }
    (*buf)[used] = 0;
    return 0;
}

int getrec(char **pbuf, int *pbufsize, bool isrecord)]], 1)
edit('lib.c', 'c = readrec(&buf, &bufsize, infile, innew);', [[if (awk_whole_input()) {
            c = 0;
            if (innew) {
                if (awk_read_all(infile, &buf, &bufsize))
                    awk_io_error(errno);
                else
                    c = 1;
            }
            if (!c)
                buf[0] = 0;
            Cell *rt = lookup("RT", symtab);
            if (rt)
                setsval(rt, "");
        } else {
            c = readrec(&buf, &bufsize, infile, innew);
        }]], 1)
edit('run.c', 'Cell *call(Node **a, int n)', [[
Cell *awk_readfile(const char *name, Node *arg)
{
    extern int awk_read_all(FILE *, char **, int *);
    char *path = awk_string_arg(arg);
    char *buf = NULL;
    int size = 0;
    int fd = vp_open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    FILE *fp = fd < 0 ? NULL : vp_fdopen(fd, "r");
    if (!fp || awk_read_all(fp, &buf, &size)) {
        awk_io_error(errno);
        free(buf);
        buf = NULL;
    }
    if (fp)
        fclose(fp);
    else if (fd >= 0)
        close(fd);
    Cell *result = gettemp();
    setsval(result, buf ? buf : "");
    free(buf);
    free(path);
    return result;
}

Cell *call(Node **a, int n)]], 1)

-- A directory operand uses the descriptor already opened for this
-- input. The stream owns a separate descriptor so nextfile and EOF
-- can release it without invalidating the applet's FILE.
edit('lib.c', 'static bool awk_whole_input(void)', [[
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
extern _Thread_local bool awk_readdir_enabled;
extern DIR *vp_fdopendir(int);
extern int vp_closedir(DIR *);
static _Thread_local DIR *awk_directory;

static void awk_open_directory(FILE *fp)
{
    struct stat st;
    if (!fp || fstat(fileno(fp), &st) || !S_ISDIR(st.st_mode))
        return;
    int fd = fcntl(fileno(fp), F_DUPFD_CLOEXEC, 3);
    if (fd < 0 || !(awk_directory = vp_fdopendir(fd))) {
        if (fd >= 0)
            close(fd);
        FATAL("cannot read directory %s", *FILENAME);
    }
}

static void awk_close_directory(void)
{
    if (awk_directory)
        vp_closedir(awk_directory);
    awk_directory = NULL;
}

static int awk_directory_record(char **buf, int *size)
{
    errno = 0;
    struct dirent *entry = readdir(awk_directory);
    if (!entry) {
        if (errno)
            FATAL("error reading directory %s", *FILENAME);
        return 0;
    }
    char type;
    switch (entry->d_type) {
    case DT_BLK: type = 'b'; break;
    case DT_CHR: type = 'c'; break;
    case DT_DIR: type = 'd'; break;
    case DT_FIFO: type = 'p'; break;
    case DT_LNK: type = 'l'; break;
    case DT_REG: type = 'f'; break;
    case DT_SOCK: type = 's'; break;
    default: type = 'u'; break;
    }
    adjbuf(buf, size, strlen(entry->d_name) + 32, 256, NULL, "readdir");
    snprintf(*buf, *size, "%llu/%s/%c", (unsigned long long)entry->d_ino, entry->d_name, type);
    Cell *rt = lookup("RT", symtab);
    if (rt)
        setsval(rt, "");
    return 1;
}

static bool awk_whole_input(void)]], 1)
edit('lib.c', 'if (innew && (begin_file || end_file)) {', [[if (innew && awk_readdir_enabled)
            awk_open_directory(infile);
        if (innew && (begin_file || end_file)) {]], 1)
edit('lib.c', 'if (infile && infile != stdin && !fstat', 'if (!awk_directory && infile && infile != stdin && !fstat', 1)
edit('lib.c', 'if (awk_whole_input()) {', [[if (awk_directory) {
            c = awk_directory_record(&buf, &bufsize);
        } else if (awk_whole_input()) {]], 1)
edit('lib.c', 'if (infile != stdin)\n\t\t\tfclose(infile);', [[awk_close_directory();
        if (infile != stdin)
            fclose(infile);]], 1)
edit('lib.c', 'if (infile != NULL && infile != stdin)', [[awk_close_directory();
    if (infile != NULL && infile != stdin)]], 1)
