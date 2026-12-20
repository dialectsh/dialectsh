# SPDX-License-Identifier: MIT
import logging
class Entry(logging.LogRecord):
    pass
logging.setLogRecordFactory(Entry)
r = logging.getLogger().makeRecord("abc", 10, "", 3, "hello", (), None, extra={"item": 2})
print(type(r).__name__, r.item, type(logging.makeLogRecord({})).__name__)
