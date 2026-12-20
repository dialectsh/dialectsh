# SPDX-License-Identifier: MIT
import io, logging, logging.handlers
for flag in ([], [1]):
    buf = io.StringIO()
    h = logging.handlers.MemoryHandler(2, target=logging.StreamHandler(buf), flushOnClose=flag)
    for level in (10, 10, 40, 20):
        h.handle(logging.makeLogRecord({"msg": str(level), "levelno": level}))
    h.close()
    print(buf.getvalue().splitlines())
