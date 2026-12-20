# SPDX-License-Identifier: MIT
import logging
class Batch(logging.BufferingFormatter):
    def formatHeader(self, records):
        return str(len(records)) + ":"
    def formatFooter(self, records):
        return "."
records = [logging.LogRecord("n", 20, "", 2, "item%d", (i,), None) for i in range(2)]
for fmt in (Batch(), Batch(logging.Formatter("[%(message)s]"))):
    print(repr(fmt.format([])), fmt.format(records))
