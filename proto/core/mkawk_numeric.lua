-- SPDX-License-Identifier: MIT
-- Gawk returns signed special values for sqrt of a negative number
-- and log of zero. Retain the native error path for other math calls.
local edit = ...
edit('math.c', 'return errcheck(log(x), "log");', [[if (x == 0)
        return -INFINITY;
    return errcheck(log(x), "log");]], 1)
edit('math.c', 'return errcheck(sqrt(x), "sqrt");', [[if (x < 0) {
        GAWK_WARNING("sqrt: received negative argument %g", x);
        return -NAN;
    }
    return errcheck(sqrt(x), "sqrt");]], 1)

-- Diagnose single conversions with the wrong argument type.
-- Keep the existing silent fallback for malformed and multi-conversion formats.
edit('tran.c', 'gawkvar(vp, *t != 0);', [[gawkvar(vp, *t != 0);
    if (&vp->sval == OFMT || &vp->sval == CONVFMT) {
        const char *spec = *t == '%' ? t + 1 : t;
        spec += strspn(spec, "-+ #0.123456789");
        if (*t == '%' && *spec && !spec[1] && strchr("cdiosuxX", *spec))
            GAWK_WARNING("bad `%s' specification `%s'", vp->nval, t);
    }]], 1)
edit('tran.c', 'gawkvar(vp, f != 0);', [[gawkvar(vp, f != 0);
    if (&vp->sval == OFMT || &vp->sval == CONVFMT) {
        vp->sval = "%.6g";
        GAWK_WARNING("bad `%s' specification `%g'", vp->nval, f);
    }]], 1)
-- A format variable may itself need numeric-to-string conversion.
-- Its cached string is released before formatting the new value.
edit('tran.c', 'one_double_fmt(*fmt) ? *fmt', 'fmt != &vp->sval && one_double_fmt(*fmt) ? *fmt', 1)

-- Gawk accepts P as a precision modifier even without MPFR. It has no
-- effect on binary64 numbers. Never forward a P to the libc formatter.
edit('run.c', 'strchr("hjLlqtz", *s)', 'strchr("hjLlqtzP", *s)', 1)
-- Reserve the resolved field and print special values directly.
-- Return true when the regular conversion can be skipped.
edit('run.c', 'int format(char **pbuf', [[static bool awk_prepare_number(char **buf, int *capacity, char **cursor,
                               const char *fmt, char conversion, double value)
{
    const char *spec = fmt + 1;
    bool left = false;
    while (*spec && strchr("-+ #0'", *spec)) {
        if (*spec == '-')
            left = true;
        spec++;
    }
    char *tail;
    unsigned long width = strtoul(spec, &tail, 10);
    unsigned long precision = *tail == '.' ? strtoul(tail + 1, NULL, 10) : 6;
    if (width >= INT_MAX || precision >= INT_MAX)
        FATAL("invalid printf width or precision");
    /* A fixed-point binary64 has at most 309 digits before
     * the decimal point. Leave room for sign and separators. */
    size_t reserve = isfinite(value) ? precision + 320 : 4;
    if (reserve < width)
        reserve = width;
    adjbuf(buf, capacity, (*cursor - *buf) + reserve + 1, recsize, cursor, "format numeric");
    if (isfinite(value))
        return false;
    bool upper = isupper((uschar)conversion);
    const char *text = isnan(value) ? (upper ? "NAN" : "nan") : (upper ? "INF" : "inf");
    size_t pad = width > 4 ? width - 4 : 0;
    char *p = *cursor;
    memset(p, ' ', pad + 4);
    if (!left)
        p += pad;
    *p++ = signbit(value) ? '-' : '+';
    memcpy(p, text, 3);
    (*cursor)[pad + 4] = 0;
    return true;
}

int format(char **pbuf]], 1)
edit('run.c', 'switch (flag) {', [[if (strchr("aAfdu", flag) && awk_prepare_number(&buf, &bufsize, &p, fmt, *s, getfval(x)))
            flag = 0;
        switch (flag) {
        case 0:
            break;]], 1)

-- The initial width is only a hint. Flags can hide it, a star may
-- replace it, and floating-point precision can exceed the field width.
-- Reserve space for the resolved format before writing a conversion.
edit('run.c', 'fmtwd = atoi(s+1);', [[const char *digits = s + 1;
        digits += strspn(digits, "-+ #0'");
        unsigned long width = strtoul(digits, NULL, 10);
        if (width >= INT_MAX)
            FATAL("invalid printf width");
        fmtwd = (int)width;]], 1)

-- Both numeric and string assignments pass a double. Check it before
-- narrowing to an int, including infinities and NaNs from arithmetic.
edit('proto.h', 'setlastfld(int);', 'setlastfld(Awkfloat);', 1)
edit('lib.c', 'setlastfld(int n)', 'setlastfld(Awkfloat count)', 1)
edit('lib.c', 'if (n < 0)\n\t\tFATAL("cannot set NF to a negative value");',
    [[if (count <= -1)
        FATAL("cannot set NF to a negative value");
    if (!isfinite(count) || count >= INT_MAX)
        GAWK_FATAL("NF out of range");
    int n = (int)count;]], 1)
-- NF itself can retain a fractional value. Rebuild the record using the
-- actual field count so there is no extra separator after the last field.
edit('lib.c', 'i <= *NF;', 'i <= lastfld;', 1)
edit('lib.c', 'if (i < *NF)', 'if (i < lastfld)', 1)
