-- SPDX-License-Identifier: MIT
-- A result that is too large, too small or undefined keeps the value of the
-- C function: infinity, 0 or a NaN, as in gawk and mawk. The original awk
-- replaces it by 1. An underflow is silent, as in both; the rest warns.
local edit = ...

edit('math.c', '\t\tWARNING("%s argument out of domain", s);\n\t\tx = 1;', [[
        WARNING("%s argument out of domain", s);
        if (isnan(x))
            x = -NAN;   /* one sign on every C library and processor */]], 1)
edit('math.c', '\t\terrno = 0;\n\t\tWARNING("%s result out of range", s);\n\t\tx = 1;', [[
        errno = 0;
        if (x != 0 && !isfinite(x))
            WARNING("%s result out of range", s);]], 1)
edit('run.c', 'u = sin(getfval(x)); break;', 'u = getfval(x); u = isinf(u) ? -NAN : sin(u); break;', 1)
edit('run.c', 'u = cos(getfval(x)); break;', 'u = getfval(x); u = isinf(u) ? -NAN : cos(u); break;', 1)

-- ipow counts in an int. A larger exponent goes to pow.
edit('run.c', 'if (j >= 0 && modf(j, &v) == 0.0)', 'if (j >= 0 && j <= INT_MAX && modf(j, &v) == 0.0)', 1)
edit('run.c', 'if (yf >= 0 && modf(yf, &v) == 0.0)', 'if (yf >= 0 && yf <= INT_MAX && modf(yf, &v) == 0.0)', 1)

-- fmod is exact for every quotient, and x % infinity is x. Through i/j the
-- latter is a NaN, and a quotient past 2^53 leaves a wrong remainder.
edit('run.c', 'modf(i/j, &v);\n\t\ti = i - j * v;', 'i = fmod(i, j);', 1)
edit('run.c', 'modf(xf/yf, &v);\n\t\txf = xf - yf * v;', 'xf = fmod(xf, yf);', 1)
