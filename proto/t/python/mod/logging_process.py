# SPDX-License-Identifier: MIT
# logging reads the process name from an already loaded multiprocessing module
import logging, os, sys, types
proc = types.SimpleNamespace(name="worker")
fake = types.ModuleType("multiprocessing")
fake.current_process = lambda: proc
sys.modules["multiprocessing"] = fake
for flag in ([1], []):
    logging.logProcesses = logging.logMultiprocessing = flag
    record = logging.LogRecord("example", 20, "a.py", 1, "msg", (), None)
    print(record.processName, record.process == os.getpid(), record.process is None)
del sys.modules["multiprocessing"]
logging.logProcesses = logging.logMultiprocessing = True
record = logging.LogRecord("example", 20, "a.py", 1, "msg", (), None)
print(record.processName)
