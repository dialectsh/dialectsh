# SPDX-License-Identifier: MIT
import logging, logging.handlers, pickle
class Capture:
    def sendto(self, data, address):
        record = logging.makeLogRecord(pickle.loads(data[4:]))
        print(address, len(data) - 4 == int.from_bytes(data[:4]), record.msg, record.args)
    def close(self):
        pass
class Sender(logging.handlers.DatagramHandler):
    def makeSocket(self, timeout=1):
        print("open")
        return Capture()
h = Sender("target", 6789)
try:
    h.send()
except TypeError:
    print(h.sock is None)
h.emit(logging.LogRecord("n", 30, "", 1, "%s:%d", ("line", 4), None))
h.close()
