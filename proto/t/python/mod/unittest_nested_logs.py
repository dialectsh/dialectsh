# SPDX-License-Identifier: MIT
import logging, unittest
case = unittest.TestCase()
log = logging.getLogger("worker")
with case.assertLogs(log) as outer:
    with case.assertNoLogs(log, "ERROR"):
        log.debug("start")
    log.warning("done")
print(outer.output)
