// SPDX-License-Identifier: MIT
#ifndef DSH_TZ_H
#define DSH_TZ_H
#include <time.h>
// t as local time in zone tz (a TZ value; NULL: TZ unset), tm_zone pointing at storage that lives on: 0 or -1
int tz_local(const char*tz,time_t t,struct tm*tm);
// mktime in zone tz: tm as local time there (normalised and filled in, as mktime does); -1 when it cannot
time_t tz_mktime(const char*tz,struct tm*tm);
// the C library's local-time functions for applets (tbshim.h): the zone is the applet's own TZ, never the process's
struct tm*vp_localtime_r(const time_t*t,struct tm*tm); struct tm*vp_localtime(const time_t*t); time_t vp_mktime(struct tm*tm); void vp_tzset(void);
// strftime for applets: %s (and %Z with a C library other than glibc) from tm itself, not the process's zone
size_t vp_tbstrftime(char*b,size_t n,const char*f,const struct tm*tm);
#endif
