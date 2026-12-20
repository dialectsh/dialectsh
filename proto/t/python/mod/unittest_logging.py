# SPDX-License-Identifier: MIT
import logging, unittest
case = unittest.TestCase()
case.addTypeEqualityFunc(str, lambda x, y, msg: print(x.lower() == y.lower(), msg))
case.assertEqual("FOO", "foo")
log = logging.getLogger("app")
with case.assertLogs(log, "WARNING") as seen:
    log.error("bad %s", "file")
print(seen.output, seen.records[0].name)
with case.assertNoLogs("app", "ERROR"):
    log.warning("quiet")
