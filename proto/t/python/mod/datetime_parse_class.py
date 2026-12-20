# SPDX-License-Identifier: MIT
import datetime, _strptime
class Moment(datetime.datetime):
    pass
x = _strptime._strptime_datetime(Moment, "2024-06-02 09:00+0530", "%Y-%m-%d %H:%M%z")
print(isinstance(x, Moment), x)
