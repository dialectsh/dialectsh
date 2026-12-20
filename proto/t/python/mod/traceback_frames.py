# SPDX-License-Identifier: MIT
import traceback as t, sys, io
def fail():
    raise ValueError('bad')
try:
    fail()
except Exception as error:
    print([x.name for x in t.extract_tb(error.__traceback__)])
    print(t.format_exc().splitlines()[-1], t.format_exception(error, limit=0))
    log = io.StringIO()
    t.print_exception(*sys.exc_info(), file=log)
    print(log.getvalue() == t.format_exc())
print(t.format_exc().strip())
