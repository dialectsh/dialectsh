# SPDX-License-Identifier: MIT
import logging, weakref
class Sink:
    def acquire(self):
        print("start")
    def flush(self):
        raise OSError()
    def close(self):
        print("close")
    def release(self):
        print("end")
h = Sink()
logging.shutdown([weakref.ref(h)])
h.flushOnClose = []
logging.shutdown(handlerList=[weakref.ref(h)])
