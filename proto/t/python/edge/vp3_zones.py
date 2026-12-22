# SPDX-License-Identifier: MIT
from zoneinfo import ZoneInfo

zone = ZoneInfo("UTC")
print(zone is ZoneInfo.no_cache("UTC"))
ZoneInfo.clear_cache(only_keys=["unused"])
print(zone is ZoneInfo("UTC"))
ZoneInfo.clear_cache(only_keys=["UTC"])
other = ZoneInfo("UTC")
print(zone is other)
ZoneInfo.clear_cache()
print(other is ZoneInfo("UTC"))
