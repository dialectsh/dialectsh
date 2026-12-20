# SPDX-License-Identifier: MIT
import io, logging
buf = io.StringIO()
log = logging.getLogger("adapter")
handler = logging.StreamHandler(buf)
handler.setFormatter(logging.Formatter("%(user)s %(message)s"))
log.addHandler(handler)
for flag in ([], [True]):
    a = logging.LoggerAdapter(log, {"user": "Ada"}, merge_extra=flag)
    a.warning("hello %s", a.name, extra={"user": "Eve"})
print(buf.getvalue(), end="")
