# SPDX-License-Identifier: MIT
# glibc's flags, widths and extra directives, as CPython on Linux prints them.
import datetime
import time
d = datetime.datetime(2024, 5, 6, 7, 8, 9, 1234)
utc = d.replace(tzinfo=datetime.timezone.utc)
print(d.strftime("%-d %-I:%M %P %k %l"), time.strftime("%-m", d.timetuple()), f"{d:%-d}", d.time().strftime("%-H"))
for directive in "aBcCdeFgGHIjklmMnpPrRSTtuUVwWxXyYZ%":
    print([d.strftime("%" + flag + directive) for flag in ("", "-", "_", "0", "^", "#", "12", "-12", "_^14", "012")])
seconds = str(int(d.timestamp()))
print(d.strftime("%s") == seconds, d.strftime("%_14s") == "    " + seconds, utc.strftime("%s") == seconds)
print([time.strftime(f, time.gmtime(1714979289)) for f in ("%z %Z", "%-z", "%_z", "%6z", "%12Z")])
print(utc.strftime("%z %:z %Z %f [%-z]"), d.strftime("[%z%:z%Z]"))
# A directive nobody knows stays as it is written; a modifier counts only where it belongs.
print([d.strftime(f) for f in ("%v", "%5L", "%+Y", "%Ed", "%Od", "%EY", "%-f", "%", "a%-", "%5", "%é", "% d", "%5^b")])
early = datetime.date(99, 12, 31)
print([early.strftime(f) for f in ("%Y", "%4Y", "%_6Y", "%C", "%y", "%F", "%G-W%V-%u")])
for year in (2015, 2016, 2020, 2021, 2024, 2027):
    print([datetime.date(*day).strftime("%G %g %V %U %W") for day in ((year, 1, 1), (year, 1, 4), (year, 12, 31))])
print(len(d.strftime("%99999999999999999999d")), len(d.strftime("%1000d")))
