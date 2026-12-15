// SPDX-License-Identifier: MIT
// pmatch.h - dsh_fnmatch: fnmatch(3) with ksh extended patterns, for a C library without FNM_EXTMATCH (pmatch.c). MIT
#define DSH_FNM_EXTMATCH (1 << 24)
int dsh_fnmatch(const char *pattern, const char *string, int flags);
