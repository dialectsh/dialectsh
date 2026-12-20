# SPDX-License-Identifier: MIT
import logging
r = logging.makeLogRecord(dict(msg="hi %s", args=("all",), ip="local", exc_text=""))
print(logging.Formatter("%(ip)s %(message)s").format(r))
