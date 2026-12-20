# SPDX-License-Identifier: MIT
import logging
class Sink:
    level = 30
    def handle(self, record):
        print(record.getMessage())
logger = logging.getLogger("levels")
logger.addHandler(Sink())
logger.warning("delivered")
logger.handle(logging.makeLogRecord({"levelno": 10, "msg": "filtered"}))
