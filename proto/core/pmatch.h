// SPDX-License-Identifier: MIT
// pmatch.h - dsh_fnmatch: fnmatch(3) with ksh extended patterns, for a C library without FNM_EXTMATCH (pmatch.c). MIT
#define DSH_FNM_EXTMATCH (1 << 24)
// 0: a match, FNM_NOMATCH: none, -1: the pattern is too deep or too costly to match (dsh_fnmatch_why() says which)
int dsh_fnmatch(const char *pattern, const char *string, int flags);
const char *dsh_fnmatch_why(void);
