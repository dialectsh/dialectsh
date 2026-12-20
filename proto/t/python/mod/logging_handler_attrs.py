# SPDX-License-Identifier: MIT
import logging, logging.handlers, queue
for h in (logging.NullHandler(), logging.handlers.QueueHandler(queue.Queue())):
    h.label = "local"
    print(h.label)
    h.close()
