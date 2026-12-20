# SPDX-License-Identifier: MIT
from datetime import datetime, date, time, timedelta, timezone, UTC
for s in ("20240229", "2020-W53-7", "2024W01", "2024-01-02🐍03:04:05,1234567Z", "20240831T13-07", "2024-12-01 10:11+05:30:12.45"):
    x = datetime.fromisoformat(s)
    print(x, repr(x), x.isoformat(" ", timespec="milliseconds"), x.isoformat(timespec="hours"))
    print(x.strftime("%A %b %d %I:%M:%S.%f %p %j %G-W%V-%u %z %:z %Z %%"))
    print(f"{x:%Y-%m-%d}", x.ctime(), repr(x.replace(fold=1)))
for s in ("T1234", "01:02:03.4Z", "00+00", "12:00:00-03:30"):
    t=time.fromisoformat(s)
    print(t, repr(t), t.isoformat("minutes"), t.strftime("%H %M %S [%z]"))
print(date.fromisoformat("2024-W09-4"))
print(datetime.strptime("2021-12-31 16:00:00.123+0100","%Y-%m-%d %H:%M:%S.%f%z"))
print(datetime.strptime("February 29, 24 11:02 PM", "%B %d, %y %I:%M %p"))
print(datetime.strptime("2020 366", "%Y %j"))
for f in (lambda: date(0,1,1), lambda: date("2024",1,1), lambda: datetime.combine(1,time()), lambda: date(2023,2,29), lambda: time(24), lambda: time(fold=2),
          lambda: timezone(timedelta(days=1)), lambda: datetime.fromisoformat("junk"),
          lambda: datetime.min < datetime.now(UTC), lambda: datetime.max + timedelta(1),
          lambda: date.fromisocalendar(2021,53,1), lambda: datetime.strptime("bad","%Y")):
    try:
        f()
    except Exception as e:
        print(type(e).__name__, e)
