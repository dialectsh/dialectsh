# SPDX-License-Identifier: MIT
class Exit(SystemExit):
    pass

for cls in (Exit, SystemExit):
    for args in ((), (None,), (7,), ("reason",), (1, 2)):
        try:
            raise cls(*args)
        except SystemExit as exc:
            print(exc.code, exc.args)
            exc.code = 4
            print(exc.code, exc.args)
