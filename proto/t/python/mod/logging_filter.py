# SPDX-License-Identifier: MIT
import logging, io
s = io.StringIO()
h = logging.StreamHandler(s)
l = logging.getLogger("app.foo")
l.addHandler(h)
f = logging.Filter("app.f")
l.addFilter(f)
l.warning("hidden")
l.removeFilter(f)
h.addFilter(logging.Filter("app"))
h.addFilter(lambda r: logging.LogRecord(r.name, 30, "", 1, "changed", (), None))
l.warning("visible")
print(s.getvalue().strip())
