# SPDX-License-Identifier: MIT
"""Conversions, error precedence, positional-only arguments and bounds."""


class Index:
    def __index__(self):
        print("index")
        return 2


def check(method, *args, **kwargs):
    try:
        print(method(*args, **kwargs))
    except Exception as exc:
        print(type(exc).__name__)


s = "😀aa"
for method in [s.find, s.index, s.rfind, s.rindex, s.count, s.startswith, s.endswith]:
    check(method, b"a", Index())
    check(method, "a", None, Index())
    check(method, "a", 9, 1.5)
    check(method, "a", start=1)
    check(method, "a", 0, None, 1)

check(s.startswith, ("a", 3))
check(s.endswith, ("a", 3))
check(s.startswith, ())
for method in [s.split, s.rsplit]:
    check(method, "", 0)
    check(method, b"a", Index())
    check(method, "a", 10**80)
    check(method, "a", sep="b")
    check(method, None, maxsplit=None)
    check(method, sep=None, maxsplit=0)
for method in [s.partition, s.rpartition]:
    check(method, "")
    check(method, None)
for method in [s.rjust, s.ljust, s.center]:
    check(method, 0, "aa")
    check(method, Index(), None)
    check(method, 3, fillchar=".")
    check(method, 10**80)
for method in [s.lstrip, s.rstrip, s.strip, s.removeprefix, s.removesuffix]:
    check(method, b"a")
    check(method, ("a",))
check(s.expandtabs, tabsize=2**31)
check(s.expandtabs, -2**31 - 1)
check(s.expandtabs, tabsize=False)
check(s.zfill, width=4)
check(s.replace, "a", "x", 1, count=2)
check(s.translate, table={})
check(str.maketrans, "a", "b", z="")


def parts():
    yield 42
    print("consumed")
    raise LookupError


check(s.join, parts())
