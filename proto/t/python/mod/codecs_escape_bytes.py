# SPDX-License-Identifier: MIT
# A backslash before a byte that is not ASCII, in an escape and in a format.
import warnings

warnings.simplefilter("ignore")
print(ascii(b"a\\\xe9b\\n".decode("unicode_escape")), ascii(b"\\\xff".decode("unicode_escape")))
try:
    print("%é" % 1)
except ValueError as err:
    print(err)
