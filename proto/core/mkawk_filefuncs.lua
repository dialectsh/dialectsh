-- SPDX-License-Identifier: MIT
-- filefuncs uses the applet's view of path names and current directory.
local edit = ...
edit('run.c', 'Cell *call(Node **a, int n)', [[
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/sysmacros.h>
#include <fcntl.h>
#include <errno.h>
extern int vp_stat(const char *, struct stat *);
extern int vp_lstat(const char *, struct stat *);
extern int vp_chdir(const char *);
extern ssize_t vp_readlink(const char *, char *, size_t);
extern void awk_io_error(int);

static Array *awk_clear_output(Cell *target)
{
    freesymtab(target);
    Array *out = makesymtab(NSYMTAB);
    target->sval = (char *)out;
    return out;
}

static void awk_stat_fields(Array *out, const char *path, const struct stat *st)
{
    mode_t mode = st->st_mode;
    const char *type = S_ISREG(mode) ? "file" : S_ISDIR(mode) ? "directory" :
        S_ISLNK(mode) ? "symlink" : S_ISCHR(mode) ? "chardev" : S_ISBLK(mode) ? "blockdev" :
        S_ISFIFO(mode) ? "fifo" : S_ISSOCK(mode) ? "socket" : "unknown";
    char perm[] = "----------";
    perm[0] = S_ISREG(mode) ? '-' : S_ISLNK(mode) ? 'l' : S_ISFIFO(mode) ? 'p' : *type;
    for (int i = 0; i < 9; i++)
        if (mode & (0400 >> i))
            perm[i+1] = "rwx"[i%3];
    if (mode & S_ISUID)
        perm[3] = perm[3] == 'x' ? 's' : 'S';
    if (mode & S_ISGID)
        perm[6] = perm[6] == 'x' ? 's' : 'S';
    if (mode & S_ISVTX)
        perm[9] = perm[9] == 'x' ? 't' : 'T';
    setsymtab("name", path, 0, STR, out);
    setsymtab("pmode", perm, 0, STR, out);
    setsymtab("type", type, 0, STR, out);
    setsymtab("devbsize", "", 512, NUM, out);
#define AWK_STAT_FIELD(key) setsymtab(#key, "", st->st_##key, NUM, out)
    AWK_STAT_FIELD(dev);
    AWK_STAT_FIELD(ino);
    AWK_STAT_FIELD(mode);
    AWK_STAT_FIELD(nlink);
    AWK_STAT_FIELD(uid);
    AWK_STAT_FIELD(gid);
    AWK_STAT_FIELD(size);
    AWK_STAT_FIELD(blocks);
    AWK_STAT_FIELD(blksize);
    AWK_STAT_FIELD(atime);
    AWK_STAT_FIELD(mtime);
    AWK_STAT_FIELD(ctime);
    if (S_ISCHR(mode) || S_ISBLK(mode)) {
        AWK_STAT_FIELD(rdev);
        setsymtab("major", "", major(st->st_rdev), NUM, out);
        setsymtab("minor", "", minor(st->st_rdev), NUM, out);
    }
#undef AWK_STAT_FIELD
    if (S_ISLNK(mode)) {
        char link[PATH_MAX+1];
        ssize_t n = vp_readlink(path, link, PATH_MAX);
        if (n >= 0) {
            link[n] = 0;
            setsymtab("linkval", link, 0, STR, out);
        }
    }
}

static int awk_statvfs(const char *path, Array *out)
{
    int fd = vp_open(path, O_PATH | O_CLOEXEC);
    if (fd < 0)
        return -1;
    struct statvfs vfs;
    int rc = fstatvfs(fd, &vfs);
    int saved = errno;
    close(fd);
    if (rc) {
        errno = saved;
        return -1;
    }
#define AWK_VFS_FIELD(key) setsymtab(#key, "", vfs.f_##key, NUM, out)
    AWK_VFS_FIELD(bsize);
    AWK_VFS_FIELD(frsize);
    AWK_VFS_FIELD(blocks);
    AWK_VFS_FIELD(bfree);
    AWK_VFS_FIELD(bavail);
    AWK_VFS_FIELD(files);
    AWK_VFS_FIELD(ffree);
    AWK_VFS_FIELD(favail);
    AWK_VFS_FIELD(fsid);
    AWK_VFS_FIELD(flag);
    AWK_VFS_FIELD(namemax);
#undef AWK_VFS_FIELD
    return 0;
}

Cell *awk_filefunc(const char *name, Node *arg)
{
    char *path = awk_string_arg(arg);
    int rc;
    if (!strcmp(name, "chdir")) {
        rc = vp_chdir(path);
    } else {
        Cell *target = awk_array_arg(arg->nnext);
        Node *follow = arg->nnext->nnext;
        if (follow) {
            Cell *option = execute(follow);
            tempfree(option);
        }
        Array *out = awk_clear_output(target);
        if (!strcmp(name, "statvfs")) {
            rc = awk_statvfs(path, out);
        } else {
            struct stat st;
            rc = follow ? vp_stat(path, &st) : vp_lstat(path, &st);
            if (!rc)
                awk_stat_fields(out, path, &st);
        }
    }
    if (rc)
        awk_io_error(errno);
    free(path);
    Cell *result = gettemp();
    setfval(result, rc);
    return result;
}

Cell *call(Node **a, int n)]], 1)

-- Match the public filefuncs flags without relying on a host fts.h.
local flags = {COMFOLLOW=1, LOGICAL=2, NOCHDIR=4, PHYSICAL=16, SEEDOT=32, XDEV=64, SKIP=512}
local constants = {}
for k in pairs(flags) do constants[#constants+1] = k end
table.sort(constants)
local defs, init = {}, {}
for _, k in ipairs(constants) do
  defs[#defs+1] = '#define WALK_' .. k .. ' ' .. flags[k]
  init[#init+1] = '        setsymtab("FTS_' .. k .. '", "", ' .. flags[k] .. ', NUM, symtab);'
end
edit('lex.c', 'if (!found)\n        FATAL("unsupported awk extension', [[if (!strcmp(module, "filefuncs")) {
]] .. table.concat(init, '\n') .. [[

    }
    if (!found)
        FATAL("unsupported awk extension]], 1)

edit('run.c', 'Cell *call(Node **a, int n)', table.concat(defs, '\n') .. [[

#include <dirent.h>
extern DIR *vp_fdopendir(int);
extern int vp_closedir(DIR *);

static Array *awk_subtable(Array *output, const char *name)
{
    Cell *node = setsymtab(name, "", 0, STR, output);
    if (isarr(node))
        return awk_clear_output(node);
    if (freeable(node))
        free(node->sval);
    node->tval = ARR;
    node->sval = (char *)makesymtab(NSYMTAB);
    return (Array *)node->sval;
}

struct walk_parent {
    const struct walk_parent *parent;
    dev_t device;
    ino_t ino;
};

static void awk_walk(const char *path, const char *name, int flags, const struct walk_parent *parent, Array *tree)
{
    vp_poll();
    if (vp_stackleft() < (512u<<10))
        FATAL("directory nesting too deep");
    bool follow = (flags & WALK_LOGICAL) || (!parent && (flags & WALK_COMFOLLOW));
    struct stat st;
    int rc = follow ? vp_stat(path, &st) : vp_lstat(path, &st);
    if (rc && follow && errno == ENOENT)
        rc = vp_lstat(path, &st);
    int error = errno;
    Array *node = awk_subtable(tree, name);
    bool dir = !rc && S_ISDIR(st.st_mode) && !(parent && !strcmp(name, ".."));
    Array *data = dir ? awk_subtable(node, ".") : node;
    setsymtab("path", path, 0, STR, data);
    if (rc) {
        setsymtab("error", strerror(error), 0, STR, data);
        return;
    }
    Array *info = awk_subtable(data, "stat");
    awk_stat_fields(info, path, &st);
    setsval(lookup("name", info), name);
    if (!dir || (flags & WALK_SKIP) || (parent && (flags & WALK_XDEV) && parent->device != st.st_dev))
        return;
    for (const struct walk_parent *p = parent; p; p = p->parent)
        if (st.st_dev == p->device && st.st_ino == p->ino) {
            setsymtab("error", strerror(ELOOP), 0, STR, data);
            return;
        }
    int fd = vp_open(path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | (follow ? 0 : O_NOFOLLOW));
    DIR *stream = fd < 0 ? NULL : vp_fdopendir(fd);
    if (!stream) {
        error = errno;
        if (fd >= 0)
            close(fd);
        setsymtab("error", strerror(error), 0, STR, data);
        return;
    }
    struct walk_parent here = {parent, st.st_dev, st.st_ino};
    for (;;) {
        errno = 0;
        struct dirent *ent = readdir(stream);
        if (!ent) {
            if (errno)
                setsymtab("error", strerror(errno), 0, STR, data);
            break;
        }
        const char *base = ent->d_name;
        if (!strcmp(base, ".") || (!(flags & WALK_SEEDOT) && !strcmp(base, "..")))
            continue;
        size_t n = strlen(path) + strlen(base) + 2;
        char *child = malloc(n);
        if (!child)
            FATAL("out of memory walking directories");
        snprintf(child, n, "%s%s%s", path, path[strlen(path)-1] == '/' ? "" : "/", base);
        awk_walk(child, base, flags, &here, node);
        free(child);
    }
    vp_closedir(stream);
}

Cell *awk_fts(const char *name, Node *arg)
{
    Cell *paths = awk_array_arg(arg);
    Cell *options = execute(arg->nnext);
    double value = getfval(options);
    tempfree(options);
    int flags = value >= 0 && value <= INT_MAX ? (int)value : 0;
    Cell *output = awk_array_arg(arg->nnext->nnext);
    Cell *result = gettemp();
    int mode = flags & (WALK_PHYSICAL | WALK_LOGICAL);
    if (mode != WALK_PHYSICAL && mode != WALK_LOGICAL) {
        awk_io_error(EINVAL);
        setfval(result, -1);
        return result;
    }
    // A later call can add roots to an existing tree. Save path names
    // first so insertion won't change the input if the arrays overlap.
    Array *input = (Array *)paths->sval;
    char **roots = calloc(input->nelem + 1, sizeof(*roots));
    if (!roots)
        FATAL("out of memory saving directory names");
    size_t count = 0;
    for (int i = 0; i < input->size; i++)
        for (Cell *p = input->tab[i]; p; p = p->cnext)
            roots[count++] = tostring(getsval(p));
    Array *tree = (Array *)output->sval;
    for (size_t i = 0; i < count; i++) {
        char *path = roots[i];
        size_t len = strlen(path);
        while (len > 1 && path[len-1] == '/')
            path[--len] = 0;
        const char *slash = strrchr(path, '/');
        awk_walk(path, slash && slash[1] ? slash + 1 : path, flags, NULL, tree);
        free(path);
    }
    free(roots);
    setfval(result, 0);
    return result;
}

Cell *call(Node **a, int n)]], 1)
