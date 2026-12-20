# SPDX-License-Identifier: MIT
import zoneinfo
zoneinfo.reset_tzpath(["/nonexistent-zoneinfo"])
print(zoneinfo.TZPATH)
try:
    zoneinfo.ZoneInfo("Etc/GMT-3")
except zoneinfo.ZoneInfoNotFoundError:
    print("not found")
for bad in (["relative"], "/usr/share/zoneinfo"):
    try:
        zoneinfo.reset_tzpath(bad)
    except (ValueError, TypeError) as e:
        print(type(e).__name__)
zoneinfo.reset_tzpath(["/usr/share/zoneinfo"])
print(zoneinfo.ZoneInfo("Etc/GMT-3").utcoffset(None))
print(issubclass(zoneinfo.InvalidTZPathWarning, RuntimeWarning))
