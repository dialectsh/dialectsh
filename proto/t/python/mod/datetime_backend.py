# SPDX-License-Identifier: MIT
import sys, importlib
sys.modules['_datetime'] = None
import datetime, _pydatetime
print(datetime.date is _pydatetime.date)
del sys.modules['datetime']
sys.modules['_pydatetime'] = None
try:
    importlib.import_module('datetime')
except ImportError:
    print('blocked')
