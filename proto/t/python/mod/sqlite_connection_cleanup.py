# SPDX-License-Identifier: MIT
import gc, sqlite3, warnings
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter('always', ResourceWarning)
    for close in (False, True):
        c = sqlite3.connect(':memory:')
        if close:
            c.close()
        del c
        gc.collect()
print([w.category.__name__ for w in seen])
c = sqlite3.connect(':memory:')
try:
    c.__init__('.')
except sqlite3.OperationalError:
    try:
        c.cursor()
    except sqlite3.ProgrammingError as exc:
        print(exc)
